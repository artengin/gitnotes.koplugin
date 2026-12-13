local Config = require("gitnotes/config")

local function tokenFile(content)
    local path = os.tmpname()
    local file = assert(io.open(path, "wb"))
    file:write(content)
    file:close()
    return path
end

describe("config.readToken", function()
    local path

    after_each(function()
        os.remove(path)
    end)

    it("reads the token without the trailing line break", function()
        path = tokenFile("github_pat_11ABC_def0\n")

        assert.are.same({ "github_pat_11ABC_def0" }, { Config.readToken(path) })
    end)

    it("reports a missing file", function()
        path = os.tmpname()
        os.remove(path)

        assert.are.same({ nil, "missing" }, { Config.readToken(path) })
    end)

    it("reports a file with nothing but whitespace", function()
        path = tokenFile(" \n")

        assert.are.same({ nil, "empty" }, { Config.readToken(path) })
    end)

    it("reports characters that a GitHub token never has", function()
        path = tokenFile("export TOKEN=github_pat_11ABC\n")

        assert.are.same({ nil, "invalid" }, { Config.readToken(path) })
    end)
end)
