local Text = require("gitnotes/text")

local GitHub = {}
GitHub.__index = GitHub

local API = "https://api.github.com/repos/"
local REPOSITORIES = "https://api.github.com/repositories/"
local RENAMED = "^https://api%.github%.com/repositories/(%d+)/"
local CAFILE = "data/ca-bundle.crt"
local API_VERSION = "2022-11-28"
local USER_AGENT = "gitnotes"
local TREE_TYPE = "application/vnd.github+json"
local JSON_TYPE = "application/json"
local BLOB_TYPE = "application/vnd.github.raw+json"
local CODELOAD = "https://codeload.github.com/"
local RAW = "https://raw.githubusercontent.com/"
local COMMIT = "^" .. ("%x"):rep(40) .. "$"
local STATUS_ONLY = "?per_page=1&page=2"
local WRITTEN = { [200] = true, [201] = true, [204] = true }

local BLOCK_TIMEOUT = 15
local TOTAL_TIMEOUT = -1
local DATE_FORMAT = "%Y-%m-%d"
local NETWORK_KINDS = {
    ["proxy not supported"] = "proxy",
    ["timeout"] = "timeout",
    ["wantread"] = "timeout",
    ["certificate verify failed"] = "certificate",
}
local MAX_OWNER = 39
local MAX_NAME = 100

function GitHub.repositoryName(repository)
    local owner, name = (repository or ""):match("^([A-Za-z0-9_-]+)/([A-Za-z0-9._-]+)$")
    local result
    if owner then
        name = name:gsub("%.git$", "")
        if #owner <= MAX_OWNER and #name >= 1 and #name <= MAX_NAME and name ~= "." and name ~= ".." then
            result = owner .. "/" .. name
        end
    end
    return result
end

local function escaped(path)
    return (path:gsub("[^A-Za-z0-9._~/-]", function(char)
        return string.format("%%%02X", char:byte())
    end))
end

local function params(url, accept, token, sink)
    return {
        url = url,
        verify = "peer",
        cafile = CAFILE,
        redirect = false,
        headers = {
            ["authorization"] = token and "Bearer " .. token,
            ["x-github-api-version"] = API_VERSION,
            ["accept"] = accept,
            ["user-agent"] = USER_AGENT,
        },
        sink = sink,
    }
end

local function collector(chunks)
    return function(chunk)
        if chunk then
            table.insert(chunks, chunk)
        end
        return 1
    end
end

local function statusError(code, headers, expected, repository, branch)
    local header = headers or {}
    local err
    if code == expected then
        err = nil
    elseif code == 401 then
        err = { kind = "auth" }
    elseif code == 429 or (code == 403 and (header["x-ratelimit-remaining"] == "0" or header["retry-after"])) then
        err = { kind = "rate_limit" }
    elseif code == 404 then
        err = { kind = "not_found", repository = repository, branch = branch }
    elseif code == 409 then
        err = { kind = "empty" }
    elseif code >= 300 and code < 400 then
        err = { kind = "moved" }
    else
        err = { kind = "http", status = code }
    end
    return err
end

local function networkError(github, message)
    local kind = NETWORK_KINDS[message] or "network"
    local err = { kind = kind }
    if kind == "certificate" then
        err.date = github.date(DATE_FORMAT)
    elseif kind == "network" then
        err.detail = message
    end
    return err
end

local function requested(github, request)
    github.setTimeout(BLOCK_TIMEOUT, TOTAL_TIMEOUT)
    return github.request(request)
end

local function exchanged(github, request)
    local called, result, code, headers = pcall(requested, github, request)
    github.resetTimeout()
    local err
    if not called then
        err = { kind = "response" }
    elseif not result then
        err = networkError(github, code)
    end
    return code, headers, err
end

local function send(github, request, expected, repository, branch)
    local code, headers, err = exchanged(github, request)
    return err or statusError(code, headers, expected, repository, branch), headers
end

local function commitOf(data)
    local sha = type(data) == "table" and data.sha
    return type(sha) == "string" and sha:match(COMMIT) or nil
end

local function treeOf(data)
    local result, err
    if type(data) == "table" and type(data.tree) == "table" and type(data.truncated) == "boolean" then
        result = { entries = data.tree, truncated = data.truncated, commit = commitOf(data) }
    else
        err = { kind = "response" }
    end
    return result, err
end

local function source(repository, branch)
    local name = GitHub.repositoryName(repository)
    local err
    if not name then
        err = { kind = "repository" }
    elseif not branch or branch == "" then
        err = { kind = "branch" }
    end
    return name, err
end

local function fetchJson(github, url, token, name, branch)
    local chunks = {}
    local err, headers = send(github, params(url, TREE_TYPE, token, collector(chunks)), 200, name, branch)
    local data
    if not err then
        data = github.decode(table.concat(chunks))
    end
    return data, err, headers or {}
end

local function requestTree(github, name, branch, token)
    local url = API .. name .. "/git/trees/" .. escaped(branch) .. "?recursive=1"
    local data, err, headers = fetchJson(github, url, token, name, branch)
    local result
    if not err then
        result, err = treeOf(data)
    end
    if result then
        result.remaining = tonumber(headers["x-ratelimit-remaining"])
    end
    return result, err, headers
end

local function newName(github, id, token)
    local data, err = fetchJson(github, REPOSITORIES .. id, token)
    local result
    if not err then
        local full = type(data) == "table" and data.full_name
        result = GitHub.repositoryName(type(full) == "string" and full)
        err = not result and { kind = "response" } or nil
    elseif err.kind == "not_found" then
        err = { kind = "moved" }
    end
    return result, err
end

local function fetchTree(github, repository, branch, token)
    local name, err = source(repository, branch)
    local result, headers
    if not err then
        result, err, headers = requestTree(github, name, branch, token)
    end
    local id = err and err.kind == "moved" and (headers.location or ""):match(RENAMED)
    if id then
        local renamed
        renamed, err = newName(github, id, token)
        if renamed then
            result, err = requestTree(github, renamed, branch, token)
        end
        if result then
            result.renamed = renamed
        end
    end
    return result, err
end

local function fetchFile(github, path, url, accept, token, received, repository, branch)
    local file, openError = github.open(path, "wb")
    local err
    if not file then
        err = { kind = "file", detail = openError }
    else
        local writeError
        local total = 0
        local function sink(chunk)
            local written = 1
            if chunk then
                written, writeError = file:write(chunk)
                total = total + #chunk
                received(total)
            end
            return written, writeError
        end
        err = send(github, params(url, accept, token, sink), 200, repository, branch)
        local closed, closeError = file:close()
        if writeError or not closed then
            err = { kind = "file", detail = writeError or closeError }
        end
    end
    return err
end

local function ignore()
    return true
end

local function fetchBlob(github, repository, sha, token, path)
    local name = GitHub.repositoryName(repository)
    local err
    if not name then
        err = { kind = "repository" }
    else
        err = fetchFile(github, path, API .. name .. "/git/blobs/" .. sha, BLOB_TYPE, token, ignore, name)
    end
    return not err or nil, err
end

local function fetchRaw(github, repository, commit, path, temporary)
    local name = GitHub.repositoryName(repository)
    local err
    if not name then
        err = { kind = "repository" }
    else
        local url = RAW .. name .. "/" .. commit .. "/" .. escaped(path)
        err = fetchFile(github, temporary, url, nil, nil, ignore, name)
    end
    return not err or nil, err
end

local function fetchArchive(github, repository, branch, token, path, received)
    local name, err = source(repository, branch)
    if not err then
        local url = API .. name .. "/tarball/" .. escaped(branch)
        local headers
        err, headers = send(github, params(url, TREE_TYPE, token, ignore), 302, name, branch)
        local location = headers and headers.location
        if not err and not (type(location) == "string" and Text.startsWith(location, CODELOAD)) then
            err = { kind = "moved" }
        end
        if not err then
            err = fetchFile(github, path, location, nil, nil, received, name, branch)
        end
    end
    return not err or nil, err
end

local function once(text)
    local left = text
    return function()
        local chunk = left
        left = nil
        return chunk
    end
end

local function writeError(code, headers, message)
    local text = type(message) == "string" and message or "HTTP " .. code
    local err = statusError(code, headers, WRITTEN[code] and code or 200)
    if code == 403 and text:lower():find("rate limit", 1, true) then
        err = { kind = "rate_limit" }
    elseif err and (err.kind == "not_found" or code == 403 and err.kind == "http") then
        err = { kind = "denied", detail = text }
    elseif err and (err.kind == "empty" or err.kind == "http") then
        err = { kind = "refused", detail = text }
    end
    return err
end

local function call(github, method, url, token, body)
    local chunks = {}
    local request = params(url, TREE_TYPE, token, collector(chunks))
    request.method = method
    if body then
        local text = github.encode(body)
        request.source = once(text)
        request.headers["content-type"] = JSON_TYPE
        request.headers["content-length"] = #text
    end
    local code, headers, err = exchanged(github, request)
    local data = not err and github.decode(table.concat(chunks))
    data = type(data) == "table" and data or {}
    return data, err or writeError(code, headers, data.message), code
end

local function write(github, method, repository, path, token, body)
    local name, err = source(repository, body.branch)
    local result
    if not err then
        local data
        data, err = call(github, method, API .. name .. "/contents/" .. escaped(path), token, body)
        result = not err and { commit = commitOf(data.commit) } or nil
    end
    return result, err
end

local function merge(github, repository, branch, path, note, token)
    local name, err = source(repository, branch)
    local function step(method, address, body)
        local data, code = {}, nil
        if not err then
            data, err, code = call(github, method, API .. name .. address, token, body)
        end
        if err and code and (err.kind == "refused" and code < 500 or method == "GET" and code == 404) then
            err = { kind = "conflict" }
        end
        return data
    end
    local function expect(isExpected)
        err = err or not isExpected and { kind = "conflict" } or nil
    end
    local file = step("GET", "/contents/" .. escaped(path) .. "?ref=" .. note.commit)
    expect(file.sha == note.base)
    local range = step("GET", "/compare/" .. note.commit .. "..." .. escaped(branch or "") .. STATUS_ONLY)
    expect(range.status == "ahead" or range.status == "identical")
    local tree = step("POST", "/git/trees", {
        base_tree = note.commit,
        tree = { { path = path, mode = note.mode, type = "blob", content = note.text } },
    })
    local commit = step("POST", "/git/commits", {
        message = "Update " .. path,
        tree = tree.sha,
        parents = { note.commit },
    })
    local merged = step("POST", "/merges", {
        base = branch,
        head = commit.sha,
        commit_message = "Merge " .. path,
    })
    return not err and { commit = commitOf(merged) } or nil, err
end

local function move(github, repository, branch, tip, from, to, note, token)
    local name, err = source(repository, branch)
    err = err or not tip and { kind = "refused" } or nil
    local function step(method, address, body)
        local data = {}
        if not err then
            data, err = call(github, method, API .. name .. address, token, body)
        end
        return data
    end
    local sha = note.sha
    if note.text then
        sha = step("POST", "/git/blobs", { content = github.base64(note.text), encoding = "base64" }).sha
    end
    local tree = step("POST", "/git/trees", {
        base_tree = tip,
        tree = {
            { path = to, mode = note.mode, type = "blob", sha = sha },
            { path = from, mode = note.mode, type = "blob", sha = github.null() },
        },
    })
    local commit = commitOf(step("POST", "/git/commits", {
        message = "Rename " .. from .. " to " .. to,
        tree = tree.sha,
        parents = { tip },
    }))
    err = err or not commit and { kind = "refused" } or nil
    step("PATCH", "/git/refs/heads/" .. escaped(branch or ""), { sha = commit, force = false })
    return not err and { commit = commit } or nil, err
end

local function protected(fetch, ...)
    local ok, result, err = pcall(fetch, ...)
    if not ok then
        result, err = nil, { kind = "response" }
    end
    return result, err
end

function GitHub.new(options)
    return setmetatable(options, GitHub)
end

function GitHub:tree(repository, branch, token)
    return protected(fetchTree, self, repository, branch, token)
end

function GitHub:blob(repository, sha, token, path)
    return protected(fetchBlob, self, repository, sha, token, path)
end

function GitHub:raw(repository, commit, path, temporary)
    return protected(fetchRaw, self, repository, commit, path, temporary)
end

function GitHub:archive(repository, branch, token, path, received)
    return protected(fetchArchive, self, repository, branch, token, path, received)
end

function GitHub:put(repository, branch, path, text, sha, token)
    return protected(write, self, "PUT", repository, path, token, {
        message = (sha and "Update " or "Create ") .. path,
        content = self.base64(text),
        sha = sha,
        branch = branch,
    })
end

function GitHub:delete(repository, branch, path, sha, token)
    return protected(write, self, "DELETE", repository, path, token, {
        message = "Delete " .. path,
        sha = sha,
        branch = branch,
    })
end

function GitHub:merge(repository, branch, path, note, token)
    return protected(merge, self, repository, branch, path, note, token)
end

function GitHub:move(repository, branch, tip, from, to, note, token)
    return protected(move, self, repository, branch, tip, from, to, note, token)
end

return GitHub
