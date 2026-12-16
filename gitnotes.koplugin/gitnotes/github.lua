local GitHub = {}
GitHub.__index = GitHub

local API = "https://api.github.com/repos/"
local CAFILE = "data/ca-bundle.crt"
local API_VERSION = "2022-11-28"
local USER_AGENT = "gitnotes"
local TREE_TYPE = "application/vnd.github+json"
local BLOB_TYPE = "application/vnd.github.raw+json"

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
    local owner, name = (repository or ""):match("^([A-Za-z0-9-]+)/([A-Za-z0-9._-]+)$")
    local result
    if owner then
        name = name:gsub("%.git$", "")
        if #owner <= MAX_OWNER and #name >= 1 and #name <= MAX_NAME and name ~= "." and name ~= ".." then
            result = owner .. "/" .. name
        end
    end
    return result
end

local function escaped(branch)
    return (
        branch:gsub("[^A-Za-z0-9._~/-]", function(char)
            return string.format("%%%02X", char:byte())
        end)
    )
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

local function statusError(code, headers, repository, branch)
    local header = headers or {}
    local err
    if code == 401 then
        err = { kind = "auth" }
    elseif code == 429 or (code == 403 and (header["x-ratelimit-remaining"] == "0" or header["retry-after"])) then
        err = { kind = "rate_limit" }
    elseif code == 404 then
        err = { kind = "not_found", repository = repository, branch = branch }
    elseif code == 409 then
        err = { kind = "empty" }
    elseif code >= 300 and code < 400 then
        err = { kind = "moved" }
    elseif code ~= 200 then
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

local function send(github, request, repository, branch)
    local called, result, code, headers = pcall(requested, github, request)
    github.resetTimeout()
    local err
    if not called then
        err = { kind = "response" }
    elseif not result then
        err = networkError(github, code)
    else
        err = statusError(code, headers, repository, branch)
    end
    return err
end

local function treeOf(data)
    local result, err
    if type(data) == "table" and type(data.tree) == "table" and type(data.truncated) == "boolean" then
        result = { entries = data.tree, truncated = data.truncated }
    else
        err = { kind = "response" }
    end
    return result, err
end

local function fetchTree(github, repository, branch, token)
    local name = GitHub.repositoryName(repository)
    local result, err
    if not name then
        err = { kind = "repository" }
    elseif not branch or branch == "" then
        err = { kind = "branch" }
    else
        local chunks = {}
        local url = API .. name .. "/git/trees/" .. escaped(branch) .. "?recursive=1"
        err = send(github, params(url, TREE_TYPE, token, collector(chunks)), name, branch)
        if not err then
            result, err = treeOf(github.decode(table.concat(chunks)))
        end
    end
    return result, err
end

local function fetchBlob(github, repository, sha, token, path)
    local name = GitHub.repositoryName(repository)
    local result, err
    if not name then
        err = { kind = "repository" }
    else
        local url = API .. name .. "/git/blobs/" .. sha
        local file, openError = github.open(path, "wb")
        if not file then
            err = { kind = "file", detail = openError }
        else
            local writeError
            local function sink(chunk)
                local written = 1
                if chunk then
                    written, writeError = file:write(chunk)
                end
                return written, writeError
            end
            err = send(github, params(url, BLOB_TYPE, token, sink), name)
            local closed, closeError = file:close()
            if writeError or not closed then
                err = { kind = "file", detail = writeError or closeError }
            end
            if not err then
                result = true
            end
        end
    end
    return result, err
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

return GitHub
