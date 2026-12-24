local Config = require("gitnotes/config")
local Manifest = require("gitnotes/manifest")
local Notes = require("gitnotes/notes")

local ROOT = "/books/gitnotes/work"
local MANIFEST = "/settings/gitnotes.work.manifest"

local function sha(text)
    local value = 7
    for index = 1, #text do
        value = (value * 33 + text:byte(index)) % 4294967296
    end
    return string.format("%040x", value)
end

local function blob(content)
    return sha("blob " .. #content .. "\0" .. content)
end

local function newWorld(files, entry)
    local w = { files = {}, flushed = 0, onDisk = {} }
    local fs = {
        realpath = function(path)
            return path
        end,
        readFile = function(path)
            return w.files[path]
        end,
        size = function(path)
            return w.files[path] and #w.files[path]
        end,
        open = function(path)
            local content, read = w.files[path], false
            return content
                and {
                    read = function()
                        local chunk = not read and content ~= "" and content or nil
                        read = true
                        return chunk
                    end,
                    close = function() end,
                }
        end,
        flush = function(path)
            table.insert(w.onDisk, path)
            return true
        end,
        remove = function() end,
        rename = function() end,
    }
    local values = {
        notes_dir = "/books/gitnotes",
        repositories = {
            { repository = "artengin/work", branch = "main", folder = "work", commit = "c1" },
        },
    }
    for name, value in pairs(entry or {}) do
        values.repositories[1][name] = value
    end
    local config = Config.new({
        settings = {
            file = "/settings/gitnotes.lua",
            readSetting = function(_, name)
                return values[name]
            end,
            saveSetting = function(_, name, value)
                values[name] = value
            end,
            flush = function()
                w.flushed = w.flushed + 1
            end,
        },
        settings_dir = "/settings",
        fs = fs,
        lower = string.lower,
    })
    local shas = {}
    for path, content in pairs(files) do
        w.files[ROOT .. "/" .. path] = content
        shas[path] = blob(content)
    end

    function w.saveManifest(path, fields)
        local manifest = { repo = "artengin/work", branch = "main", notes = ROOT, files = shas, lfs = {} }
        for name, value in pairs(fields or {}) do
            manifest[name] = value
        end
        w.files[path] = Manifest.serialize(manifest)
    end

    function w.changes()
        return config:changes("work")
    end

    function w.edit(relative)
        return w.notes:edit({ file = ROOT .. "/" .. relative, relative = relative, folder = "work" })
    end

    w.saveManifest(MANIFEST)
    w.notes = Notes.new({
        config = config,
        fs = fs,
        lower = string.lower,
        sha1 = function()
            local parts = {}
            return function(text)
                local result
                if text then
                    table.insert(parts, text)
                else
                    result = sha(table.concat(parts))
                end
                return result
            end
        end,
    })
    return w
end

describe("editing a note", function()
    it("marks the note before it is opened in the editor", function()
        local w = newWorld({ ["Work/Plan.md"] = "v1" })

        local session, reason = w.edit("Work/Plan.md")

        assert.is_nil(reason)
        assert.are.equal(ROOT .. "/Work/Plan.md", session.file)
        assert.are.same({ ["Work/Plan.md"] = { kind = "edited", commit = "c1" } }, w.changes())
        assert.are.equal(1, w.flushed)
    end)

    it("keeps the first commit of a note edited before", function()
        local w = newWorld({ ["Plan.md"] = "v1" }, {
            commit = "c2",
            changes = { ["Plan.md"] = { kind = "edited", commit = "c1", sent = "s1" } },
        })

        w.edit("Plan.md")

        assert.are.same({ ["Plan.md"] = { kind = "edited", commit = "c1", sent = "s1" } }, w.changes())
    end)

    it("marks the note by its name in the repository", function()
        local w = newWorld({ ["Work/Plan.md"] = "v1" })
        w.files[ROOT .. "/work/plan.md"] = "v1"

        w.edit("work/plan.md")

        assert.are.same({ ["Work/Plan.md"] = { kind = "edited", commit = "c1" } }, w.changes())
    end)

    it("marks a note not sent yet by the name it was marked with", function()
        local change = { kind = "edited", commit = "c1" }
        local w = newWorld({ ["Plan.md"] = "v1" }, { changes = { ["New.md"] = change } })
        w.files[ROOT .. "/new.md"] = "text"

        w.edit("new.md")

        assert.are.same({ ["New.md"] = change }, w.changes())
    end)

    it("needs a synchronization when the notes are from another source", function()
        for _, fields in ipairs({
            { repo = "artengin/other" },
            { branch = "draft" },
            { notes = "/books/old/work" },
        }) do
            local w = newWorld({ ["Plan.md"] = "v1" })
            w.saveManifest(MANIFEST, fields)

            local session, reason = w.edit("Plan.md")

            assert.is_nil(session)
            assert.are.equal("source", reason)
            assert.are.same({}, w.changes())
        end
    end)

    it("needs a synchronization when the list of synchronized files is lost", function()
        local w = newWorld({ ["Plan.md"] = "v1" })
        w.files[MANIFEST] = nil

        assert.are.equal("source", select(2, w.edit("Plan.md")))
        assert.are.same({}, w.changes())
    end)

    it("takes the copy of the list of synchronized files when the list is damaged", function()
        local w = newWorld({ ["Plan.md"] = "v1" })
        w.saveManifest(MANIFEST .. ".bak")
        w.files[MANIFEST] = ""

        assert.is_nil(select(2, w.edit("Plan.md")))
    end)

    it("refuses a name the synchronization would skip", function()
        for _, path in ipairs({ "Draw.excalidraw.md", ".hidden/Plan.md", "Why?.md", "a:b/Plan.md" }) do
            local w = newWorld({ ["Plan.md"] = "v1" })
            w.files[ROOT .. "/" .. path] = "text"

            local session, reason = w.edit(path)

            assert.is_nil(session, path)
            assert.are.equal("name", reason, path)
            assert.are.same({}, w.changes(), path)
        end
    end)
end)

describe("closing the editor", function()
    it("keeps the mark of a changed note", function()
        local w = newWorld({ ["Plan.md"] = "v1" })
        local session = w.edit("Plan.md")
        w.files[session.file] = "mine"

        assert.are.equal("changed", w.notes:finish(session))
        assert.are.same({ session.file }, w.onDisk)
        assert.are.same({ ["Plan.md"] = { kind = "edited", commit = "c1" } }, w.changes())
    end)

    it("takes the mark back when the text is the same", function()
        local w = newWorld({ ["Plan.md"] = "v1" })
        local session = w.edit("Plan.md")

        assert.are.equal("same", w.notes:finish(session))
        assert.are.same({}, w.changes())
    end)

    it("leaves an earlier change as it was when the text is the same", function()
        for _, kind in ipairs({ "edited", "restore" }) do
            local change = { kind = kind, commit = "c1", sent = "s1" }
            local w = newWorld({ ["Plan.md"] = "mine" }, { changes = { ["Plan.md"] = change } })
            local session = w.edit("Plan.md")

            assert.are.equal("same", w.notes:finish(session))
            assert.are.same({ ["Plan.md"] = change }, w.changes())
        end
    end)

    it("takes the mark back when the note was left empty or was deleted", function()
        local w = newWorld({ ["Plan.md"] = "v1", ["Old.md"] = "v1" }, {
            changes = { ["Old.md"] = { kind = "deleted", commit = "c1" } },
        })
        local emptied, deleted = w.edit("Plan.md"), w.edit("Old.md")
        w.files[emptied.file] = ""
        w.files[deleted.file] = nil

        assert.are.equal("empty", w.notes:finish(emptied))
        assert.are.equal("empty", w.notes:finish(deleted))
        assert.are.same({}, w.changes())
    end)
end)
