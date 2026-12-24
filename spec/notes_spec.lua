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
    local w = { files = {}, flushed = 0, onDisk = {}, forgotten = {} }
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
        mode = function(path)
            local mode = w.files[path] and "file" or nil
            for file in pairs(w.files) do
                if file:sub(1, #path + 1) == path .. "/" then
                    mode = "directory"
                end
            end
            return mode
        end,
        dir = function(dir)
            local names = {}
            for file in pairs(w.files) do
                if file:sub(1, #dir + 1) == dir .. "/" then
                    names[file:sub(#dir + 2):match("^[^/]+")] = true
                end
            end
            return pairs(names)
        end,
        writeFile = function(path, text)
            if not w.failure then
                w.files[path] = text
            end
            return not w.failure or nil, w.failure
        end,
        remove = function(path)
            if not w.failure then
                w.files[path] = nil
            end
            return not w.failure or nil, w.failure
        end,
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
        cache_dir = "/cache",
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

    function w.delete(relative)
        return w.notes:delete({ file = ROOT .. "/" .. relative, relative = relative, folder = "work" })
    end

    function w.create(dir, name)
        return w.notes:create({ folder = "work", relative = dir }, name)
    end

    w.saveManifest(MANIFEST)
    w.notes = Notes.new({
        config = config,
        fs = fs,
        metadata = {
            deleted = function(path)
                table.insert(w.forgotten, { path = path, present = w.files[path] ~= nil })
            end,
        },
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

describe("creating a note", function()
    it("makes an empty file and marks it before the editor", function()
        local w = newWorld({ ["Work/Plan.md"] = "v1" })

        local session, reason = w.create("Work", "New idea")

        assert.is_nil(reason)
        assert.are.equal(ROOT .. "/Work/New idea.md", session.file)
        assert.are.equal("", w.files[session.file])
        assert.are.same({ ["Work/New idea.md"] = { kind = "edited", commit = "c1" } }, w.changes())
    end)

    it("makes a note at the root of the repository", function()
        local w = newWorld({ ["Plan.md"] = "v1" })

        assert.are.equal(ROOT .. "/New.md", w.create("", "New").file)
    end)

    it("takes a name written with the extension", function()
        for _, name in ipairs({ "New.md", "New.MD" }) do
            local w = newWorld({ ["Plan.md"] = "v1" })

            assert.are.equal(ROOT .. "/New.md", w.create("", name).file)
        end
    end)

    it("refuses a name the synchronization would skip or another folder", function()
        for _, name in ipairs({ "", ".md", ".hidden", "Why?", "Draw.excalidraw", "a/b", "../b", ("a"):rep(253) }) do
            local w = newWorld({ ["Plan.md"] = "v1" })

            local session, reason = w.create("", name)

            assert.is_nil(session, name)
            assert.are.equal("name", reason, name)
            assert.are.same({}, w.changes(), name)
        end
    end)

    it("refuses a name taken in any letter case", function()
        local w = newWorld({ ["Work/Plan.md"] = "v1", ["Work/Lost.md"] = "v1" }, {
            changes = { ["Work/Sent.md"] = { kind = "edited", commit = "c1" } },
        })
        w.files[ROOT .. "/Work/Lost.md"] = nil
        w.files[ROOT .. "/Work/Own.md"] = "own"
        w.files[ROOT .. "/Work/Sent.md"] = "new"

        for _, name in ipairs({ "plan", "lost", "own", "sent" }) do
            local session, reason = w.create("Work", name)

            assert.is_nil(session, name)
            assert.are.equal("taken", reason, name)
        end
        assert.are.equal("v1", w.files[ROOT .. "/Work/Plan.md"])
        assert.are.equal("own", w.files[ROOT .. "/Work/Own.md"])
    end)

    it("keeps the name of an edited note taken when its file is gone", function()
        local w = newWorld({ ["Plan.md"] = "v1" }, {
            changes = { ["Plan.md"] = { kind = "edited", commit = "c1" } },
        })
        w.files[ROOT .. "/Plan.md"] = nil

        assert.are.equal("taken", select(2, w.create("", "Plan")))
    end)

    it("makes a note not sent yet again under the name it was marked with", function()
        local w = newWorld({ ["Plan.md"] = "v1" }, {
            changes = { ["New.md"] = { kind = "edited", commit = "c1" } },
        })

        assert.are.equal(ROOT .. "/New.md", w.create("", "new").file)
        assert.are.same({ ["New.md"] = { kind = "edited", commit = "c1" } }, w.changes())
    end)

    it("refuses a folder the synchronization would skip", function()
        local w = newWorld({ ["Plan.md"] = "v1" })

        assert.are.equal("name", select(2, w.create(".drafts", "New")))
        assert.are.same({}, w.changes())
    end)

    it("puts a deleted note back under its name in the repository", function()
        local w = newWorld({ ["Plan.md"] = "v1" }, {
            commit = "c2",
            changes = { ["Plan.md"] = { kind = "deleted", commit = "c1" } },
        })
        w.files[ROOT .. "/Plan.md"] = nil

        assert.are.equal(ROOT .. "/Plan.md", w.create("", "plan").file)
        assert.are.same({ ["Plan.md"] = { kind = "edited", commit = "c1" } }, w.changes())
    end)

    it("needs a synchronization when the notes are from another source or were never synchronized", function()
        local w = newWorld({ ["Plan.md"] = "v1" })
        w.saveManifest(MANIFEST, { branch = "draft" })
        assert.are.equal("source", select(2, w.create("", "New")))

        w.files[MANIFEST] = nil
        assert.are.equal("source", select(2, w.create("", "New")))
        assert.are.same({}, w.changes())
    end)

    it("leaves no mark when the file cannot be written", function()
        local w = newWorld({ ["Plan.md"] = "v1" })
        w.failure = "Read-only file system"

        local session, reason, detail = w.create("", "New")

        assert.is_nil(session)
        assert.are.equal("file", reason)
        assert.are.equal("Read-only file system", detail)
        assert.are.same({}, w.changes())
    end)
end)

describe("closing the editor of a new note", function()
    it("keeps the note with a text", function()
        local w = newWorld({ ["Plan.md"] = "v1" })
        local session = w.create("", "New")
        w.files[session.file] = "text"

        assert.are.equal("changed", w.notes:finish(session))
        assert.are.same({ session.file }, w.onDisk)
        assert.are.same({ ["New.md"] = { kind = "edited", commit = "c1" } }, w.changes())
    end)

    it("leaves nothing of a note without a text", function()
        local change = { kind = "deleted", commit = "c1" }
        local w = newWorld({ ["Plan.md"] = "v1", ["Old.md"] = "v1" }, { changes = { ["Old.md"] = change } })
        w.files[ROOT .. "/Old.md"] = nil
        local kept, deleted = w.create("", "New"), w.create("", "Old")
        w.files[deleted.file] = nil

        assert.are.equal("discarded", w.notes:finish(kept))
        assert.are.equal("discarded", w.notes:finish(deleted))
        assert.is_nil(w.files[kept.file])
        assert.are.same({ ["Old.md"] = change }, w.changes())
    end)
end)

describe("deleting a note", function()
    it("removes the note, its bookmarks and its copy, and marks it to be deleted on GitHub", function()
        local w = newWorld({ ["Work/Plan.md"] = "v1", ["Work/Other.md"] = "v1" })
        local file = ROOT .. "/Work/Plan.md"
        w.files["/cache/work/Work/Plan.md"] = "copy"

        local deleted, reason = w.delete("Work/Plan.md")

        assert.is_true(deleted)
        assert.is_nil(reason)
        assert.is_nil(w.files[file])
        assert.is_nil(w.files["/cache/work/Work/Plan.md"])
        assert.are.same({ { path = file, present = true } }, w.forgotten)
        assert.are.equal("v1", w.files[ROOT .. "/Work/Other.md"])
        assert.are.same({ ["Work/Plan.md"] = { kind = "deleted", commit = "c1" } }, w.changes())
    end)

    it("keeps the first commit of a note edited before", function()
        local w = newWorld({ ["Plan.md"] = "v1" }, {
            commit = "c2",
            changes = { ["Plan.md"] = { kind = "edited", commit = "c1", sent = "s1" } },
        })

        w.delete("Plan.md")

        assert.are.same({ ["Plan.md"] = { kind = "deleted", commit = "c1", sent = "s1" } }, w.changes())
    end)

    it("leaves no mark of a note GitHub never had", function()
        local w = newWorld({ ["Plan.md"] = "v1" }, { changes = { ["New.md"] = { kind = "edited", commit = "c1" } } })
        w.files[ROOT .. "/New.md"] = "text"

        assert.is_true(w.delete("New.md"))
        assert.is_nil(w.files[ROOT .. "/New.md"])
        assert.are.same({}, w.changes())
    end)

    it("marks a new note that may have reached GitHub", function()
        local w = newWorld({ ["Plan.md"] = "v1" }, {
            changes = { ["New.md"] = { kind = "edited", commit = "c1", sent = "s1" } },
        })
        w.files[ROOT .. "/New.md"] = "text"

        w.delete("New.md")

        assert.are.same({ ["New.md"] = { kind = "deleted", commit = "c1", sent = "s1" } }, w.changes())
    end)

    it("does not delete on GitHub a file kept in Git LFS", function()
        local w = newWorld({ ["Plan.md"] = "v1" })
        w.saveManifest(MANIFEST, { lfs = { ["Plan.md"] = true } })

        assert.is_true(w.delete("Plan.md"))
        assert.are.same({}, w.changes())
    end)

    it("marks the note by its name in the repository", function()
        local w = newWorld({ ["Work/Plan.md"] = "v1" })
        w.files[ROOT .. "/work/plan.md"] = "v1"
        w.files["/cache/work/work/plan.md"] = "copy"

        w.delete("work/plan.md")

        assert.is_nil(w.files[ROOT .. "/work/plan.md"])
        assert.is_nil(w.files["/cache/work/work/plan.md"])
        assert.are.same({ ["Work/Plan.md"] = { kind = "deleted", commit = "c1" } }, w.changes())
    end)

    it("leaves the note when the notes are from another source or its name is not synchronized", function()
        local w = newWorld({ ["Plan.md"] = "v1" })
        w.files[ROOT .. "/Why?.md"] = "text"
        assert.are.equal("name", select(2, w.delete("Why?.md")))

        w.saveManifest(MANIFEST, { branch = "draft" })
        assert.are.equal("source", select(2, w.delete("Plan.md")))

        assert.are.equal("text", w.files[ROOT .. "/Why?.md"])
        assert.are.equal("v1", w.files[ROOT .. "/Plan.md"])
        assert.are.same({}, w.forgotten)
        assert.are.same({}, w.changes())
    end)

    it("keeps the marks when the file cannot be removed", function()
        local change = { kind = "edited", commit = "c1" }
        local w = newWorld({ ["Plan.md"] = "v1" }, { changes = { ["Plan.md"] = change } })
        w.failure = "Read-only file system"

        local deleted, reason, detail = w.delete("Plan.md")

        assert.is_nil(deleted)
        assert.are.equal("file", reason)
        assert.are.equal("Read-only file system", detail)
        assert.are.same({ ["Plan.md"] = change }, w.changes())
    end)
end)

describe("unsent changes", function()
    it("lists by path what differs from the synchronized notes", function()
        local w = newWorld({ ["Work/Plan.md"] = "v1", ["Gone.md"] = "v1", ["Back.md"] = "v1" }, {
            changes = {
                ["Work/Plan.md"] = { kind = "edited", commit = "c1" },
                ["New.md"] = { kind = "edited", commit = "c1" },
                ["Gone.md"] = { kind = "deleted", commit = "c1" },
                ["Back.md"] = { kind = "restore", commit = "c1" },
            },
        })
        w.files[ROOT .. "/Work/Plan.md"] = "v2"
        w.files[ROOT .. "/New.md"] = "text"
        w.files[ROOT .. "/Gone.md"] = nil

        assert.are.same({
            { path = "Back.md", state = "restore" },
            { path = "Gone.md", state = "deleted" },
            { path = "New.md", state = "new" },
            { path = "Work/Plan.md", state = "edited" },
        }, w.notes:unsent("work"))
    end)

    it("takes the marks back from notes that have nothing to send", function()
        local kept = { kind = "edited", commit = "c1" }
        local w = newWorld({ ["Same.md"] = "v1", ["Lost.md"] = "v1", ["Empty.md"] = "v1", ["Here.md"] = "v1" }, {
            changes = {
                ["Same.md"] = { kind = "edited", commit = "c1" },
                ["Lost.md"] = { kind = "edited", commit = "c1" },
                ["Empty.md"] = { kind = "edited", commit = "c1" },
                ["Here.md"] = { kind = "deleted", commit = "c1" },
                ["New.md"] = kept,
            },
        })
        w.files[ROOT .. "/Lost.md"] = nil
        w.files[ROOT .. "/Empty.md"] = ""
        w.files[ROOT .. "/New.md"] = "text"

        assert.are.same({ { path = "New.md", state = "new" } }, w.notes:unsent("work"))
        assert.are.same({ ["New.md"] = kept }, w.changes())
    end)

    it("keeps a note with the text of the base when another text may have reached GitHub", function()
        local change = { kind = "edited", commit = "c1", sent = "s1" }
        local w = newWorld({ ["Plan.md"] = "v1" }, { changes = { ["Plan.md"] = change } })

        assert.are.same({ { path = "Plan.md", state = "edited" } }, w.notes:unsent("work"))
        assert.are.same({ ["Plan.md"] = change }, w.changes())
    end)

    it("lists the changes when the list of synchronized files is lost", function()
        local w = newWorld({ ["Plan.md"] = "v1" }, {
            changes = {
                ["Plan.md"] = { kind = "edited", commit = "c1" },
                ["Gone.md"] = { kind = "deleted", commit = "c1" },
            },
        })
        w.files[MANIFEST] = nil

        assert.are.same({
            { path = "Gone.md", state = "deleted" },
            { path = "Plan.md", state = "new" },
        }, w.notes:unsent("work"))
    end)

    it("lists every mark and keeps it while the notes folder is out of reach", function()
        local changes = {
            ["Plan.md"] = { kind = "edited", commit = "c1" },
            ["New.md"] = { kind = "edited", commit = "c1" },
            ["Gone.md"] = { kind = "deleted", commit = "c1" },
            ["Back.md"] = { kind = "restore", commit = "c1" },
        }
        local w = newWorld({ ["Plan.md"] = "v1" }, { changes = changes })
        w.files[ROOT .. "/Plan.md"] = nil
        w.notes.fs.realpath = function(path)
            return path ~= ROOT and path or nil
        end

        assert.are.same({
            { path = "Back.md", state = "restore" },
            { path = "Gone.md", state = "deleted" },
            { path = "New.md", state = "new" },
            { path = "Plan.md", state = "edited" },
        }, w.notes:unsent("work"))
        assert.are.same(changes, w.changes())
    end)

    it("is an empty list for a repository without changes", function()
        local w = newWorld({ ["Plan.md"] = "v1" })

        assert.are.same({}, w.notes:unsent("work"))
        assert.are.equal(0, w.flushed)
    end)
end)

describe("cancelling a change", function()
    it("leaves the note to the version of GitHub and keeps its file until the synchronization", function()
        local w = newWorld({ ["Plan.md"] = "v1", ["Gone.md"] = "v1" }, {
            changes = {
                ["Plan.md"] = { kind = "edited", commit = "c1", sent = "s1" },
                ["Gone.md"] = { kind = "deleted", commit = "c1" },
            },
        })
        w.files[ROOT .. "/Plan.md"] = "v2"
        w.files[ROOT .. "/Gone.md"] = nil

        w.notes:cancel("work", "Plan.md")
        w.notes:cancel("work", "Gone.md")

        assert.are.equal("v2", w.files[ROOT .. "/Plan.md"])
        assert.are.same({
            ["Plan.md"] = { kind = "restore", commit = "c1", sent = "s1" },
            ["Gone.md"] = { kind = "restore", commit = "c1" },
        }, w.changes())
    end)
end)
