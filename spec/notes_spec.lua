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
    local w = { files = {}, flushed = 0, onDisk = {}, forgotten = {}, moved = {} }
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
        makePath = function()
            return true
        end,
        rename = function(from, to)
            w.marked = w.marked or w.copy(w.changes())
            if w.crash then
                error("crash", 0)
            end
            local ok = not w.failure and w.files[from] ~= nil
            if ok and from ~= to then
                w.files[to], w.files[from] = w.files[from], nil
            end
            return ok or nil, w.failure
        end,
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

    function w.copy(marks)
        local result = {}
        for path, mark in pairs(marks) do
            result[path] = mark
        end
        return result
    end

    function w.rename(relative, name)
        return w.notes:rename({ file = ROOT .. "/" .. relative, relative = relative, folder = "work" }, name)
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
            moved = function(from, to)
                table.insert(w.moved, { from, to })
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

    it("refuses the signs that break links", function()
        for _, name in ipairs({ "C# notes", "Up^", "List [draft]", "a]b" }) do
            local w = newWorld({ ["Plan.md"] = "v1" })

            assert.are.same({ nil, "symbols" }, { w.create("", name) }, name)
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

describe("renaming a note", function()
    it("marks the new name with the old one before the file is renamed, in one write", function()
        local w = newWorld({ ["Work/Plan.md"] = "v1" })
        w.files["/cache/work/Work/Plan.md"] = "copy"

        local file, reason = w.rename("Work/Plan.md", "Next.md")

        assert.is_nil(reason)
        assert.are.equal(ROOT .. "/Work/Next.md", file)
        assert.are.equal("v1", w.files[file])
        assert.is_nil(w.files[ROOT .. "/Work/Plan.md"])
        local marks = { ["Work/Next.md"] = { kind = "edited", commit = "c1", from = "Work/Plan.md" } }
        assert.are.same(marks, w.changes())
        assert.are.same(marks, w.marked)
        assert.are.equal(1, w.flushed)
        assert.are.same({ { ROOT .. "/Work/Plan.md", ROOT .. "/Work/Next.md" } }, w.moved)
        assert.is_nil(w.files["/cache/work/Work/Plan.md"])
    end)

    it("takes a name written without the extension and keeps the extension as it was", function()
        local w = newWorld({ ["Plan.md"] = "v1", ["README.MD"] = "v1" })

        assert.are.equal(ROOT .. "/Next.md", w.rename("Plan.md", "Next"))
        assert.are.equal(ROOT .. "/Intro.MD", w.rename("README.MD", "Intro.md"))
        assert.are.equal(ROOT .. "/Draft.txt.md", w.rename("Next.md", "Draft.txt"))
    end)

    it("does nothing when the name is the same", function()
        local w = newWorld({ ["Plan.md"] = "v1", ["README.MD"] = "v1", ["C# notes.md"] = "v1" })

        for relative, name in pairs({
            ["Plan.md"] = "Plan",
            ["README.MD"] = "README.md",
            ["C# notes.md"] = "C# notes.md",
        }) do
            assert.are.same({ nil, "same" }, { w.rename(relative, name) }, name)
        end
        assert.are.same({}, w.changes())
        assert.are.equal(0, w.flushed)
        assert.is_nil(w.marked)
    end)

    it("leaves a file the plugin does not know to KOReader", function()
        local w = newWorld({ ["Plan.md"] = "v1" })
        w.files[ROOT .. "/Own.md"] = "own"
        w.files[ROOT .. "/Draw.excalidraw.md"] = "drawing"

        assert.are.same({ nil, "unknown" }, { w.rename("Own.md", "Next") })
        assert.are.same({ nil, "unknown" }, { w.rename("Draw.excalidraw.md", "Next") })
        w.saveManifest(MANIFEST, { branch = "draft" })
        assert.are.same({ nil, "unknown" }, { w.rename("Plan.md", "Next") })
        assert.are.same({}, w.changes())
        assert.is_nil(w.marked)
    end)

    it("refuses a name the synchronization would skip, another folder and the signs that break links", function()
        local w = newWorld({ ["Plan.md"] = "v1" })

        for _, name in ipairs({ "", ".md", ".hidden", "Why?", "Draw.excalidraw", "a/b", "../b", ("a"):rep(253) }) do
            assert.are.same({ nil, "name" }, { w.rename("Plan.md", name) }, name)
        end
        for _, name in ipairs({ "C# notes", "Up^", "List [draft]", "a]b" }) do
            assert.are.same({ nil, "symbols" }, { w.rename("Plan.md", name) }, name)
        end
        assert.are.same({}, w.changes())
        assert.are.equal("v1", w.files[ROOT .. "/Plan.md"])
    end)

    it("tells why a name would be refused without renaming anything", function()
        local w = newWorld({ ["Plan.md"] = "v1", ["Other.md"] = "v1" })
        local note = { file = ROOT .. "/Plan.md", relative = "Plan.md", folder = "work" }

        assert.is_nil(w.notes:refusal(note, "Next"))
        assert.are.equal("same", w.notes:refusal(note, "Plan.md"))
        assert.are.equal("taken", w.notes:refusal(note, "other"))
        assert.are.equal("symbols", w.notes:refusal(note, "C#"))
        assert.are.equal("name", w.notes:refusal(note, "a/b"))
        assert.are.equal(
            "unknown",
            w.notes:refusal({ file = ROOT .. "/Own.md", relative = "Own.md", folder = "work" }, "B")
        )
        assert.are.same({}, w.changes())
        assert.is_nil(w.marked)
        assert.are.equal(0, w.flushed)
    end)

    it("edits and deletes a note whose name has such a sign", function()
        local w = newWorld({ ["C# notes.md"] = "v1", ["List [draft].md"] = "v1" })

        assert.is_truthy(w.edit("C# notes.md"))
        assert.is_true(w.delete("List [draft].md"))
        assert.are.equal("deleted", w.changes()["List [draft].md"].kind)
    end)

    it("gives a note that has such a sign a name without it", function()
        local w = newWorld({ ["C# notes.md"] = "v1" })

        assert.are.equal(ROOT .. "/C sharp.md", w.rename("C# notes.md", "C sharp"))
        assert.are.same({ ["C sharp.md"] = { kind = "edited", commit = "c1", from = "C# notes.md" } }, w.changes())
    end)

    it("refuses a name taken on the reader, on GitHub or by a change not sent yet, in any letter case", function()
        local w = newWorld({ ["Plan.md"] = "v1", ["Other.md"] = "v1", ["Lost.md"] = "v1", ["Gone.md"] = "v1" }, {
            changes = {
                ["New.md"] = { kind = "edited", commit = "c1" },
                ["Gone.md"] = { kind = "deleted", commit = "c1" },
                ["Moved.md"] = { kind = "edited", commit = "c1", from = "Old.md" },
            },
        })
        w.files[ROOT .. "/Lost.md"] = nil
        w.files[ROOT .. "/Gone.md"] = nil
        w.files[ROOT .. "/Own.md"] = "own"

        for _, name in ipairs({ "other", "lost", "own", "new", "gone", "moved", "old" }) do
            assert.are.same({ nil, "taken" }, { w.rename("Plan.md", name) }, name)
        end
        assert.are.equal("v1", w.files[ROOT .. "/Other.md"])
        assert.are.equal("own", w.files[ROOT .. "/Own.md"])
        assert.is_nil(w.changes()["Plan.md"])
    end)

    it("changes only the letter case through a name in between", function()
        local w = newWorld({ ["plan.md"] = "v1" })

        assert.are.equal(ROOT .. "/Plan.md", w.rename("plan.md", "Plan"))

        assert.are.equal("v1", w.files[ROOT .. "/Plan.md"])
        assert.are.same({
            { ROOT .. "/plan.md", ROOT .. "/.gitnotes-rename.md" },
            { ROOT .. "/.gitnotes-rename.md", ROOT .. "/Plan.md" },
        }, w.moved)
        assert.are.same({ ["Plan.md"] = { kind = "edited", commit = "c1", from = "plan.md" } }, w.changes())
    end)

    it("does not change the letter case over another file that has the name", function()
        local w = newWorld({ ["plan.md"] = "v1" })
        w.files[ROOT .. "/Plan.md"] = "own"

        assert.are.same({ nil, "taken" }, { w.rename("plan.md", "Plan") })
        assert.are.equal("own", w.files[ROOT .. "/Plan.md"])
        assert.are.equal("v1", w.files[ROOT .. "/plan.md"])
    end)

    it("marks the note by its name in the repository and keeps the folder as the reader spells it", function()
        local w = newWorld({ ["Work/Plan.md"] = "v1" })
        w.files[ROOT .. "/Work/Plan.md"] = nil
        w.files[ROOT .. "/work/plan.md"] = "v1"

        assert.are.equal(ROOT .. "/work/Next.md", w.rename("work/plan.md", "Next"))
        assert.are.same({ ["Work/Next.md"] = { kind = "edited", commit = "c1", from = "Work/Plan.md" } }, w.changes())
    end)

    it("leaves everything as it was when the file cannot be renamed", function()
        local edited = { kind = "edited", commit = "c0", sent = "s1" }
        local w = newWorld({ ["Plan.md"] = "v1" }, { changes = { ["Plan.md"] = edited } })
        w.failure = "Read-only file system"

        assert.are.same({ nil, "file" }, { w.rename("Plan.md", "Next") })

        assert.are.same({ ["Plan.md"] = edited }, w.changes())
        assert.are.equal("v1", w.files[ROOT .. "/Plan.md"])
        assert.are.same({}, w.moved)
    end)

    it("carries an unsent change over to the new name", function()
        local w = newWorld({ ["Plan.md"] = "v1" }, {
            commit = "c2",
            changes = { ["Plan.md"] = { kind = "edited", commit = "c1", sent = "s1", seen = "s2" } },
        })
        w.files[ROOT .. "/Plan.md"] = "v2"

        w.rename("Plan.md", "Next")

        assert.are.same({
            ["Next.md"] = { kind = "edited", commit = "c1", sent = "s1", seen = "s2", from = "Plan.md" },
        }, w.changes())
    end)

    it("keeps a cancelled edit cancelled under the new name", function()
        local w = newWorld({ ["Plan.md"] = "v1" }, { changes = { ["Plan.md"] = { kind = "restore", commit = "c1" } } })
        w.files[ROOT .. "/Plan.md"] = "v2"

        w.rename("Plan.md", "Next")

        assert.are.same({ ["Next.md"] = { kind = "restore", commit = "c1", from = "Plan.md" } }, w.changes())
    end)

    it("only moves the mark of a note GitHub never had and remembers one that may have reached it", function()
        local fresh = { kind = "edited", commit = "c1" }
        local w = newWorld({ ["Plan.md"] = "v1" }, {
            changes = { ["New.md"] = fresh, ["Sent.md"] = { kind = "edited", commit = "c1", sent = "s1" } },
        })
        w.files[ROOT .. "/New.md"] = "text"
        w.files[ROOT .. "/Sent.md"] = "text"

        w.rename("New.md", "Idea")
        w.rename("Sent.md", "Draft")

        assert.are.same({
            ["Idea.md"] = fresh,
            ["Draft.md"] = { kind = "edited", commit = "c1", sent = "s1", from = "Sent.md" },
        }, w.changes())
    end)

    it("remembers the first name through several new ones", function()
        local w = newWorld({ ["A.md"] = "v1" })

        w.rename("A.md", "B")
        assert.are.equal(ROOT .. "/C.md", w.rename("B.md", "C"))

        assert.are.same({ ["C.md"] = { kind = "edited", commit = "c1", from = "A.md" } }, w.changes())
    end)

    it("forgets the change when the note gets its first name back", function()
        local plain = newWorld({ ["A.md"] = "v1" })
        plain.rename("A.md", "B")
        assert.are.equal(ROOT .. "/A.md", plain.rename("B.md", "A"))
        assert.are.same({}, plain.changes())

        local edited = newWorld({ ["A.md"] = "v1" })
        edited.rename("A.md", "B")
        edited.files[ROOT .. "/B.md"] = "v2"
        edited.rename("B.md", "A")
        assert.are.same({ ["A.md"] = { kind = "edited", commit = "c1" } }, edited.changes())

        local sent = { kind = "edited", commit = "c1", sent = "s1" }
        local lost = newWorld({ ["A.md"] = "v1" }, { changes = { ["A.md"] = sent } })
        lost.rename("A.md", "B")
        lost.rename("B.md", "A")
        assert.are.same({ ["A.md"] = sent }, lost.changes())
    end)
end)

describe("a renamed note", function()
    local function renamed(text)
        local w = newWorld({ ["A.md"] = "v1", ["Other.md"] = "v1" })
        w.rename("A.md", "B")
        w.files[ROOT .. "/B.md"] = text or "v1"
        w.flushed, w.moved, w.marked = 0, {}, nil
        return w
    end

    it("keeps its old name through an edit", function()
        local w = renamed()

        local session = w.edit("B.md")
        w.files[ROOT .. "/B.md"] = "v2"
        assert.are.equal("changed", w.notes:finish(session))

        assert.are.same({ ["B.md"] = { kind = "edited", commit = "c1", from = "A.md" } }, w.changes())
    end)

    it("keeps its mark when the editor leaves it as it was or empty", function()
        local mark = { ["B.md"] = { kind = "edited", commit = "c1", from = "A.md" } }

        local same = renamed()
        assert.are.equal("same", same.notes:finish(same.edit("B.md")))
        assert.are.same(mark, same.changes())

        local empty = renamed()
        local session = empty.edit("B.md")
        empty.files[ROOT .. "/B.md"] = ""
        assert.are.equal("empty", empty.notes:finish(session))
        assert.are.same(mark, empty.changes())
    end)

    it("is deleted on GitHub under the old name", function()
        local w = renamed("v2")

        assert.is_true(w.delete("B.md"))

        assert.are.same({ ["A.md"] = { kind = "deleted", commit = "c1" } }, w.changes())
        assert.are.equal(1, w.flushed)
    end)

    it("is listed once with both names whether or not its text was changed", function()
        for _, text in ipairs({ "v1", "v2", "" }) do
            local w = renamed(text)

            assert.are.same({ { path = "B.md", state = "renamed", from = "A.md" } }, w.notes:unsent("work"), text)
            assert.are.equal("A.md", w.changes()["B.md"].from, text)
            assert.are.equal(0, w.flushed, text)
        end
    end)

    it("is listed while the notes folder is out of reach", function()
        local w = renamed()
        w.notes.fs.realpath = function(path)
            return path ~= ROOT and path or nil
        end
        w.files[ROOT .. "/B.md"] = nil

        assert.are.same({ { path = "B.md", state = "renamed", from = "A.md" } }, w.notes:unsent("work"))
        assert.are.equal("A.md", w.changes()["B.md"].from)
    end)

    it("keeps the change of a note whose file was never renamed", function()
        local edited = { kind = "edited", commit = "c0" }
        local fresh = { kind = "edited", commit = "c1" }
        local w = newWorld(
            { ["A.md"] = "v1", ["Same.md"] = "v1" },
            { changes = { ["A.md"] = edited, ["New.md"] = fresh } }
        )
        w.files[ROOT .. "/A.md"] = "v2"
        w.files[ROOT .. "/New.md"] = "text"
        w.crash = true
        assert.is_false(pcall(w.rename, "A.md", "B"))
        assert.is_false(pcall(w.rename, "Same.md", "Other"))
        assert.is_false(pcall(w.rename, "New.md", "Idea"))

        assert.are.same({
            { path = "A.md", state = "edited" },
            { path = "New.md", state = "new" },
        }, w.notes:unsent("work"))
        assert.are.same({ ["A.md"] = edited, ["New.md"] = fresh }, w.changes())
    end)

    it("keeps its first new name when the file never got the second one", function()
        local w = renamed("v2")
        w.crash = true
        assert.is_false(pcall(w.rename, "B.md", "C"))

        assert.are.same({ { path = "B.md", state = "renamed", from = "A.md" } }, w.notes:unsent("work"))
        assert.are.same({ ["B.md"] = { kind = "edited", commit = "c1", from = "A.md" } }, w.changes())
    end)

    it("leaves the old mark only after the file has its new name", function()
        local w = renamed("v2")

        w.rename("B.md", "C")

        local mark = { kind = "edited", commit = "c1", from = "A.md" }
        assert.are.same({ ["B.md"] = mark, ["C.md"] = mark }, w.marked)
        assert.are.same({ ["C.md"] = mark }, w.changes())
    end)

    it("needs a synchronization to get its old name back when the list of synchronized files is lost", function()
        local w = renamed()
        w.files[MANIFEST] = nil

        assert.are.same({ nil, "source" }, { w.notes:cancel("work", "B.md") })
        assert.are.equal("v1", w.files[ROOT .. "/B.md"])
    end)

    it("keeps its name taken for a new note when its file was deleted past the plugin", function()
        local w = renamed()
        w.files[ROOT .. "/B.md"] = nil

        assert.are.same({ nil, "taken" }, { w.create("", "B") })
        assert.are.same({ ["B.md"] = { kind = "edited", commit = "c1", from = "A.md" } }, w.changes())
    end)

    it("loses its mark when neither of its files is there", function()
        local w = renamed()
        w.files[ROOT .. "/B.md"] = nil

        assert.are.same({}, w.notes:unsent("work"))
        assert.are.same({}, w.changes())
    end)

    it("gets its old name back at once when the change is cancelled", function()
        local w = renamed()
        w.files[ROOT .. "/B.sdr"] = nil

        assert.are.same({ true }, { w.notes:cancel("work", "B.md") })

        assert.are.equal("v1", w.files[ROOT .. "/A.md"])
        assert.is_nil(w.files[ROOT .. "/B.md"])
        assert.are.same({ { ROOT .. "/B.md", ROOT .. "/A.md" } }, w.moved)
        assert.are.same({}, w.changes())
        assert.are.same({}, w.notes:unsent("work"))
    end)

    it("keeps the edit of its text when only the name is cancelled", function()
        local w = renamed("v2")

        w.notes:cancel("work", "B.md")

        assert.are.equal("v2", w.files[ROOT .. "/A.md"])
        assert.are.same({ { path = "A.md", state = "edited" } }, w.notes:unsent("work"))
    end)

    it("gets back even a name with a sign that new names cannot have", function()
        local w = newWorld({ ["C# notes.md"] = "v1" })
        w.rename("C# notes.md", "C sharp")

        assert.are.same({ true }, { w.notes:cancel("work", "C sharp.md") })
        assert.are.equal("v1", w.files[ROOT .. "/C# notes.md"])
    end)

    it("keeps its new name when a file took the old one", function()
        local w = renamed()
        w.files[ROOT .. "/a.md"] = "own"

        assert.are.same({ nil, "taken" }, { w.notes:cancel("work", "B.md") })
        assert.are.equal("own", w.files[ROOT .. "/a.md"])
        assert.are.equal("v1", w.files[ROOT .. "/B.md"])
    end)

    it("keeps its new name when the old one cannot be given back", function()
        local w = renamed()
        w.failure = "Read-only file system"

        assert.are.same({ nil, "file" }, { w.notes:cancel("work", "B.md") })
        assert.are.equal("A.md", w.changes()["B.md"].from)
    end)
end)
