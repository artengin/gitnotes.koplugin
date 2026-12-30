local lfs = require("lfs")
local Config = require("gitnotes/config")

local function copied(value)
    local result = value
    if type(value) == "table" then
        result = {}
        for key, item in pairs(value) do
            result[key] = copied(item)
        end
    end
    return result
end

local function purge(path)
    if lfs.attributes(path, "mode") == "directory" then
        for name in lfs.dir(path) do
            if name ~= "." and name ~= ".." then
                purge(path .. "/" .. name)
            end
        end
    end
    return os.remove(path)
end

local function lower(text)
    return (text:lower():gsub("\195\137", "\195\169"):gsub("\206\145", "\206\177"):gsub("\206\169", "\207\137"))
end

local function newWorld(data)
    local root = os.tmpname()
    os.remove(root)
    local w = {
        root = root,
        settingsDir = root .. "/settings",
        notes = root .. "/notes",
        cache = root .. "/data/cache/gitnotes",
        steps = 0,
        events = {},
        refused = {},
    }
    for _, dir in ipairs({ root, w.settingsDir, root .. "/data", root .. "/data/cache" }) do
        assert(lfs.mkdir(dir))
    end

    local function short(path)
        return path:sub(#root + 2)
    end

    function w.step(event)
        w.steps = w.steps + 1
        if w.steps == w.crashAt then
            error("crash before " .. event, 0)
        end
        table.insert(w.events, event)
    end

    local function guarded(name, operation)
        return function(path, ...)
            w.step(name .. " " .. short(path))
            local result, err, code
            if w.refused[name] and w.refused[name](path) then
                result, err, code = nil, "Permission denied", 13
            else
                result, err, code = operation(path, ...)
            end
            return result, err, code
        end
    end

    function w.read(path)
        local content
        local file = io.open(path, "rb")
        if file then
            content = file:read("*a")
            file:close()
        end
        return content
    end

    w.fs = {
        readFile = w.read,
        writeFile = guarded("write", function(path, content)
            local file, err = io.open(path, "wb")
            local ok = file ~= nil
            if file then
                ok, err = file:write(content)
                file:close()
            end
            return ok or nil, err
        end),
        rename = guarded("rename", os.rename),
        remove = guarded("remove", os.remove),
        purgeDir = guarded("purge", function(path)
            local result, err, code = nil, "No such file or directory", 2
            if lfs.attributes(path, "mode") then
                result, err, code = purge(path)
            end
            return result, err, code
        end),
        dir = lfs.dir,
        mode = function(path)
            return lfs.symlinkattributes(path, "mode")
        end,
        realpath = function(path)
            local result
            if lfs.attributes(path, "mode") then
                local pipe = io.popen("realpath '" .. path .. "'")
                result = pipe:read("*l")
                pipe:close()
            end
            return result
        end,
    }

    local function newSettings(values)
        local settings = { data = values, saved = copied(values), flushed = 0, file = w.settingsDir .. "/gitnotes.lua" }
        function settings:readSetting(key, default)
            if default and not self:has(key) then
                self.data[key] = default
            end
            return self.data[key]
        end
        function settings:saveSetting(key, value)
            self.data[key] = value
            return self
        end
        function settings:delSetting(key)
            self.data[key] = nil
            return self
        end
        function settings:has(key)
            return self.data[key] ~= nil
        end
        function settings:flush()
            w.step("flush")
            self.flushed = self.flushed + 1
            self.saved = copied(self.data)
        end
        return settings
    end

    w.settings = newSettings(data or {})

    function w.config()
        return Config.new({
            settings = w.settings,
            settings_dir = w.settingsDir,
            cache_dir = w.cache,
            default_notes_dir = w.notes,
            fs = w.fs,
            lower = lower,
        })
    end

    function w.restart()
        w.settings = newSettings(copied(w.settings.saved))
        w.crashAt = nil
        return w.config()
    end

    function w.write(path, content)
        local at = root
        for segment in short(path):gmatch("([^/]+)/") do
            at = at .. "/" .. segment
            lfs.mkdir(at)
        end
        local file = assert(io.open(path, "wb"))
        file:write(content)
        file:close()
    end

    function w.list(dir)
        local names = {}
        if lfs.attributes(dir, "mode") == "directory" then
            for name in lfs.dir(dir) do
                if name ~= "." and name ~= ".." then
                    table.insert(names, name)
                end
            end
        end
        table.sort(names)
        return names
    end

    function w.mkdir(path)
        w.write(path .. "/.keep", "")
        os.remove(path .. "/.keep")
    end

    function w.destroy()
        purge(root)
    end

    return w
end

describe("config repositories", function()
    local w

    before_each(function()
        w = newWorld()
    end)

    after_each(function()
        w.destroy()
    end)

    it("creates an entry with the normalized name, the main branch and no token, without its folder", function()
        local config = w.config()

        local entry = config:add("artengin/notes.git", "notes")

        assert.are.same({ repository = "artengin/notes", branch = "main", folder = "notes" }, entry)
        assert.are.same({ entry }, config:entries())
        assert.are.same({ "notes" }, config:folders())
        assert.are.same({ entry }, w.settings.saved.repositories)
        assert.are.same({ nil, "missing" }, { config:token("notes") })
        assert.is_nil(w.fs.mode(w.notes .. "/notes"))
    end)

    it("keeps the entries in the order they were added", function()
        local config = w.config()

        config:add("artengin/work", "work")
        config:add("artengin/obsidian", "obsidian")

        assert.are.same({ "work", "obsidian" }, config:folders())
        assert.are.equal("artengin/obsidian", config:entry("obsidian").repository)
        assert.is_nil(config:entry("notes"))
    end)

    it("suggests the repository name as the folder", function()
        local config = w.config()

        for repository, folder in pairs({
            ["artengin/work"] = "work",
            ["artengin/.github"] = "github",
            ["artengin/notes.git"] = "notes",
            ["artengin/..."] = "notes",
            ["artengin/.my.notes."] = "my.notes",
        }) do
            assert.are.equal(folder, config:suggestFolder(repository), repository)
        end
    end)

    it("suggests the next free name when an entry holds the name in any letter case", function()
        local config = w.config()
        config:add("artengin/Work", "Work")

        assert.are.equal("work-2", config:suggestFolder("other/work"))
        assert.are.equal("Work-2", config:suggestFolder("artengin/Work"))
        config:add("other/work", "work-2")
        assert.are.equal("work-3", config:suggestFolder("third/work"))
    end)

    it("suggests the next free name when the notes folder already holds a folder with it in any letter case", function()
        local config = w.config()
        w.mkdir(w.notes .. "/Work")

        assert.are.equal("work-2", config:suggestFolder("artengin/work"))
        w.mkdir(w.notes .. "/WORK-2")
        assert.are.equal("work-3", config:suggestFolder("artengin/work"))
    end)

    it("refuses a folder name an entry or a folder in the notes folder holds in any letter case", function()
        local config = w.config()
        config:add("artengin/work", "work")
        w.mkdir(w.notes .. "/Obsidian")
        local flushed = w.settings.flushed

        assert.are.same({ nil, "taken" }, { config:add("other/notes", "WORK") })
        assert.are.same({ nil, "taken" }, { config:add("artengin/vault", "obsidian") })
        assert.are.same({ "work" }, config:folders())
        assert.are.equal(flushed, w.settings.flushed)
    end)

    it("compares folder names in any letter case beyond ASCII", function()
        local config = w.config()
        w.mkdir(w.notes .. "/éte")
        w.mkdir(w.notes .. "/Ωmega")
        config:add("artengin/alpha", "Αlpha")

        assert.are.same({ nil, "taken" }, { config:add("artengin/notes", "Éte") })
        assert.are.same({ nil, "taken" }, { config:add("artengin/notes", "ωmega") })
        assert.are.same({ nil, "taken" }, { config:add("artengin/notes", "αlpha") })
        assert.are.equal("notes", config:add("artengin/notes", "notes").folder)
    end)

    it("refuses a folder name too long for the files of the entry", function()
        local config = w.config()

        assert.are.same({ nil, "unsafe" }, { config:add("artengin/notes", ("n"):rep(234)) })
        assert.are.equal(("w"):rep(233), config:add("artengin/work", ("w"):rep(233)).folder)
    end)

    it("sees the folders of a notes folder that is a symbolic link", function()
        local config = w.config()
        w.mkdir(w.root .. "/target/Work")
        assert(lfs.link(w.root .. "/target", w.notes, true))

        assert.are.equal("work-2", config:suggestFolder("artengin/work"))
        assert.are.same({ nil, "taken" }, { config:add("artengin/work", "work") })
    end)

    it("refuses an empty or unsafe folder name", function()
        local config = w.config()

        for _, folder in ipairs({ "", "a/b", "a\\b", ".", "..", ".notes", "a:b", "a?", "notes.", "notes ", "a\tb" }) do
            assert.are.same({ nil, "unsafe" }, { config:add("artengin/notes", folder) }, folder)
        end
        assert.are.same({}, config:entries())
        assert.are.equal(0, w.settings.flushed)
    end)

    it("refuses a repository that is not owner/name", function()
        local config = w.config()
        config:add("artengin/work", "work")

        assert.are.same({ nil, "invalid" }, { config:add("artengin", "notes") })
        assert.are.same({ nil, "invalid" }, { config:setRepository("work", "artengin/") })
        assert.are.equal("artengin/work", config:entry("work").repository)
    end)

    it("refuses a repository that is already in the list in another letter case", function()
        local config = w.config()
        config:add("artengin/work", "work")
        config:add("artengin/obsidian", "obsidian")

        assert.are.same({ nil, "duplicate" }, { config:checkRepository("Artengin/Work.git") })
        assert.are.same({ nil, "duplicate" }, { config:add("Artengin/Work.git", "work-2") })
        assert.are.same({ nil, "duplicate" }, { config:setRepository("obsidian", "ARTENGIN/work") })
        assert.are.equal("artengin/obsidian", config:entry("obsidian").repository)
        assert.are.same({ "work", "obsidian" }, config:folders())
    end)

    it("checks the repository it is given and lets an entry keep its own name in another case", function()
        local config = w.config()
        config:add("artengin/work", "work")

        assert.are.same({ "artengin/notes" }, { config:checkRepository("artengin/notes.git") })
        assert.are.same({ "Artengin/Work" }, { config:checkRepository("Artengin/Work", "work") })
        assert.is_true(config:setRepository("work", "Artengin/Work.git"))
        assert.are.equal("Artengin/Work", config:entry("work").repository)
    end)

    it("keeps the folder when the repository or the branch changes", function()
        local config = w.config()
        config:add("artengin/work", "work")

        assert.is_true(config:setRepository("work", "artengin/notes.git"))
        assert.are.same(
            { { repository = "artengin/notes", branch = "main", folder = "work" } },
            w.settings.saved.repositories
        )
        assert.is_true(config:setBranch("work", "draft"))

        assert.are.same(
            { { repository = "artengin/notes", branch = "draft", folder = "work" } },
            w.settings.saved.repositories
        )
    end)

    it("saves the notes folder shared by every entry", function()
        local config = w.config()

        assert.are.equal(w.notes, config:notesDir())
        config:setNotesDir("/mnt/ext1/gitnotes")

        assert.are.equal("/mnt/ext1/gitnotes", w.settings.saved.notes_dir)
        assert.are.equal("/mnt/ext1/gitnotes", config:notesDir())
    end)

    it("gives the files of an entry by its folder", function()
        local config = w.config()
        config:setNotesDir("/mnt/ext1/gitnotes")
        config:add("artengin/work", "work")

        assert.are.equal(w.settingsDir .. "/gitnotes.work.token", config:tokenPath("work"))
        assert.are.equal(w.settingsDir .. "/gitnotes.work.manifest", config:manifestPath("work"))
        assert.are.equal("/mnt/ext1/gitnotes/work", config:notesPath("work"))
        assert.are.equal(w.cache .. "/work", config:cachePath("work"))
    end)

    it("writes nothing for an entry that is not in the list", function()
        local config = w.config()
        config:entries()
        config:entry("gone")
        assert.is_false(w.settings:has("repositories"))

        assert.are.same({ nil, "entry" }, { config:setRepository("gone", "artengin/work") })
        assert.are.same({ nil, "entry" }, { config:setBranch("gone", "draft") })
        assert.are.same({ nil, "entry" }, { config:setToken("gone", "ghp_next") })
        assert.are.same({ nil, "entry" }, { config:removeToken("gone") })
        assert.are.same({ nil, "entry" }, { config:remove("gone") })
        config:add("artengin/work", "work")
        w.events, w.settings.flushed = {}, 0
        assert.are.same({ nil, "entry" }, { config:setToken("WORK", "ghp_next") })
        assert.are.same({ nil, "entry" }, { config:remove("Work") })
        assert.is_nil(config:entry("WORK"))

        assert.are.equal(0, w.settings.flushed)
        assert.are.same({}, w.events)
        assert.are.same({}, w.list(w.settingsDir))
    end)
end)

describe("config changes of an entry", function()
    local w, config

    before_each(function()
        w = newWorld()
        config = w.config()
        config:add("artengin/work", "work")
        config:add("artengin/obsidian", "obsidian")
    end)

    after_each(function()
        w.destroy()
    end)

    it("are empty until a note is marked", function()
        assert.are.same({}, config:changes("work"))
        assert.are.same({}, config:changes("gone"))
        assert.is_false(config:unsent())
    end)

    it("are saved in their own entry and survive a restart", function()
        config:mark("work", "Plan.md", { kind = "edited", commit = "c1" })
        config:mark("work", "Old.md", { kind = "deleted", commit = "c1" })

        config = w.restart()

        assert.are.same({
            ["Plan.md"] = { kind = "edited", commit = "c1" },
            ["Old.md"] = { kind = "deleted", commit = "c1" },
        }, config:changes("work"))
        assert.are.same({}, config:changes("obsidian"))
        assert.is_true(config:unsent())
    end)

    local function backupOf(content)
        w.write(w.settings.file, content)
        w.write(w.settings.file .. ".old", "return { 'older' }")
        local flush = w.settings.flush
        local current, backup
        w.settings.flush = function(...)
            current, backup = w.read(w.settings.file), w.read(w.settings.file .. ".old")
            return flush(...)
        end
        config:mark("work", "Plan.md", { kind = "edited" })
        assert.is_nil(current)
        return backup
    end

    it("leave the previous settings beside the new ones for a break during the write", function()
        assert.are.equal("return { 'previous' }", backupOf("return { 'previous' }"))
    end)

    it("never replace the good copy of the settings with a broken one", function()
        for _, broken in ipairs({ "", "return { 'prev" }) do
            assert.are.equal("return { 'older' }", backupOf(broken))
        end
    end)

    it("move to another name in one write and leave the other repositories alone", function()
        config:mark("work", "A.md", { kind = "edited" })
        config:mark("obsidian", "A.md", { kind = "deleted" })
        local flushed = w.settings.flushed

        config:move("work", "A.md", "B.md", { kind = "edited", from = "A.md" })

        assert.are.equal(flushed + 1, w.settings.flushed)
        config = w.restart()
        assert.are.same({ ["B.md"] = { kind = "edited", from = "A.md" } }, config:changes("work"))
        assert.are.same({ ["A.md"] = { kind = "deleted" } }, config:changes("obsidian"))
    end)

    it("go away one by one", function()
        config:mark("work", "Plan.md", { kind = "edited" })
        config:mark("work", "Old.md", { kind = "deleted" })

        config:mark("work", "Plan.md", nil)
        config = w.restart()
        assert.are.same({ ["Old.md"] = { kind = "deleted" } }, config:changes("work"))
        config:mark("work", "Old.md", nil)

        assert.are.same({}, w.restart():changes("work"))
        assert.is_false(config:unsent())
    end)

    it("are not written for an entry that is gone", function()
        local flushed = w.settings.flushed

        config:mark("gone", "Plan.md", { kind = "edited" })
        config:setCommit("gone", "c1")

        assert.are.equal(flushed, w.settings.flushed)
    end)

    it("come with the commit of the last synchronization, saved only when it is new", function()
        assert.is_nil(config:entry("work").commit)

        config:setCommit("work", "c1")
        local flushed = w.settings.flushed
        config:setCommit("work", "c1")

        assert.are.equal(flushed, w.settings.flushed)
        assert.are.equal("c1", w.restart():entry("work").commit)
    end)

    it("keep the repository and the branch until they are sent", function()
        config:mark("work", "Plan.md", { kind = "edited" })

        assert.are.same({ nil, "unsent" }, { config:setRepository("work", "artengin/other") })
        assert.are.same({ nil, "unsent" }, { config:setBranch("work", "draft") })
        assert.are.equal("artengin/work", config:entry("work").repository)
        assert.are.equal("main", config:entry("work").branch)
        assert.is_true(config:setRepository("obsidian", "artengin/other"))
        assert.is_true(config:setBranch("obsidian", "draft"))
    end)

    it("allow the same repository and branch to be saved again", function()
        config:mark("work", "Plan.md", { kind = "edited" })

        assert.is_true(config:setRepository("work", "Artengin/Work.git"))
        assert.is_true(config:setBranch("work", "main"))
    end)

    it("keep the notes folder of all repositories until they are sent", function()
        config:mark("work", "Plan.md", { kind = "edited" })

        assert.are.same({ nil, "unsent" }, { config:setNotesDir("/mnt/ext1/other") })
        assert.are.equal(w.notes, config:notesDir())
        assert.is_true(config:setNotesDir(w.notes))
        config:mark("work", "Plan.md", nil)
        assert.is_true(config:setNotesDir("/mnt/ext1/other"))
        assert.are.equal("/mnt/ext1/other", config:notesDir())
    end)

    it("do not stop the repository from taking its new name on GitHub", function()
        config:mark("work", "Plan.md", { kind = "edited" })

        assert.is_true(config:adoptName("work", "team/ideas"))

        assert.are.equal("team/ideas", config:entry("work").repository)
        assert.are.same({ ["Plan.md"] = { kind = "edited" } }, config:changes("work"))
        assert.are.same({ nil, "duplicate" }, { config:adoptName("work", "artengin/obsidian") })
        assert.are.same({ nil, "entry" }, { config:adoptName("gone", "team/other") })
    end)
end)

describe("config token of an entry", function()
    local w, config

    before_each(function()
        w = newWorld()
        config = w.config()
        config:add("artengin/work", "work")
        config:add("artengin/obsidian", "obsidian")
    end)

    after_each(function()
        w.destroy()
    end)

    it("saves the token without the whitespace around it and reads it back", function()
        assert.is_true(config:setToken("work", " \t github_pat_11ABC_def0\r\n"))

        assert.are.same({ "github_pat_11ABC_def0" }, { config:token("work") })
        assert.are.equal("github_pat_11ABC_def0", w.read(w.settingsDir .. "/gitnotes.work.token"))
    end)

    it("reads a token file that was written by hand", function()
        local path = w.settingsDir .. "/gitnotes.work.token"

        w.write(path, "github_pat_11ABC_def0\n")
        assert.are.same({ "github_pat_11ABC_def0" }, { config:token("work") })
        w.write(path, " \n")
        assert.are.same({ nil, "empty" }, { config:token("work") })
        w.write(path, "export TOKEN=github_pat_11ABC\n")
        assert.are.same({ nil, "invalid" }, { config:token("work") })
    end)

    it("keeps the token of an entry away from the other entries", function()
        config:setToken("work", "ghp_work")

        assert.are.same({ nil, "missing" }, { config:token("obsidian") })
        config:setToken("obsidian", "ghp_obsidian")
        assert.are.same({ "ghp_work" }, { config:token("work") })
        assert.are.same({ "ghp_obsidian" }, { config:token("obsidian") })
    end)

    it("refuses characters a GitHub token never has and keeps the previous token", function()
        config:setToken("work", "ghp_previous")

        for _, text in ipairs({ "GitHub token ghp_next", "GitHub token\nghp_next", "ghp-next", "ghp_néxt" }) do
            assert.are.same({ nil, "invalid" }, { config:setToken("work", text) })
        end

        assert.are.same({ "ghp_previous" }, { config:token("work") })
        assert.are.same({ "gitnotes.work.token" }, w.list(w.settingsDir))
    end)

    it("refuses an empty input and keeps the previous token", function()
        config:setToken("work", "ghp_previous")

        for _, text in ipairs({ "", " \t\r\n" }) do
            assert.are.same({ nil, "empty" }, { config:setToken("work", text) })
        end

        assert.are.same({ "ghp_previous" }, { config:token("work") })
        assert.are.same({ "gitnotes.work.token" }, w.list(w.settingsDir))
    end)

    it("keeps the previous token when the new one cannot be written", function()
        config:setToken("work", "ghp_previous")
        local write = w.fs.writeFile
        w.fs.writeFile = function(path, data)
            write(path, data:sub(1, 4))
            return nil, "No space left on device"
        end

        assert.are.same({ nil, "file", "No space left on device" }, { config:setToken("work", "ghp_next") })

        assert.are.same({ "ghp_previous" }, { config:token("work") })
        assert.are.same({ "gitnotes.work.token" }, w.list(w.settingsDir))
    end)

    it("keeps the previous token when the new one cannot take its place", function()
        config:setToken("work", "ghp_previous")
        w.refused.rename = function()
            return true
        end

        assert.are.same({ nil, "file", "Permission denied" }, { config:setToken("work", "ghp_next") })

        assert.are.same({ "ghp_previous" }, { config:token("work") })
        assert.are.same({ "gitnotes.work.token" }, w.list(w.settingsDir))
    end)

    it("removes the token file of the entry only", function()
        config:setToken("work", "ghp_work")
        config:setToken("obsidian", "ghp_obsidian")

        assert.is_true(config:removeToken("work"))

        assert.are.same({ nil, "missing" }, { config:token("work") })
        assert.are.same({ "gitnotes.obsidian.token" }, w.list(w.settingsDir))
    end)

    it("removes a token that is already gone", function()
        assert.is_true(config:removeToken("work"))
    end)

    it("reports a token that cannot be removed", function()
        config:setToken("work", "ghp_previous")
        w.refused.remove = function()
            return true
        end

        assert.are.same({ nil, "Permission denied" }, { config:removeToken("work") })

        assert.are.same({ "ghp_previous" }, { config:token("work") })
    end)
end)

describe("config remove", function()
    local w, config

    before_each(function()
        w = newWorld()
        config = w.config()
        config:add("artengin/work", "work")
        config:add("artengin/obsidian", "obsidian")
        for _, folder in ipairs({ "work", "obsidian" }) do
            config:setToken(folder, "ghp_" .. folder)
            w.write(config:manifestPath(folder), "gitnotes manifest 1\n")
            w.write(config:manifestPath(folder) .. ".bak", "gitnotes manifest 1\n")
            w.write(config:manifestPath(folder) .. ".new", "gitnotes manifest 1\n")
            w.write(config:cachePath(folder) .. "/Work/Plan.md", "copy")
            w.write(config:notesPath(folder) .. "/Work/Plan.md", "# Plan")
        end
        w.events = {}
    end)

    after_each(function()
        w.destroy()
    end)

    it("removes the token, the manifest and the copies, then the entry, and keeps the notes", function()
        assert.is_true(config:remove("work"))

        assert.are.same({
            "remove settings/gitnotes.work.token",
            "remove settings/gitnotes.work.manifest.bak",
            "remove settings/gitnotes.work.manifest.new",
            "remove settings/gitnotes.work.manifest",
            "purge data/cache/gitnotes/work",
            "remove settings/gitnotes.lua",
            "flush",
        }, w.events)
        assert.are.same({ "obsidian" }, config:folders())
        assert.are.same(
            { { repository = "artengin/obsidian", branch = "main", folder = "obsidian" } },
            w.settings.saved.repositories
        )
        assert.are.same({
            "gitnotes.obsidian.manifest",
            "gitnotes.obsidian.manifest.bak",
            "gitnotes.obsidian.manifest.new",
            "gitnotes.obsidian.token",
        }, w.list(w.settingsDir))
        assert.are.same({ "obsidian" }, w.list(w.cache))
        assert.are.equal("# Plan", w.read(w.notes .. "/work/Work/Plan.md"))
    end)

    it("removes an entry that has no token, no manifest and no copies yet", function()
        config:add("artengin/notes", "notes")
        w.events = {}

        assert.is_true(config:remove("notes"))

        assert.are.same({ "work", "obsidian" }, config:folders())
    end)

    it("keeps the entry and its files when the token cannot be removed", function()
        w.refused.remove = function(path)
            return path:find("%.token$") ~= nil
        end

        assert.are.same({ nil, "Permission denied" }, { config:remove("work") })

        assert.are.same({ "work", "obsidian" }, config:folders())
        assert.are.equal(2, #w.settings.saved.repositories)
        assert.are.same({ "ghp_work" }, { config:token("work") })
        assert.are.equal("gitnotes manifest 1\n", w.read(config:manifestPath("work")))
        assert.are.same({ "obsidian", "work" }, w.list(w.cache))
    end)

    it("keeps the entry when the journal cannot be removed", function()
        w.refused.remove = function(path)
            return path:find("%.new$") ~= nil
        end

        assert.are.same({ nil, "Permission denied" }, { config:remove("work") })

        assert.are.same({ "work", "obsidian" }, config:folders())
        assert.are.same({ "obsidian", "work" }, w.list(w.cache))
    end)

    it("keeps the entry when the manifest cannot be removed", function()
        w.refused.remove = function(path)
            return path:find("%.manifest$") ~= nil
        end

        assert.are.same({ nil, "Permission denied" }, { config:remove("work") })

        assert.are.same({ "work", "obsidian" }, config:folders())
        assert.are.same({ "obsidian", "work" }, w.list(w.cache))
    end)
end)

describe("config migrate", function()
    local w

    local function oldWorld(data)
        w = newWorld(data or { repository = "artengin/work.git", branch = "draft" })
        w.settings.data.notes_dir = w.notes
        w.settings.saved.notes_dir = w.notes
        w.write(w.settingsDir .. "/gitnotes.token", "ghp_old")
        w.write(w.settingsDir .. "/gitnotes.manifest", "gitnotes manifest 1\n")
        w.write(w.cache .. "/Work/Plan.md", "copy")
        w.write(w.notes .. "/Plan.md", "# Plan")
        return w
    end

    local function state()
        return {
            settings = w.settings.saved,
            files = w.list(w.settingsDir),
            token = w.read(w.settingsDir .. "/gitnotes.work.token"),
            manifest = w.read(w.settingsDir .. "/gitnotes.work.manifest"),
            cache = w.fs.mode(w.cache),
            notes = w.read(w.notes .. "/Plan.md"),
        }
    end

    local MIGRATED = {
        settings = { repositories = { { repository = "artengin/work", branch = "draft", folder = "work" } } },
        files = { "gitnotes.work.manifest", "gitnotes.work.token" },
        token = "ghp_old",
        manifest = "gitnotes manifest 1\n",
        notes = "# Plan",
    }

    local function migrated(fields)
        local result = copied(MIGRATED)
        result.settings.notes_dir = w.notes
        for name, value in pairs(fields or {}) do
            result[name] = value
        end
        return result
    end

    after_each(function()
        w.destroy()
    end)

    it("moves the repository, the branch, the token and the manifest of v0.1.0 into one entry", function()
        oldWorld()

        assert.is_true(w.config():migrate())

        assert.are.same({
            "rename settings/gitnotes.token",
            "rename settings/gitnotes.manifest",
            "purge data/cache/gitnotes",
            "flush",
        }, w.events)
        assert.are.same(migrated(), state())
    end)

    it("takes the main branch when v0.1.0 kept the default", function()
        oldWorld({ repository = "artengin/work" })

        w.config():migrate()

        assert.are.equal("main", w.settings.saved.repositories[1].branch)
    end)

    it("names the folder like Add, past the folders the notes folder already holds", function()
        oldWorld()
        w.mkdir(w.notes .. "/work")

        w.config():migrate()

        assert.are.equal("work-2", w.settings.saved.repositories[1].folder)
        assert.are.equal("ghp_old", w.read(w.settingsDir .. "/gitnotes.work-2.token"))
    end)

    it("migrates without a token file", function()
        oldWorld()
        os.remove(w.settingsDir .. "/gitnotes.token")

        assert.is_true(w.config():migrate())

        local expected = migrated({ files = { "gitnotes.work.manifest" } })
        expected.token = nil
        assert.are.same(expected, state())
    end)

    it("keeps a token that already lies under the new name", function()
        oldWorld()
        os.rename(w.settingsDir .. "/gitnotes.token", w.settingsDir .. "/gitnotes.work.token")

        assert.is_true(w.config():migrate())

        assert.are.same(migrated(), state())
    end)

    it("stops before the settings when a file cannot be renamed, and finishes on the next start", function()
        oldWorld()
        w.refused.rename = function(path)
            return path:find("manifest") ~= nil
        end

        assert.are.same({ nil, "Permission denied" }, { w.config():migrate() })
        assert.are.equal("artengin/work.git", w.settings.saved.repository)
        assert.is_nil(w.settings.saved.repositories)

        w.refused.rename = nil
        assert.is_true(w.restart():migrate())
        assert.are.same(migrated(), state())
    end)

    it("gives the same result after a break between any two steps", function()
        oldWorld()
        w.config():migrate()
        local steps = #w.events
        w.destroy()

        for crash = 1, steps do
            oldWorld()
            w.crashAt = crash

            assert.has_error(function()
                w.config():migrate()
            end)
            assert.is_true(w.restart():migrate())
            assert.are.same(migrated(), state(), "break before step " .. crash)
            w.destroy()
        end
        oldWorld()
    end)

    it("writes nothing without a repository of v0.1.0", function()
        w = newWorld({ notes_dir = "/mnt/ext1/gitnotes" })
        local config = w.config()

        assert.is_true(config:migrate())

        assert.are.same({}, config:entries())
        assert.are.same({}, w.events)
        assert.are.same({ notes_dir = "/mnt/ext1/gitnotes" }, w.settings.saved)
    end)

    it("writes nothing when the list of repositories is already there", function()
        local entries = { { repository = "artengin/obsidian", branch = "main", folder = "obsidian" } }
        oldWorld({ repository = "artengin/work", repositories = entries })

        assert.is_true(w.config():migrate())

        assert.are.same({}, w.events)
        assert.are.same({ "gitnotes.manifest", "gitnotes.token" }, w.list(w.settingsDir))
        assert.are.same(entries, w.settings.saved.repositories)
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
