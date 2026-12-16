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

describe("config settings", function()
    local function newConfig()
        local settings = { values = {}, flushed = 0 }
        function settings:readSetting(name, default)
            local value = self.values[name]
            if value == nil then
                value = default
            end
            return value
        end
        function settings:saveSetting(name, value)
            self.values[name] = value
        end
        function settings:flush()
            self.flushed = self.flushed + 1
        end
        local options = { settings = settings, settings_dir = "/data/settings", default_notes_dir = "/notes" }
        return Config.new(options), settings
    end

    it("saves the repository, the branch and the notes folder at once", function()
        local config, settings = newConfig()

        config:setRepository("artengin/notes")
        config:setBranch("draft")
        config:setNotesDir("/mnt/ext1/gitnotes")

        assert.are.equal("artengin/notes", config:repository())
        assert.are.equal("draft", config:branch())
        assert.are.equal("/mnt/ext1/gitnotes", config:notesDir())
        assert.are.equal(3, settings.flushed)
    end)

    it("keeps the manifest next to the settings", function()
        local config = newConfig()

        assert.are.equal("/data/settings/gitnotes.manifest", config:manifestPath())
    end)
end)
