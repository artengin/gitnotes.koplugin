local GitHub = require("gitnotes/github")

local TOKEN = "github_pat_TOKENMARK"
local NULL = newproxy()
local COMMIT = "0123456789abcdef0123456789abcdef01234567"

local function harness(responses)
    local state = { params = {}, events = {}, decoded = {}, files = {}, encoded = {}, sent = {} }

    local function request(params)
        table.insert(state.params, params)
        table.insert(state.events, "request")
        local response = responses[#state.params] or { result = 1, code = 200, body = "" }
        local result, code, headers = response.result, response.code, response.headers
        for _, chunk in ipairs(response.chunks or { response.body }) do
            local written, err = true, nil
            if result then
                written, err = params.sink(chunk)
            end
            if not written then
                result, code, headers = nil, err, nil
            end
        end
        if result then
            params.sink(nil)
        end
        if params.source then
            local chunk = params.source()
            while chunk do
                table.insert(state.sent, chunk)
                chunk = params.source()
            end
        end
        if response.throw then
            error(response.throw)
        end
        return result, code, headers
    end

    local function decode(text)
        table.insert(state.decoded, text)
        local response = responses[#state.params]
        return response.json, response.decodeError
    end

    local function open(path, mode)
        local file = { path = path, mode = mode, written = {}, attempts = 0, closed = 0 }
        local spec = responses.file or {}
        function file:write(chunk)
            self.attempts = self.attempts + 1
            local result, err = self, nil
            if spec.writeError then
                result, err = nil, spec.writeError
            else
                table.insert(self.written, chunk)
            end
            return result, err
        end
        function file:close()
            self.closed = self.closed + 1
            local result, err = true, nil
            if spec.closeError then
                result, err = nil, spec.closeError
            end
            return result, err
        end
        table.insert(state.files, file)
        local result, err = file, nil
        if spec.openError then
            result, err = nil, spec.openError
        end
        return result, err
    end

    local github = GitHub.new({
        request = request,
        decode = decode,
        null = function()
            return NULL
        end,
        encode = function(value)
            table.insert(state.encoded, value)
            return "json of " .. (value.message or value.commit_message or "tree")
        end,
        base64 = function(text)
            return "base64 of " .. text
        end,
        setTimeout = function(block, total)
            table.insert(state.events, "set " .. block .. " " .. total)
        end,
        resetTimeout = function()
            table.insert(state.events, "reset")
        end,
        open = open,
        date = function(format)
            return "date " .. format
        end,
    })
    return github, state
end

local function reply(code, json, headers)
    return { result = 1, code = code, headers = headers or {}, body = "{}", json = json }
end

local function tree(json)
    return reply(200, json)
end

local ENTRY = { path = "Work/Plan.md", type = "blob", mode = "100644", sha = "aaaa", size = 5 }

describe("github.tree", function()
    it("returns the entries and the truncated flag as GitHub sent them", function()
        for _, truncated in ipairs({ false, true }) do
            local github = harness({ tree({ sha = "root", tree = { ENTRY }, truncated = truncated }) })

            assert.are.same({ entries = { ENTRY }, truncated = truncated }, github:tree("owner/notes", "main", TOKEN))
        end
    end)

    it("gives the requests left in the rate limit when GitHub names them", function()
        local answer = tree({ tree = { ENTRY }, truncated = false })
        answer.headers = { ["x-ratelimit-remaining"] = "57" }
        local github = harness({ answer })

        assert.are.same(
            { entries = { ENTRY }, truncated = false, remaining = 57 },
            github:tree("owner/notes", "main", nil)
        )
    end)

    it("gives no requests left when GitHub does not name them", function()
        local github = harness({ tree({ tree = { ENTRY }, truncated = false }) })

        assert.is_nil(github:tree("owner/notes", "main", nil).remaining)
    end)

    it("asks api.github.com for the recursive tree with a verified certificate and no redirects", function()
        local github, state = harness({ tree({ tree = {}, truncated = false }) })

        github:tree("owner/notes", "main", TOKEN)

        assert.are.equal(1, #state.params)
        local params = state.params[1]
        assert.are.equal("https://api.github.com/repos/owner/notes/git/trees/main?recursive=1", params.url)
        assert.are.equal("peer", params.verify)
        assert.are.equal("data/ca-bundle.crt", params.cafile)
        assert.are.equal(false, params.redirect)
        assert.are.same({
            ["authorization"] = "Bearer " .. TOKEN,
            ["x-github-api-version"] = "2022-11-28",
            ["accept"] = "application/vnd.github+json",
            ["user-agent"] = "gitnotes",
        }, params.headers)
    end)

    it("builds a new parameter table for every request", function()
        local github, state =
            harness({ tree({ tree = {}, truncated = false }), tree({ tree = {}, truncated = false }) })

        github:tree("owner/notes", "main", TOKEN)
        state.params[1].url = "https://example.com/"
        state.params[1].headers.accept = "text/html"
        github:tree("owner/notes", "main", TOKEN)

        assert.are_not.equal(state.params[1], state.params[2])
        assert.are_not.equal(state.params[1].headers, state.params[2].headers)
        assert.are.equal("https://api.github.com/repos/owner/notes/git/trees/main?recursive=1", state.params[2].url)
        assert.are.equal("application/vnd.github+json", state.params[2].headers.accept)
    end)

    it("drops the .git tail of the repository name", function()
        local github, state = harness({ tree({ tree = {}, truncated = false }) })

        github:tree("owner/notes.git", "main", TOKEN)

        assert.are.equal("https://api.github.com/repos/owner/notes/git/trees/main?recursive=1", state.params[1].url)
    end)

    it("accepts the longest owner and name and every allowed character", function()
        local owner, name = "Ab-9" .. string.rep("x", 35), "A.b_c-9" .. string.rep("y", 93)
        local github, state = harness({ tree({ tree = {}, truncated = false }) })

        github:tree(owner .. "/" .. name, "main", TOKEN)

        assert.are.equal(
            "https://api.github.com/repos/" .. owner .. "/" .. name .. "/git/trees/main?recursive=1",
            state.params[1].url
        )
    end)

    it("rejects a malformed or missing repository without a request", function()
        local cases = {
            "",
            "owner",
            "owner/",
            "/notes",
            "../notes",
            "owner/../notes",
            "a/b/c",
            "owner/.",
            "owner/..",
            "owner/.git",
            "owner/..git",
            "own.er/notes",
            "owner/no tes",
            "owner/café",
            string.rep("o", 40) .. "/notes",
            "owner/" .. string.rep("n", 101),
            false,
        }
        for _, repository in ipairs(cases) do
            local github, state = harness({})
            local result, err = github:tree(repository or nil, "main", TOKEN)

            assert.is_nil(result, tostring(repository))
            assert.are.same({ kind = "repository" }, err, tostring(repository))
            assert.are.same({}, state.events, tostring(repository))
        end
    end)

    it("percent-encodes every branch byte outside the unreserved set and the slash", function()
        local cases = {
            ["fix/#141405"] = "fix/%23141405",
            ["50%"] = "50%25",
            ["café"] = "caf%C3%A9",
            ["feature/αβ"] = "feature/%CE%B1%CE%B2",
            ["a+b&c=d"] = "a%2Bb%26c%3Dd",
            ["Release_1.2-rc~3/x"] = "Release_1.2-rc~3/x",
        }
        for branch, encoded in pairs(cases) do
            local github, state = harness({ tree({ tree = {}, truncated = false }) })

            github:tree("owner/notes", branch, TOKEN)

            assert.are.equal(
                "https://api.github.com/repos/owner/notes/git/trees/" .. encoded .. "?recursive=1",
                state.params[1].url
            )
        end
    end)

    it("rejects an empty branch without a request", function()
        for _, branch in ipairs({ "", false }) do
            local github, state = harness({})
            local result, err = github:tree("owner/notes", branch or nil, TOKEN)

            assert.is_nil(result)
            assert.are.same({ kind = "branch" }, err)
            assert.are.same({}, state.events)
        end
    end)

    it("checks the repository before the branch", function()
        local github = harness({})

        assert.are.same({ kind = "repository" }, select(2, github:tree("a/b/c", "", TOKEN)))
    end)

    it("sends no authorization header without a token", function()
        local github, state = harness({ tree({ tree = {}, truncated = false }) })

        github:tree("owner/notes", "main", nil)

        assert.is_nil(state.params[1].headers.authorization)
        assert.are.equal("gitnotes", state.params[1].headers["user-agent"])
    end)

    it("decodes the whole body however it was split", function()
        local github, state = harness({
            {
                result = 1,
                code = 200,
                headers = {},
                chunks = { '{"tree":', "[]," },
                json = { tree = {}, truncated = false },
            },
        })

        github:tree("owner/notes", "main", TOKEN)

        assert.are.same({ '{"tree":[],' }, state.decoded)
    end)

    it("treats broken JSON as a bad response", function()
        local github = harness({
            { result = 1, code = 200, headers = {}, body = "{x", decodeError = "Missing a comma or '}'" },
        })

        local result, err = github:tree("owner/notes", "main", TOKEN)

        assert.is_nil(result)
        assert.are.same({ kind = "response" }, err)
    end)

    it("treats null or an unexpected shape as a bad response", function()
        local cases = {
            NULL,
            "tree",
            42,
            {},
            { tree = NULL, truncated = false },
            { tree = "Work/Plan.md", truncated = false },
            { tree = {} },
            { tree = {}, truncated = NULL },
            { tree = {}, truncated = "false" },
        }
        for index, json in ipairs(cases) do
            local github = harness({ tree(json) })

            local result, err = github:tree("owner/notes", "main", TOKEN)

            assert.is_nil(result, index)
            assert.are.same({ kind = "response" }, err, index)
        end
    end)
end)

describe("github.tree of a renamed repository", function()
    local OLD = "https://api.github.com/repos/owner/notes/git/trees/main?recursive=1"
    local LOCATION = "https://api.github.com/repositories/1296269/git/trees/main?recursive=1"

    local function redirect(location)
        return reply(301, nil, { location = location })
    end

    local function urls(state)
        local result = {}
        for _, params in ipairs(state.params) do
            table.insert(result, params.url)
        end
        return result
    end

    it("asks GitHub for the new name and gives it with the tree", function()
        local answer = tree({ tree = { ENTRY }, truncated = false })
        answer.headers = { ["x-ratelimit-remaining"] = "55" }
        local github, state = harness({ redirect(LOCATION), tree({ full_name = "team/ideas" }), answer })

        assert.are.same(
            { entries = { ENTRY }, truncated = false, remaining = 55, renamed = "team/ideas" },
            github:tree("owner/notes", "main", TOKEN)
        )
        assert.are.same({
            OLD,
            "https://api.github.com/repositories/1296269",
            "https://api.github.com/repos/team/ideas/git/trees/main?recursive=1",
        }, urls(state))
        for _, params in ipairs(state.params) do
            assert.are.equal("Bearer " .. TOKEN, params.headers.authorization)
            assert.are.equal(false, params.redirect)
        end
    end)

    it("follows no other address", function()
        for _, location in ipairs({
            "https://example.com/repositories/1296269/git/trees/main",
            "http://api.github.com/repositories/1296269/git/trees/main",
            "https://api.github.com.example.com/repositories/1296269/git/trees/main",
            "https://api.github.com/repositories/../user/git/trees/main",
            "https://api.github.com/repositories//git/trees/main",
            "https://api.github.com/repos/team/ideas/git/trees/main",
        }) do
            local github, state = harness({ redirect(location) })

            assert.are.same({ nil, { kind = "moved" } }, { github:tree("owner/notes", "main", TOKEN) }, location)
            assert.are.same({ OLD }, urls(state), location)
        end
    end)

    it("refuses an answer without a usable name", function()
        for index, json in ipairs({ {}, { full_name = NULL }, { full_name = "a/b/c" }, NULL, "team/ideas" }) do
            local github, state = harness({ redirect(LOCATION), tree(json) })

            assert.are.same({ nil, { kind = "response" } }, { github:tree("owner/notes", "main", TOKEN) }, index)
            assert.are.equal(2, #state.params, index)
        end
    end)

    it("says the repository moved when the token cannot see it under the new name", function()
        local github = harness({ redirect(LOCATION), reply(404) })

        assert.are.same({ nil, { kind = "moved" } }, { github:tree("owner/notes", "main", TOKEN) })
    end)

    it("gives the error of the request that failed", function()
        local github = harness({ redirect(LOCATION), reply(401) })

        assert.are.same({ nil, { kind = "auth" } }, { github:tree("owner/notes", "main", TOKEN) })

        local missing = reply(404)
        github = harness({ redirect(LOCATION), tree({ full_name = "team/ideas" }), missing })

        assert.are.same(
            { nil, { kind = "not_found", repository = "team/ideas", branch = "main" } },
            { github:tree("owner/notes", "main", TOKEN) }
        )
    end)

    it("does not follow a second redirect", function()
        local github, state = harness({ redirect(LOCATION), tree({ full_name = "team/ideas" }), redirect(LOCATION) })

        assert.are.same({ nil, { kind = "moved" } }, { github:tree("owner/notes", "main", TOKEN) })
        assert.are.equal(3, #state.params)
    end)
end)

describe("github status codes", function()
    local function treeError(code, headers)
        local github = harness({ { result = 1, code = code, headers = headers, body = "{}" } })
        local result, err = github:tree("owner/notes.git", "fix/#1", TOKEN)
        assert.is_nil(result)
        return err
    end

    it("maps 401 to auth", function()
        assert.are.same({ kind = "auth" }, treeError(401, {}))
    end)

    it("maps 429 to rate_limit with or without the limit headers", function()
        assert.are.same({ kind = "rate_limit" }, treeError(429, {}))
        assert.are.same({ kind = "rate_limit" }, treeError(429, nil))
        assert.are.same({ kind = "rate_limit" }, treeError(429, { ["x-ratelimit-remaining"] = "12" }))
    end)

    it("maps 403 to rate_limit when no requests remain or GitHub asks to retry later", function()
        assert.are.same({ kind = "rate_limit" }, treeError(403, { ["x-ratelimit-remaining"] = "0" }))
        assert.are.same({ kind = "rate_limit" }, treeError(403, { ["retry-after"] = "60" }))
    end)

    it("maps any other 403 to http", function()
        assert.are.same({ kind = "http", status = 403 }, treeError(403, { ["x-ratelimit-remaining"] = "59" }))
        assert.are.same({ kind = "http", status = 403 }, treeError(403, {}))
        assert.are.same({ kind = "http", status = 403 }, treeError(403, nil))
    end)

    it("maps 404 to not_found naming the repository and the branch", function()
        assert.are.same({ kind = "not_found", repository = "owner/notes", branch = "fix/#1" }, treeError(404, {}))
    end)

    it("maps 409 to empty", function()
        assert.are.same({ kind = "empty" }, treeError(409, {}))
    end)

    it("maps every redirect to moved", function()
        for _, code in ipairs({ 300, 301, 302, 304, 307, 308, 399 }) do
            assert.are.same({ kind = "moved" }, treeError(code, { location = "https://example.com/" }), code)
        end
    end)

    it("maps any other code to http with the status, even without headers", function()
        for _, code in ipairs({ 201, 204, 299, 400, 402, 405, 408, 422, 500, 503 }) do
            assert.are.same({ kind = "http", status = code }, treeError(code, nil), code)
        end
    end)
end)

describe("github network errors", function()
    local function treeError(message)
        local github = harness({ { result = nil, code = message } })
        local result, err = github:tree("owner/notes", "main", TOKEN)
        assert.is_nil(result)
        return err
    end

    it("maps the refused proxy to proxy", function()
        assert.are.same({ kind = "proxy" }, treeError("proxy not supported"))
    end)

    it("maps a timeout and a silent TLS peer to timeout", function()
        assert.are.same({ kind = "timeout" }, treeError("timeout"))
        assert.are.same({ kind = "timeout" }, treeError("wantread"))
    end)

    it("maps a failed certificate check to certificate with the device date", function()
        assert.are.same({ kind = "certificate", date = "date %Y-%m-%d" }, treeError("certificate verify failed"))
    end)

    it("maps every other message to network with the message as the detail", function()
        local messages = {
            "host or service not provided, or not known",
            "connection refused",
            "closed",
            "No space left on device",
            "error loading CA locations (No such file or directory)",
            "tlsv1 alert protocol version",
            "hostname does not match certificate",
        }
        for _, message in ipairs(messages) do
            assert.are.same({ kind = "network", detail = message }, treeError(message))
        end
    end)
end)

describe("github timeouts", function()
    it("sets the KOReader file timeout before the request and resets it after in any outcome", function()
        local responses = {
            tree({ tree = {}, truncated = false }),
            { result = 1, code = 500, headers = {}, body = "" },
            { result = nil, code = "closed" },
            { result = 1, code = 200, headers = {}, body = "", throw = "boom" },
        }
        for _, response in ipairs(responses) do
            local github, state = harness({ response })

            github:tree("owner/notes", "main", TOKEN)

            assert.are.same({ "set 15 -1", "request", "reset" }, state.events)
        end
    end)

    it("turns an exception in the request into a bad response", function()
        local github = harness({ { result = 1, code = 200, headers = {}, body = "", throw = "boom" } })

        local result, err = github:tree("owner/notes", "main", TOKEN)

        assert.is_nil(result)
        assert.are.same({ kind = "response" }, err)
    end)

    it("turns an exception in the decoder into a bad response", function()
        local github = harness({ tree({ tree = {}, truncated = false }) })
        github.decode = function()
            error("decoder failed")
        end

        local result, err = github:tree("owner/notes", "main", TOKEN)

        assert.is_nil(result)
        assert.are.same({ kind = "response" }, err)
    end)
end)

describe("github.blob", function()
    local SHA = "0123456789abcdef0123456789abcdef01234567"
    local PATH = "/notes/.gitnotes/1.tmp"

    it("writes the raw blob into the file, closes it once and reports success", function()
        local github, state = harness({ { result = 1, code = 200, headers = {}, chunks = { "# Plan", "\n" } } })

        assert.is_true(github:blob("owner/notes.git", SHA, TOKEN, PATH))

        assert.are.equal(1, #state.files)
        local file = state.files[1]
        assert.are.equal(PATH, file.path)
        assert.are.equal("wb", file.mode)
        assert.are.same({ "# Plan", "\n" }, file.written)
        assert.are.equal(1, file.closed)
        assert.are.same({ "set 15 -1", "request", "reset" }, state.events)
    end)

    it("asks for the raw blob with the same verified request", function()
        local github, state = harness({ { result = 1, code = 200, headers = {}, body = "x" } })

        github:blob("owner/notes", SHA, TOKEN, PATH)

        local params = state.params[1]
        assert.are.equal("https://api.github.com/repos/owner/notes/git/blobs/" .. SHA, params.url)
        assert.are.equal("peer", params.verify)
        assert.are.equal("data/ca-bundle.crt", params.cafile)
        assert.are.equal(false, params.redirect)
        assert.are.same({
            ["authorization"] = "Bearer " .. TOKEN,
            ["x-github-api-version"] = "2022-11-28",
            ["accept"] = "application/vnd.github.raw+json",
            ["user-agent"] = "gitnotes",
        }, params.headers)
    end)

    it("reports a file that cannot be opened without a request", function()
        local github, state = harness({ file = { openError = PATH .. ": Permission denied" } })

        local result, err = github:blob("owner/notes", SHA, TOKEN, PATH)

        assert.is_nil(result)
        assert.are.same({ kind = "file", detail = PATH .. ": Permission denied" }, err)
        assert.are.same({}, state.events)
    end)

    it("rejects a malformed or missing repository without opening the file", function()
        for _, repository in ipairs({ "owner/..", false }) do
            local github, state = harness({})

            local result, err = github:blob(repository or nil, SHA, TOKEN, PATH)

            assert.is_nil(result)
            assert.are.same({ kind = "repository" }, err)
            assert.are.same({}, state.files)
            assert.are.same({}, state.events)
        end
    end)

    it("stops the request on a failed write and closes the file once", function()
        local github, state = harness({
            { result = 1, code = 200, headers = {}, chunks = { "a", "b" } },
            file = { writeError = "No space left on device" },
        })

        local result, err = github:blob("owner/notes", SHA, TOKEN, PATH)

        assert.is_nil(result)
        assert.are.same({ kind = "file", detail = "No space left on device" }, err)
        assert.are.equal(1, state.files[1].attempts)
        assert.are.equal(1, state.files[1].closed)
    end)

    it("reports a failed close as a file error", function()
        local github, state = harness({
            { result = 1, code = 200, headers = {}, body = "x" },
            file = { closeError = "No space left on device" },
        })

        local result, err = github:blob("owner/notes", SHA, TOKEN, PATH)

        assert.is_nil(result)
        assert.are.same({ kind = "file", detail = "No space left on device" }, err)
        assert.are.equal(1, state.files[1].closed)
    end)

    it("does not open the file for a sha it cannot put into the address", function()
        local github, state = harness({})

        local result, err = github:blob("owner/notes", NULL, TOKEN, PATH)

        assert.is_nil(result)
        assert.are.same({ kind = "response" }, err)
        assert.are.same({}, state.files)
    end)

    it("closes the file once and resets the timeout when setting the timeout throws", function()
        local github, state = harness({})
        github.setTimeout = function()
            error("socketutil failed")
        end

        local result, err = github:blob("owner/notes", SHA, TOKEN, PATH)

        assert.is_nil(result)
        assert.are.same({ kind = "response" }, err)
        assert.are.equal(1, state.files[1].closed)
        assert.are.same({ "reset" }, state.events)
    end)

    it("turns an exception outside the request into a bad response", function()
        local github, state = harness({})
        github.open = function()
            error("open failed")
        end

        local result, err = github:blob("owner/notes", SHA, TOKEN, PATH)

        assert.is_nil(result)
        assert.are.same({ kind = "response" }, err)
        assert.are.same({}, state.events)
    end)

    it("reports a status other than 200 and closes the file once", function()
        local cases = {
            {
                response = { result = 1, code = 404, headers = {}, body = '{"message":"Not Found"}' },
                err = {
                    kind = "not_found",
                    repository = "owner/notes",
                },
            },
            {
                response = { result = 1, code = 403, headers = { ["retry-after"] = "60" }, body = "" },
                err = {
                    kind = "rate_limit",
                },
            },
            { response = { result = 1, code = 408, body = "" }, err = { kind = "http", status = 408 } },
            { response = { result = 1, code = 302, headers = {}, body = "" }, err = { kind = "moved" } },
        }
        for _, case in ipairs(cases) do
            local github, state = harness({ case.response })

            local result, err = github:blob("owner/notes", SHA, TOKEN, PATH)

            assert.is_nil(result)
            assert.are.same(case.err, err)
            assert.are.equal(1, state.files[1].closed)
        end
    end)

    it("reports a network error or an exception in the request and closes the file once", function()
        local cases = {
            { message = "certificate verify failed", err = { kind = "certificate", date = "date %Y-%m-%d" } },
            { message = "connection refused", err = { kind = "network", detail = "connection refused" } },
            { message = "closed", err = { kind = "network", detail = "closed" } },
            { message = "wantread", err = { kind = "timeout" } },
            { throw = "boom", err = { kind = "response" } },
        }
        for _, case in ipairs(cases) do
            local github, state = harness({ { result = nil, code = case.message, throw = case.throw } })

            local result, err = github:blob("owner/notes", SHA, TOKEN, PATH)

            assert.is_nil(result)
            assert.are.same(case.err, err)
            assert.are.equal(1, state.files[1].closed)
            assert.are.same({ "set 15 -1", "request", "reset" }, state.events)
        end
    end)
end)

describe("github.raw", function()
    local PATH = "/notes/.gitnotes/1.tmp"

    it("asks for the file of the commit by its encoded path and sends no token", function()
        local github, state = harness({ { result = 1, code = 200, headers = {}, body = "text" } })

        assert.is_true(github:raw("owner/notes.git", COMMIT, "Поездки/C# 100%&?+.md", PATH))

        local request = state.params[1]
        assert.are.equal(
            "https://raw.githubusercontent.com/owner/notes/"
                .. COMMIT
                .. "/%D0%9F%D0%BE%D0%B5%D0%B7%D0%B4%D0%BA%D0%B8/C%23%20100%25%26%3F%2B.md",
            request.url
        )
        assert.are.equal("peer", request.verify)
        assert.is_false(request.redirect)
        assert.is_nil(request.headers.authorization)
        assert.is_nil(request.headers.accept)
        assert.are.equal(PATH, state.files[1].path)
        assert.are.same({ "text" }, state.files[1].written)
        assert.are.equal(1, state.files[1].closed)
    end)

    it("reports a refusal, a network error and an error of the disk by their kinds", function()
        local cases = {
            { { { result = 1, code = 429, headers = {}, body = "" } }, "rate_limit" },
            { { { result = 1, code = 404, headers = {}, body = "" } }, "not_found" },
            { { { result = nil, code = "timeout" } }, "timeout" },
            { { { result = 1, code = 200, headers = {}, body = "x" }, file = { writeError = "No space" } }, "file" },
        }
        for _, case in ipairs(cases) do
            local ok, err = harness(case[1]):raw("owner/notes", COMMIT, "A.md", PATH)

            assert.is_nil(ok, case[2])
            assert.are.equal(case[2], err.kind)
        end
        assert.are.same({ kind = "repository" }, select(2, harness({}):raw("owner", COMMIT, "A.md", PATH)))
        assert.are.same({ kind = "response" }, select(2, harness({}):raw("owner/notes", nil, "A.md", PATH)))
    end)
end)

describe("github commit of a tree", function()
    it("gives the commit only when GitHub names it by a whole SHA", function()
        for _, case in ipairs({ { COMMIT, COMMIT }, { "main" }, { COMMIT .. "0" }, { NULL }, { nil } }) do
            local json = { sha = case[1], tree = {}, truncated = false }
            local result = harness({ { result = 1, code = 200, headers = {}, body = "{}", json = json } }):tree(
                "owner/notes",
                "main",
                nil
            )

            assert.are.equal(case[2], result.commit)
        end
    end)
end)

describe("github.archive", function()
    local PATH = "/notes/.gitnotes-archive.tmp"
    local CODELOAD = "https://codeload.github.com/owner/notes/legacy.tar.gz/refs/heads/main?token=PASSMARK"

    local function redirect(location)
        return { result = 1, code = 302, headers = { location = location }, body = "" }
    end

    it("follows the redirect to codeload without the token and writes the archive into the file", function()
        local github, state = harness({
            redirect(CODELOAD),
            { result = 1, code = 200, headers = {}, chunks = { "gz", "ip" } },
        })

        assert.is_true(github:archive("owner/notes.git", "fix/#1", TOKEN, PATH, function() end))

        assert.are.equal(2, #state.params)
        local api, codeload = state.params[1], state.params[2]
        assert.are.equal("https://api.github.com/repos/owner/notes/tarball/fix/%231", api.url)
        assert.are.equal("Bearer " .. TOKEN, api.headers.authorization)
        assert.are.equal(CODELOAD, codeload.url)
        assert.is_nil(codeload.headers.authorization)
        for _, params in ipairs(state.params) do
            assert.are.equal("peer", params.verify)
            assert.are.equal("data/ca-bundle.crt", params.cafile)
            assert.are.equal(false, params.redirect)
            assert.are.equal("gitnotes", params.headers["user-agent"])
        end
        assert.are.equal(1, #state.files)
        local file = state.files[1]
        assert.are.equal(PATH, file.path)
        assert.are.equal("wb", file.mode)
        assert.are.same({ "gz", "ip" }, file.written)
        assert.are.equal(1, file.closed)
        assert.are.same({ "set 15 -1", "request", "reset", "set 15 -1", "request", "reset" }, state.events)
    end)

    it("hands the received byte count to the caller after every chunk", function()
        local counts = {}
        local github = harness({
            redirect(CODELOAD),
            { result = 1, code = 200, headers = {}, chunks = { "abc", "", "defg" } },
        })

        github:archive("owner/notes", "main", nil, PATH, function(count)
            table.insert(counts, count)
        end)

        assert.are.same({ 3, 3, 7 }, counts)
    end)

    it("takes only a 302 to codeload as the archive and never opens the file otherwise", function()
        local cases = {
            { response = redirect("https://example.com/owner/notes.tar.gz"), err = { kind = "moved" } },
            { response = redirect("http://codeload.github.com/owner/notes"), err = { kind = "moved" } },
            { response = redirect("https://codeload.github.com.example.com/x"), err = { kind = "moved" } },
            { response = { result = 1, code = 302, headers = {}, body = "" }, err = { kind = "moved" } },
            { response = { result = 1, code = 302, body = "" }, err = { kind = "moved" } },
            { response = { result = 1, code = 301, headers = { location = CODELOAD } }, err = { kind = "moved" } },
            {
                response = { result = 1, code = 200, headers = { location = CODELOAD } },
                err = { kind = "http", status = 200 },
            },
            {
                response = { result = 1, code = 404, headers = {}, body = "" },
                err = { kind = "not_found", repository = "owner/notes", branch = "main" },
            },
            { response = { result = 1, code = 401, headers = {}, body = "" }, err = { kind = "auth" } },
            { response = { result = nil, code = "closed" }, err = { kind = "network", detail = "closed" } },
        }
        for index, case in ipairs(cases) do
            local github, state = harness({ case.response })

            local result, err = github:archive("owner/notes", "main", TOKEN, PATH, function() end)

            assert.is_nil(result, index)
            assert.are.same(case.err, err, index)
            assert.are.equal(1, #state.params, index)
            assert.are.same({}, state.files, index)
        end
    end)

    it("maps the codeload answer like a blob answer and closes the file once", function()
        local cases = {
            {
                response = { result = 1, code = 404, headers = {}, body = "404: Not Found" },
                err = { kind = "not_found", repository = "owner/notes", branch = "main" },
            },
            { response = { result = 1, code = 503, headers = {}, body = "" }, err = { kind = "http", status = 503 } },
            { response = { result = 1, code = 302, headers = { location = CODELOAD } }, err = { kind = "moved" } },
            { response = { result = nil, code = "wantread" }, err = { kind = "timeout" } },
            {
                response = { result = 1, code = 200, headers = {}, body = "", throw = "boom" },
                err = { kind = "response" },
            },
        }
        for index, case in ipairs(cases) do
            local github, state = harness({ redirect(CODELOAD), case.response })

            local result, err = github:archive("owner/notes", "main", TOKEN, PATH, function() end)

            assert.is_nil(result, index)
            assert.are.same(case.err, err, index)
            assert.are.equal(1, state.files[1].closed, index)
        end
    end)

    it("stops on a failed write, a failed close or a file it cannot open", function()
        local cases = {
            { file = { writeError = "No space left on device" }, detail = "No space left on device" },
            { file = { closeError = "Input/output error" }, detail = "Input/output error" },
            { file = { openError = PATH .. ": Permission denied" }, detail = PATH .. ": Permission denied" },
        }
        for _, case in ipairs(cases) do
            local github = harness({
                redirect(CODELOAD),
                { result = 1, code = 200, headers = {}, chunks = { "a", "b" } },
                file = case.file,
            })

            local result, err = github:archive("owner/notes", "main", TOKEN, PATH, function() end)

            assert.is_nil(result)
            assert.are.same({ kind = "file", detail = case.detail }, err)
        end
    end)

    it("rejects a malformed repository or an empty branch without a request", function()
        local cases = {
            { repository = "owner/..", branch = "main", err = { kind = "repository" } },
            { repository = "owner/notes", branch = "", err = { kind = "branch" } },
            { repository = "owner/notes", err = { kind = "branch" } },
        }
        for _, case in ipairs(cases) do
            local github, state = harness({})

            local result, err = github:archive(case.repository, case.branch, TOKEN, PATH, function() end)

            assert.is_nil(result)
            assert.are.same(case.err, err)
            assert.are.same({}, state.events)
        end
    end)

    it("turns an exception in the progress callback into a bad response", function()
        local github = harness({ redirect(CODELOAD), { result = 1, code = 200, headers = {}, body = "x" } })

        local result, err = github:archive("owner/notes", "main", TOKEN, PATH, function()
            error("screen failed")
        end)

        assert.is_nil(result)
        assert.are.same({ kind = "response" }, err)
    end)
end)

describe("github writes", function()
    local DONE = { commit = { sha = COMMIT }, content = { sha = "bbbb" } }

    local WRITES = {
        put = function(github)
            return github:put("owner/notes", "main", "Work/Plan.md", "text", "aaaa", TOKEN)
        end,
        delete = function(github)
            return github:delete("owner/notes", "main", "Work/Plan.md", "aaaa", TOKEN)
        end,
    }

    it("put a note over the version it was made from and give the commit", function()
        local github, state = harness({ reply(200, DONE) })

        local result, err = github:put("owner/notes.git", "fix/#1", "Work/My plan.md", "text", "aaaa", TOKEN)

        assert.is_nil(err)
        assert.are.same({ commit = COMMIT }, result)
        assert.are.equal(1, #state.params)
        local params = state.params[1]
        assert.are.equal("PUT", params.method)
        assert.are.equal("https://api.github.com/repos/owner/notes/contents/Work/My%20plan.md", params.url)
        assert.are.equal("peer", params.verify)
        assert.are.equal(false, params.redirect)
        assert.are.same({
            ["authorization"] = "Bearer " .. TOKEN,
            ["x-github-api-version"] = "2022-11-28",
            ["accept"] = "application/vnd.github+json",
            ["user-agent"] = "gitnotes",
            ["content-type"] = "application/json",
            ["content-length"] = #"json of Update Work/My plan.md",
        }, params.headers)
        assert.are.same({
            { message = "Update Work/My plan.md", content = "base64 of text", sha = "aaaa", branch = "fix/#1" },
        }, state.encoded)
        assert.are.equal("json of Update Work/My plan.md", table.concat(state.sent))
        assert.are.same({ "set 15 -1", "request", "reset" }, state.events)
    end)

    it("put a new note without a version", function()
        local github, state = harness({ reply(201, DONE) })

        assert.are.same({ commit = COMMIT }, github:put("owner/notes", "main", "New.md", "text", nil, TOKEN))
        assert.are.same({ { message = "Create New.md", content = "base64 of text", branch = "main" } }, state.encoded)
    end)

    it("delete the version the note was made from", function()
        local github, state = harness({ reply(200, { commit = { sha = COMMIT }, content = NULL }) })

        assert.are.same({ commit = COMMIT }, WRITES.delete(github))
        assert.are.equal("DELETE", state.params[1].method)
        assert.are.equal("https://api.github.com/repos/owner/notes/contents/Work/Plan.md", state.params[1].url)
        assert.are.same({ { message = "Delete Work/Plan.md", sha = "aaaa", branch = "main" } }, state.encoded)
    end)

    it("succeed without a commit when the answer cannot be read", function()
        for name, write in pairs(WRITES) do
            for _, json in ipairs({ false, NULL, {}, { commit = NULL }, { commit = { sha = "short" } } }) do
                assert.are.same({}, write(harness({ reply(200, json or nil) })), name)
            end
        end
    end)

    local function errorOf(write, code, headers, message)
        local result, err = write(harness({ reply(code, { message = message }, headers) }))
        assert.is_nil(result)
        return err
    end

    it("name what GitHub answered", function()
        for _, write in pairs(WRITES) do
            assert.are.same({ kind = "auth" }, errorOf(write, 401, {}, "Bad credentials"))
            assert.are.same({ kind = "denied", detail = "No access" }, errorOf(write, 403, {}, "No access"))
            assert.are.same({ kind = "denied", detail = "Not Found" }, errorOf(write, 404, {}, "Not Found"))
            assert.are.same({ kind = "refused", detail = "Changed" }, errorOf(write, 409, {}, "Changed"))
            assert.are.same({ kind = "refused", detail = "Invalid" }, errorOf(write, 422, {}, "Invalid"))
            assert.are.same({ kind = "refused", detail = "Oops" }, errorOf(write, 502, {}, "Oops"))
            assert.are.same({ kind = "refused", detail = "HTTP 502" }, errorOf(write, 502, {}, nil))
            assert.are.same({ kind = "refused", detail = "HTTP 409" }, errorOf(write, 409, nil, NULL))
            assert.are.same({ kind = "moved" }, errorOf(write, 301, {}, "Moved Permanently"))
        end
    end)

    it("tell the request limit from missing rights", function()
        for _, write in pairs(WRITES) do
            assert.are.same({ kind = "rate_limit" }, errorOf(write, 429, {}, "Slow down"))
            assert.are.same({ kind = "rate_limit" }, errorOf(write, 403, { ["x-ratelimit-remaining"] = "0" }, "No"))
            assert.are.same({ kind = "rate_limit" }, errorOf(write, 403, { ["retry-after"] = "60" }, "No"))
            assert.are.same(
                { kind = "rate_limit" },
                errorOf(write, 403, {}, "You have exceeded a secondary rate limit.")
            )
        end
    end)

    it("name the network errors and never throw", function()
        for _, write in pairs(WRITES) do
            local _, timeout = write(harness({ { code = "wantread" } }))
            local _, thrown = write(harness({ { result = 1, code = 200, body = "", throw = "boom" } }))

            assert.are.same({ kind = "timeout" }, timeout)
            assert.are.same({ kind = "response" }, thrown)
        end
    end)

    it("send nothing to a repository or a branch without a name", function()
        local github, state = harness({})

        assert.are.same({ nil, { kind = "repository" } }, { github:put("owner", "main", "A.md", "a", nil, TOKEN) })
        assert.are.same({ nil, { kind = "branch" } }, { github:delete("owner/notes", "", "A.md", "aaaa", TOKEN) })
        assert.are.equal(0, #state.params)
    end)
end)

describe("github.merge", function()
    local MERGED = "89abcdef0123456789abcdef0123456789abcdef"
    local MINE = { text = "mine", base = "aaaa", commit = COMMIT, mode = "100755" }

    local function answers(replaced)
        local list = {
            reply(200, { sha = "aaaa" }),
            reply(200, { status = "ahead" }),
            reply(201, { sha = "tree" }),
            reply(201, { sha = "mine" }),
            reply(201, { sha = MERGED }),
        }
        for index, response in pairs(replaced or {}) do
            list[index] = response
        end
        return list
    end

    local function merge(replaced)
        local github, state = harness(answers(replaced))
        local result, err = github:merge("owner/notes", "main", "Work/Plan.md", MINE, TOKEN)
        return result, err, #state.params
    end

    it("puts the text on top of the commit it was made from and merges it into the branch", function()
        local github, state = harness(answers())

        local result, err = github:merge("owner/notes.git", "fix/#1", "Work/My plan.md", MINE, TOKEN)

        assert.is_nil(err)
        assert.are.same({ commit = MERGED }, result)
        local requests = {}
        for _, params in ipairs(state.params) do
            assert.are.equal("Bearer " .. TOKEN, params.headers.authorization)
            table.insert(requests, (params.method or "GET") .. " " .. params.url)
        end
        local api = "https://api.github.com/repos/owner/notes/"
        assert.are.same({
            "GET " .. api .. "contents/Work/My%20plan.md?ref=" .. COMMIT,
            "GET " .. api .. "compare/" .. COMMIT .. "...fix/%231?per_page=1&page=2",
            "POST " .. api .. "git/trees",
            "POST " .. api .. "git/commits",
            "POST " .. api .. "merges",
        }, requests)
        assert.are.same({
            {
                base_tree = COMMIT,
                tree = { { path = "Work/My plan.md", mode = "100755", type = "blob", content = "mine" } },
            },
            { message = "Update Work/My plan.md", tree = "tree", parents = { COMMIT } },
            { base = "fix/#1", head = "mine", commit_message = "Merge Work/My plan.md" },
        }, state.encoded)
    end)

    it("takes an answer without a text for success", function()
        assert.are.same({}, (merge({ [5] = reply(204) })))
    end)

    it("does not write when the note at the commit is not the one the text was made from", function()
        for _, response in ipairs({
            reply(200, { sha = "bbbb" }),
            reply(200, { { sha = "aaaa" } }),
            reply(200, NULL),
            reply(404, { message = "Not Found" }),
        }) do
            local result, err, requests = merge({ response })

            assert.is_nil(result)
            assert.are.same({ kind = "conflict" }, err)
            assert.are.equal(1, requests)
        end
    end)

    it("does not write when the commit is no longer in the history of the branch", function()
        for _, response in ipairs({
            reply(200, { status = "diverged" }),
            reply(200, { status = "behind" }),
            reply(200, NULL),
            reply(404, { message = "Not Found" }),
        }) do
            local result, err, requests = merge({ [2] = response })

            assert.is_nil(result)
            assert.are.same({ kind = "conflict" }, err)
            assert.are.equal(2, requests)
        end
        assert.are.same({ commit = MERGED }, (merge({ [2] = reply(200, { status = "identical" }) })))
    end)

    it("reports a conflict when GitHub does not take the text or cannot merge it", function()
        for step = 3, 5 do
            for _, code in ipairs({ 400, 409, 422 }) do
                local result, err, requests = merge({ [step] = reply(code, { message = "Merge conflict" }) })

                assert.is_nil(result)
                assert.are.same({ kind = "conflict" }, err)
                assert.are.equal(step, requests)
            end
        end
    end)

    it("stops at the failed request and names the failure", function()
        for step = 1, 5 do
            for _, case in ipairs({
                { reply(401), { kind = "auth" } },
                { reply(403, { message = "No access" }), { kind = "denied", detail = "No access" } },
                { reply(403, {}, { ["retry-after"] = "60" }), { kind = "rate_limit" } },
                { reply(502, { message = "Oops" }), { kind = "refused", detail = "Oops" } },
                { { code = "wantread" }, { kind = "timeout" } },
                { { result = 1, code = 200, body = "", throw = "boom" }, { kind = "response" } },
            }) do
                local result, err, requests = merge({ [step] = case[1] })

                assert.is_nil(result)
                assert.are.same(case[2], err)
                assert.are.equal(step, requests)
            end
        end
        local _, err = merge({ [3] = reply(404, { message = "Not Found" }) })
        assert.are.same({ kind = "denied", detail = "Not Found" }, err)
    end)

    it("sends nothing to a repository or a branch without a name", function()
        local github, state = harness({})

        assert.are.same({ nil, { kind = "repository" } }, { github:merge("owner", "main", "A.md", MINE, TOKEN) })
        assert.are.same({ nil, { kind = "branch" } }, { github:merge("owner/notes", "", "A.md", MINE, TOKEN) })
        assert.are.equal(0, #state.params)
    end)
end)

describe("github.move", function()
    local MOVED = "89abcdef0123456789abcdef0123456789abcdef"
    local NOTE = { sha = "aaaa", mode = "100755" }

    local function answers(replaced)
        local list =
            { reply(201, { sha = "tree" }), reply(201, { sha = MOVED }), reply(200, { ref = "refs/heads/main" }) }
        for index, response in pairs(replaced or {}) do
            list[index] = response
        end
        return list
    end

    local function move(replaced)
        local github, state = harness(answers(replaced))
        local result, err = github:move("owner/notes", "main", COMMIT, "Work/Plan.md", "Work/Next.md", NOTE, TOKEN)
        return result, err, #state.params
    end

    it("gives the note its new name and takes the old one away in one commit on top of the given one", function()
        local github, state = harness(answers())

        local result, err =
            github:move("owner/notes.git", "fix/#1", COMMIT, "Work/My plan.md", "Work/Next.md", NOTE, TOKEN)

        assert.is_nil(err)
        assert.are.same({ commit = MOVED }, result)
        local requests = {}
        for _, params in ipairs(state.params) do
            assert.are.equal("Bearer " .. TOKEN, params.headers.authorization)
            table.insert(requests, params.method .. " " .. params.url)
        end
        local api = "https://api.github.com/repos/owner/notes/"
        assert.are.same({
            "POST " .. api .. "git/trees",
            "POST " .. api .. "git/commits",
            "PATCH " .. api .. "git/refs/heads/fix/%231",
        }, requests)
        assert.are.same({
            {
                base_tree = COMMIT,
                tree = {
                    { path = "Work/Next.md", mode = "100755", type = "blob", sha = "aaaa" },
                    { path = "Work/My plan.md", mode = "100755", type = "blob", sha = NULL },
                },
            },
            { message = "Rename Work/My plan.md to Work/Next.md", tree = "tree", parents = { COMMIT } },
            { sha = MOVED, force = false },
        }, state.encoded)
    end)

    it("sends the text of the reader as a blob of any bytes when the note was edited too", function()
        local github, state = harness({ reply(201, { sha = "blob" }), unpack(answers()) })
        local note = { sha = "aaaa", mode = "100644", text = "mine" }

        local result = github:move("owner/notes", "main", COMMIT, "A.md", "B.md", note, TOKEN)

        assert.are.same({ commit = MOVED }, result)
        assert.are.equal("POST", state.params[1].method)
        assert.are.equal("https://api.github.com/repos/owner/notes/git/blobs", state.params[1].url)
        assert.are.same({ content = "base64 of mine", encoding = "base64" }, state.encoded[1])
        assert.are.same({
            { path = "B.md", mode = "100644", type = "blob", sha = "blob" },
            { path = "A.md", mode = "100644", type = "blob", sha = NULL },
        }, state.encoded[2].tree)
        assert.are.equal(4, #state.params)
    end)

    it("does not build the commit when GitHub does not take the text", function()
        local github, state = harness({ reply(422, { message = "Invalid" }) })

        local result, err = github:move("owner/notes", "main", COMMIT, "A.md", "B.md", { sha = "aaaa", text = "mine" })

        assert.is_nil(result)
        assert.are.same({ kind = "refused", detail = "Invalid" }, err)
        assert.are.equal(1, #state.params)
    end)

    it("stops at the failed request and names the failure", function()
        for step = 1, 3 do
            for _, case in ipairs({
                { reply(401), { kind = "auth" } },
                { reply(403, { message = "No access" }), { kind = "denied", detail = "No access" } },
                { reply(404, { message = "Not Found" }), { kind = "denied", detail = "Not Found" } },
                { reply(403, {}, { ["retry-after"] = "60" }), { kind = "rate_limit" } },
                { reply(409, { message = "Empty" }), { kind = "refused", detail = "Empty" } },
                { reply(422, { message = "Not a fast forward" }), { kind = "refused", detail = "Not a fast forward" } },
                { reply(502, { message = "Oops" }), { kind = "refused", detail = "Oops" } },
                { { code = "wantread" }, { kind = "timeout" } },
                { { result = 1, code = 200, body = "", throw = "boom" }, { kind = "response" } },
            }) do
                local result, err, requests = move({ [step] = case[1] })

                assert.is_nil(result)
                assert.are.same(case[2], err)
                assert.are.equal(step, requests)
            end
        end
    end)

    it("does not move the branch to a commit GitHub did not name", function()
        local result, err, requests = move({ [2] = reply(201, { sha = "short" }) })

        assert.is_nil(result)
        assert.are.same({ kind = "refused" }, err)
        assert.are.equal(2, requests)
    end)

    it("sends nothing without a repository, a branch or a commit to build on", function()
        local github, state = harness({})

        assert.are.same(
            { nil, { kind = "repository" } },
            { github:move("owner", "main", COMMIT, "A.md", "B.md", NOTE) }
        )
        assert.are.same({ nil, { kind = "branch" } }, { github:move("owner/notes", "", COMMIT, "A.md", "B.md", NOTE) })
        assert.are.same(
            { nil, { kind = "refused" } },
            { github:move("owner/notes", "main", nil, "A.md", "B.md", NOTE) }
        )
        assert.are.equal(0, #state.params)
    end)
end)

describe("github errors", function()
    local function mentions(value, mark)
        local found = false
        if type(value) == "table" then
            for key, item in pairs(value) do
                found = found or mentions(key, mark) or mentions(item, mark)
            end
        else
            found = tostring(value):find(mark, 1, true) ~= nil
        end
        return found
    end

    it("never carry the token", function()
        local function treeError(responses, repository, branch)
            return select(2, harness(responses):tree(repository, branch, TOKEN))
        end
        local function blobError(responses)
            return select(2, harness(responses):blob("owner/notes", "abcd", TOKEN, "/tmp/1.tmp"))
        end
        local responses = {
            { result = 1, code = 401, headers = {}, body = "" },
            { result = 1, code = 403, headers = { ["x-ratelimit-remaining"] = "0" }, body = "" },
            { result = 1, code = 403, headers = {}, body = "" },
            { result = 1, code = 404, headers = {}, body = "" },
            { result = 1, code = 409, headers = {}, body = "" },
            { result = 1, code = 301, headers = {}, body = "" },
            { result = 1, code = 500, headers = {}, body = "" },
            { result = nil, code = "proxy not supported" },
            { result = nil, code = "wantread" },
            { result = nil, code = "certificate verify failed" },
            { result = nil, code = "connection refused" },
            { result = 1, code = 200, headers = {}, body = "", throw = "boom" },
        }
        local errors = {}
        for _, response in ipairs(responses) do
            table.insert(errors, treeError({ response }, "owner/notes", "main"))
            table.insert(errors, blobError({ response }))
        end
        local broken = { result = 1, code = 200, headers = {}, body = "{x", decodeError = "Invalid value." }
        table.insert(errors, treeError({ broken }, "owner/notes", "main"))
        table.insert(errors, treeError({}, "owner/..", "main"))
        table.insert(errors, treeError({}, "owner/notes", ""))
        table.insert(errors, blobError({ file = { openError = "denied" } }))
        table.insert(errors, blobError({ { result = 1, code = 200, body = "a" }, file = { writeError = "full" } }))

        assert.are.equal(29, #errors)
        for _, err in ipairs(errors) do
            assert.is_string(err.kind)
            assert.is_false(mentions(err, "TOKENMARK"))
        end
    end)

    it("never carry the token or the codeload address of the archive", function()
        local location = "https://codeload.github.com/owner/notes/legacy.tar.gz/main?token=PASSMARK"
        local redirect = { result = 1, code = 302, headers = { location = location }, body = "" }
        local answers = {
            { result = 1, code = 404, headers = {}, body = "" },
            { result = 1, code = 500, headers = {}, body = "" },
            { result = nil, code = "connection refused" },
            { result = 1, code = 200, headers = {}, body = "", throw = "boom" },
        }
        local cases = {
            { { result = 1, code = 302, headers = { location = "https://example.com/?token=PASSMARK" }, body = "" } },
            { { result = 1, code = 301, headers = { location = location }, body = "" } },
            { redirect, { result = 1, code = 200, body = "a" }, file = { writeError = "full" } },
            { redirect, file = { openError = "denied" } },
            { redirect, redirect },
        }
        for _, answer in ipairs(answers) do
            table.insert(cases, { answer })
            table.insert(cases, { redirect, answer })
        end
        for index, responses in ipairs(cases) do
            local _, err = harness(responses):archive("owner/notes", "main", TOKEN, "/tmp/a.tmp", function() end)

            assert.is_string(err.kind, index)
            assert.is_false(mentions(err, "TOKENMARK"), index)
            assert.is_false(mentions(err, "PASSMARK"), index)
        end
    end)
end)

describe("github.repositoryName", function()
    it("takes an owner with an underscore, as in the names of managed users", function()
        assert.are.equal("mona_octo/notes", GitHub.repositoryName("mona_octo/notes"))
    end)

    it("gives the name that requests use, without the .git tail", function()
        assert.are.equal("owner/notes", GitHub.repositoryName("owner/notes"))
        assert.are.equal("Owner/Notes", GitHub.repositoryName("Owner/Notes.git"))
    end)

    it("rejects what a request would reject", function()
        for _, repository in ipairs({ "owner", "owner/notes/x", "owner/..", "o.wner/notes", "owner/.git", "" }) do
            assert.is_nil(GitHub.repositoryName(repository), repository)
        end
        assert.is_nil(GitHub.repositoryName(nil))
    end)
end)
