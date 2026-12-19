local lfs = require("lfs")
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

describe("config token input", function()
    local dir, config

    local function writeFile(path, data)
        local file, err = io.open(path, "wb")
        local ok = file ~= nil
        if file then
            ok, err = file:write(data)
            file:close()
        end
        return ok or nil, err
    end

    local function newConfig(overrides)
        local fs = { writeFile = writeFile, rename = os.rename, remove = os.remove }
        for name, value in pairs(overrides or {}) do
            fs[name] = value
        end
        return Config.new({ settings = {}, settings_dir = dir, default_notes_dir = "/notes", fs = fs })
    end

    local function files()
        local names = {}
        for name in lfs.dir(dir) do
            if name ~= "." and name ~= ".." then
                table.insert(names, name)
            end
        end
        table.sort(names)
        return names
    end

    before_each(function()
        dir = os.tmpname()
        os.remove(dir)
        assert(lfs.mkdir(dir))
        config = newConfig()
    end)

    after_each(function()
        for _, name in ipairs(files()) do
            os.remove(dir .. "/" .. name)
        end
        lfs.rmdir(dir)
    end)

    it("saves the token without the whitespace around it and reads it back", function()
        assert.is_true(config:setToken(" \t github_pat_11ABC_def0\r\n"))

        assert.are.same({ "github_pat_11ABC_def0" }, { config:token() })
        local file = assert(io.open(config:tokenPath(), "rb"))
        assert.are.equal("github_pat_11ABC_def0", file:read("*a"))
        file:close()
    end)

    it("refuses characters a GitHub token never has and keeps the previous token", function()
        config:setToken("ghp_previous")

        for _, text in ipairs({ "GitHub token ghp_next", "GitHub token\nghp_next", "ghp-next", "ghp_néxt" }) do
            assert.are.same({ nil, "invalid" }, { config:setToken(text) })
        end

        assert.are.same({ "ghp_previous" }, { config:token() })
        assert.are.same({ "gitnotes.token" }, files())
    end)

    it("refuses an empty input and keeps the previous token", function()
        config:setToken("ghp_previous")

        for _, text in ipairs({ "", " \t\r\n" }) do
            assert.are.same({ nil, "empty" }, { config:setToken(text) })
        end

        assert.are.same({ "ghp_previous" }, { config:token() })
        assert.are.same({ "gitnotes.token" }, files())
    end)
    it("keeps the previous token when the new one cannot be written", function()
        config:setToken("ghp_previous")
        local failing = newConfig({
            writeFile = function(path, data)
                writeFile(path, data:sub(1, 4))
                return nil, "No space left on device"
            end,
        })

        assert.are.same({ nil, "file", "No space left on device" }, { failing:setToken("ghp_next") })

        assert.are.same({ "ghp_previous" }, { config:token() })
        assert.are.same({ "gitnotes.token" }, files())
    end)

    it("keeps the previous token when the new one cannot take its place", function()
        config:setToken("ghp_previous")
        local failing = newConfig({
            rename = function()
                return nil, "Permission denied"
            end,
        })

        assert.are.same({ nil, "file", "Permission denied" }, { failing:setToken("ghp_next") })

        assert.are.same({ "ghp_previous" }, { config:token() })
        assert.are.same({ "gitnotes.token" }, files())
    end)
    it("removes the token file", function()
        config:setToken("ghp_previous")

        assert.is_true(config:removeToken())

        assert.are.same({ nil, "missing" }, { config:token() })
        assert.are.same({}, files())
    end)

    it("removes a token that is already gone", function()
        assert.is_true(config:removeToken())
    end)

    it("reports a token that cannot be removed", function()
        config:setToken("ghp_previous")
        local failing = newConfig({
            remove = function()
                return nil, "Permission denied", 13
            end,
        })

        assert.are.same({ nil, "Permission denied" }, { failing:removeToken() })

        assert.are.same({ "ghp_previous" }, { config:token() })
    end)
end)

describe("config.wholeToken", function()
    local hex = "0123456789abcdef0123456789abcdef01234567"

    it("knows the forms of a whole GitHub token", function()
        local fine_grained =
            "github_pat_11ABCDEFG0abcdefghijkl_mnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789abcdefghi"
        local classic = "ghp_abcdefghijklmnopqrstuvwxyzABCDEFGHIJ"

        for _, token in ipairs({ fine_grained, classic, hex }) do
            assert.is_true(Config.wholeToken(token), token)
        end
    end)

    it("doubts a piece that a long press selects and a hex string of another length", function()
        for _, token in ipairs({
            "github",
            "11ABCDEFG0abcdefghijkl",
            hex:sub(2),
            hex .. "8",
            "github_pat_11ABCDEFG0abcdefghijkl",
            "ghp_",
        }) do
            assert.is_false(Config.wholeToken(token), token)
        end
    end)
end)
