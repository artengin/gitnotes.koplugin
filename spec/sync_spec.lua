local Changes = require("gitnotes/changes")
local Manifest = require("gitnotes/manifest")
local Sync = require("gitnotes/sync")

local NOTES = "/notes"
local CACHE = "/data/cache/gitnotes"
local MANIFEST = "/data/settings/gitnotes.manifest"
local JOURNAL = MANIFEST .. ".new"
local LFS_POINTER = "version https://git-lfs.github.com/spec/v1\noid sha256:4d7a\nsize 12345\n"
local ARCHIVE = NOTES .. "/.gitnotes-archive.tmp"
local TOP = "artengin-notes-0123abc/"

local function hash(text)
    local parts = {}
    for seed = 1, 5 do
        local value = seed * 7919
        for index = 1, #text do
            value = (value * 33 + text:byte(index)) % 4294967296
        end
        parts[seed] = string.format("%08x", value)
    end
    return table.concat(parts)
end

local function gitSha(content)
    return hash("blob " .. #content .. "\0" .. content)
end

local function parent(path)
    local result = path:match("^(.*)/[^/]*$")
    if result == "" then
        result = "/"
    end
    return result
end

local function sidecar(path)
    return (path:gsub("%.[^./]*$", "")) .. ".sdr"
end

local COMMIT = "0123456789abcdef0123456789abcdef01234567"

local function many(w, count, folder)
    local entries = {}
    for index = 1, count do
        table.insert(entries, w.entry(string.format("%sN%02d.md", folder or "", index), "note " .. index))
    end
    w.tree(entries)
    return entries
end

local function clockOf(times)
    local calls = 0
    return function()
        calls = calls + 1
        return times[calls]
    end
end

local function lines(text)
    local result = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
        table.insert(result, line)
    end
    return result
end

local function mergedText(base, mine, theirs)
    local old, ours, others = lines(base), lines(mine), lines(theirs)
    local result, possible = {}, #old == #ours and #old == #others
    for index, line in ipairs(old) do
        local other = others[index]
        possible = possible and (ours[index] == line or other == line or ours[index] == other)
        result[index] = ours[index] == line and other or ours[index]
    end
    return possible and table.concat(result, "\n") or nil
end

local function newWorld(setup)
    local w = {
        files = {},
        dirs = { ["/"] = true },
        aliases = {},
        events = {},
        opened = {},
        unflushed = {},
        stale = {},
        named = {},
        twins = {},
        shared = {},
        progress = {},
        megabytes = {},
        confirms = {},
        renames = {},
        changes = {},
        sending = {},
        questions = {},
        offered = {},
        answers = {},
        caseless = setup and setup.caseless,
        steps = 0,
        seconds = 0,
        online = true,
        accept = true,
        token = nil,
        reason = "missing",
    }

    local function key(path)
        local normal, count = path, 1
        while count > 0 do
            normal, count = normal:gsub("/[^/]+/%.%./", "/", 1)
        end
        return w.caseless and normal:lower() or normal
    end

    local function stored(map, path)
        local found
        for name in pairs(map) do
            if key(name) == key(path) then
                found = name
            end
        end
        return found
    end

    local function isDir(path)
        return stored(w.dirs, path) ~= nil
    end

    local function step(event)
        w.steps = w.steps + 1
        if w.steps == w.crashAt or (w.crashOn and event:match(w.crashOn)) then
            error("crash before " .. event, 0)
        end
        table.insert(w.events, event)
    end

    local function hasChildren(path)
        local found = false
        for _, map in ipairs({ w.files, w.dirs }) do
            for name in pairs(map) do
                found = found or (name ~= "/" and key(parent(name)) == key(path))
            end
        end
        return found
    end

    function w.mkdirs(path)
        if path ~= "/" and not isDir(path) then
            w.mkdirs(parent(path))
            w.dirs[path] = true
        end
    end

    function w.put(path, content)
        w.mkdirs(parent(path))
        w.files[stored(w.files, path) or path] = content
    end

    function w.drop(path)
        local name = stored(w.files, path)
        if name then
            w.files[name] = nil
        end
        return name ~= nil
    end

    function w.read(path)
        local name = stored(w.files, path)
        return name and w.files[name]
    end

    local function written(path, content)
        local ok, err = isDir(parent(path)), "No such file or directory"
        if ok then
            w.files[stored(w.files, path) or path] = content
            err = nil
        end
        return ok or nil, err
    end

    w.fs = {
        realpath = function(path)
            local result = w.aliases[path]
            if not result and (isDir(path) or stored(w.files, path)) then
                result = path
            end
            return result
        end,
        mode = function(path)
            local result
            if stored(w.files, path) then
                result = "file"
            elseif isDir(path) then
                result = "directory"
            end
            return result
        end,
        dir = function(path)
            local names = { ".", ".." }
            for _, map in ipairs({ w.files, w.dirs }) do
                for name in pairs(map) do
                    if name ~= "/" and key(parent(name)) == key(path) then
                        table.insert(names, name:match("[^/]*$"))
                    end
                end
            end
            table.sort(names)
            local index = 0
            return function()
                index = index + 1
                return names[index]
            end
        end,
        open = function(path, mode)
            assert(mode == "rb", mode)
            local content = w.read(path)
            local handle, err
            if content then
                table.insert(w.opened, path)
                local at = 1
                handle = {
                    read = function(_, size)
                        local chunk
                        if at <= #content then
                            chunk = content:sub(at, at + size - 1)
                            at = at + size
                        end
                        return chunk
                    end,
                    close = function()
                        return true
                    end,
                }
            else
                err = path .. ": No such file or directory"
            end
            return handle, err
        end,
        readFile = function(path)
            local content = w.read(path)
            if content then
                table.insert(w.opened, path)
            end
            return content
        end,
        size = function(path)
            local content = w.read(path)
            return content and #content
        end,
        makePath = function(path)
            step("makePath " .. path)
            local ok, err = true, nil
            local at = path
            while at ~= "/" do
                if stored(w.files, at) then
                    ok, err = nil, "File exists"
                end
                at = parent(at)
            end
            if ok then
                w.mkdirs(path)
            end
            return ok, err
        end,
        rename = function(from, to)
            step("rename " .. from .. " " .. to)
            local source, target = stored(w.files, from), stored(w.files, to)
            local ok, err = source ~= nil and isDir(parent(to)), "No such file or directory"
            if ok and source ~= target then
                local content = w.files[source]
                w.files[source] = nil
                if target then
                    w.files[target] = nil
                end
                w.files[to] = content
                w.unflushed[from], w.unflushed[to] = nil, w.unflushed[from]
                w.stale[to], w.named[to], w.twins[from] = w.stale[to] or target or nil, nil, to
            end
            if ok then
                err = nil
            end
            return ok or nil, err
        end,
        remove = function(path)
            step("remove " .. path)
            local ok = w.drop(path)
            w.stale[path] = ok or nil
            if w.shared[path] then
                w.put(w.shared[path], "text of another file")
            end
            return ok or nil, (not ok) and "No such file or directory" or nil
        end,
        rmdir = function(path)
            step("rmdir " .. path)
            local name = stored(w.dirs, path)
            local ok = name ~= nil and not hasChildren(path)
            if ok then
                w.dirs[name] = nil
            end
            return ok or nil, (not ok) and "Directory not empty" or nil
        end,
        flush = function(path)
            step("flush " .. path)
            w.unflushed[path], w.stale[path], w.named[path] = nil, nil, true
            return true
        end,
        flushDisk = function()
            step("flush disk")
            w.unflushed, w.stale, w.named, w.twins = {}, {}, {}, {}
        end,
        writeFile = function(path, content)
            written(path, "")
            step("write " .. path)
            return written(path, content)
        end,
    }

    w.metadata = {
        deleted = function(path)
            step("meta deleted " .. path)
            w.drop(sidecar(path))
        end,
        moved = function(from, to)
            step("meta moved " .. from .. " " .. to)
            local content = w.read(sidecar(from))
            if content then
                written(sidecar(to), content)
                w.drop(sidecar(from))
            end
        end,
    }

    function w.losePower()
        for path in pairs(w.unflushed) do
            if w.read(path) then
                w.put(path, "")
            end
        end
    end

    function w.loseFolders()
        for from, to in pairs(w.twins) do
            if w.read(to) then
                w.put(from, w.read(to))
            end
            if w.named[to] then
                w.shared[from] = to
            else
                w.drop(to)
            end
        end
        for path in pairs(w.stale) do
            w.put(path, "text of another file")
        end
        w.stale, w.named, w.twins = {}, {}, {}
    end

    w.sha1 = function()
        local parts = {}
        local function append(part)
            local value = append
            if part then
                table.insert(parts, part)
            else
                value = hash(table.concat(parts))
            end
            return value
        end
        return append
    end

    function w.refuse(name, err, refused)
        local original = w.fs[name]
        w.fs[name] = function(from, to)
            local ok, message = nil, err
            if not refused(from, to) then
                ok, message = original(from, to)
            elseif name == "writeFile" then
                w.put(from, "")
            end
            return ok, message
        end
    end

    w.github = { blobs = {}, contents = {}, errors = {}, calls = {} }
    w.raws = {}
    function w.github.tree(_, repository, branch, token)
        table.insert(w.github.calls, { "tree", repository, branch, token })
        return w.github.result, w.github.err
    end
    function w.github.blob(_, repository, sha, token, path)
        table.insert(w.github.calls, { "blob", repository, sha, token, path })
        step("blob " .. sha .. " " .. path)
        local err = w.github.errors[sha]
        written(path, err and "error body" or w.github.blobs[sha])
        w.unflushed[path] = true
        return (not err) or nil, err
    end

    function w.github.raw(_, repository, commit, path, temporary)
        table.insert(w.github.calls, { "raw", repository, commit, path, temporary })
        step("raw " .. path)
        local answer = w.raws[path] or w.raws.any or {}
        written(temporary, answer.content or w.github.contents[path])
        w.unflushed[temporary] = true
        return (not answer.err) or nil, answer.err
    end

    function w.github.archive(_, repository, branch, token, path, received)
        table.insert(w.github.calls, { "archive", repository, branch, token, path })
        step("archive " .. path)
        local err = w.github.archiveError
        written(path, "archive")
        for _, count in ipairs(w.github.archiveBytes or {}) do
            received(count)
        end
        return (not err) or nil, err
    end

    local function sent(path, sha, content)
        local entries, current = {}, nil
        for _, item in ipairs(w.github.result.entries) do
            if item.path == path then
                current = item.sha
            else
                table.insert(entries, item)
            end
        end
        local err = w.github.refusals[path]
        if not err and current ~= sha then
            err = { kind = "refused", detail = path .. " does not match" }
        end
        local answer
        if not err then
            if content then
                table.insert(entries, w.entry(path, content))
            end
            w.pushed = w.pushed + 1
            w.tree(entries)
            w.github.result.commit = hash("commit " .. w.pushed)
            answer = { commit = w.github.result.commit }
        end
        if answer and w.lostAnswer then
            answer, err = nil, { kind = "timeout" }
        end
        return answer, err
    end

    w.pushed = 0
    w.github.refusals = {}
    function w.github.put(_, repository, branch, path, text, sha, token)
        table.insert(w.github.calls, { "put", repository, branch, path, text, sha or "new", token })
        step("put " .. path)
        return sent(path, sha, text)
    end

    function w.github.delete(_, repository, branch, path, sha, token)
        table.insert(w.github.calls, { "delete", repository, branch, path, sha, token })
        step("delete " .. path)
        return sent(path, sha)
    end

    function w.github.move(_, repository, branch, tip, from, to, note, token)
        table.insert(w.github.calls, { "move", repository, branch, tip, from, to, note, token })
        step("move " .. from .. " " .. to)
        local entries, current, taken = {}, nil, false
        for _, item in ipairs(w.github.result.entries) do
            if item.path == from then
                current = item
            else
                table.insert(entries, item)
                taken = taken or item.path == to
            end
        end
        local err = w.github.refusals[to]
        if not err and (tip ~= w.github.result.commit or not current or current.sha ~= note.sha or taken) then
            err = { kind = "refused", detail = "Update is not a fast forward" }
        end
        local answer
        if not err then
            local moved = w.entry(to, note.text or w.github.blobs[current.sha])
            moved.mode = note.mode
            table.insert(entries, moved)
            w.pushed = w.pushed + 1
            w.tree(entries)
            w.github.result.commit = hash("commit " .. w.pushed)
            answer = { commit = w.github.result.commit }
        end
        if answer and w.lostAnswer then
            answer, err = nil, { kind = "timeout" }
        end
        return answer, err
    end

    w.history = {}
    function w.github.merge(_, repository, branch, path, note, token)
        table.insert(w.github.calls, { "merge", repository, branch, path, note, token })
        step("merge " .. path)
        local current
        for _, item in ipairs(w.github.result.entries) do
            current = item.path == path and item.sha or current
        end
        local text
        if (w.history[note.commit] or {})[path] == note.base then
            text = mergedText(w.github.blobs[note.base], note.text, w.github.blobs[current])
        end
        local err = w.github.mergeError or not text and { kind = "conflict" } or nil
        local answer
        if not err then
            answer, err = sent(path, current, text)
        end
        return answer, err
    end

    w.closed = 0
    function w.unpacker()
        local reader = { at = 0 }
        function reader.open(_, path)
            return w.read(path) ~= nil and not w.openError
        end
        function reader.next()
            reader.at = reader.at + 1
            local item = w.archive[reader.at]
            return item and { path = item.path, mode = item.mode or "file" }
        end
        function reader.extractToPath(_, name, dest)
            step("extract " .. name .. " " .. dest)
            local item = w.archive[reader.at]
            assert(item and item.path == name, name)
            local ok = not item.broken and written(dest, item.content)
            w.unflushed[dest] = true
            return ok or false
        end
        function reader.close()
            w.closed = w.closed + 1
        end
        return reader
    end

    function w.entry(path, content, size)
        local sha = gitSha(content)
        w.github.blobs[sha] = content
        w.github.contents[path] = content
        return { path = path, type = "blob", mode = "100644", sha = sha, size = size or #content }
    end

    function w.tree(entries)
        w.github.result, w.github.err = { entries = entries, truncated = false }, nil
        w.archive =
            { { path = "pax_global_header", content = "52 comment=0123abc\n" }, { path = TOP, mode = "directory" } }
        for _, entry in ipairs(entries) do
            table.insert(w.archive, { path = TOP .. entry.path, content = w.github.blobs[entry.sha] })
        end
    end

    function w.manifest()
        return Manifest.parse(w.read(MANIFEST))
    end

    function w.saveManifest(files, extra)
        local manifest = { repo = "artengin/notes", branch = "main", notes = NOTES, files = files, lfs = {} }
        for name, value in pairs(extra or {}) do
            manifest[name] = value
        end
        w.put(MANIFEST, Manifest.serialize(manifest))
    end

    function w.options(overrides)
        local options = {
            fs = w.fs,
            sha1 = w.sha1,
            lower = string.lower,
            clock = function()
                w.seconds = w.seconds + 1
                return w.seconds
            end,
            github = w.github,
            unpacker = w.unpacker,
            downloading = function(megabytes)
                table.insert(w.megabytes, megabytes)
            end,
            metadata = w.metadata,
            progress = function(n, m)
                table.insert(w.progress, { n, m })
                return w.cancelAt ~= n
            end,
            confirm = function(old, new)
                table.insert(w.confirms, { old, new })
                return w.accept
            end,
            online = function()
                return w.online
            end,
            token = function()
                return w.token, w.reason
            end,
            renamed = function(name)
                table.insert(w.renames, name)
                step("renamed " .. name)
                return not w.renameRefused
            end,
            changes = function()
                return w.changes
            end,
            mark = function(path, change)
                step("mark " .. path .. " " .. (change and change.kind or "none"))
                w.changes[path] = change
            end,
            synchronized = function(commit)
                step("synchronized " .. commit)
                w.commit = commit
            end,
            sending = function(n, m)
                table.insert(w.sending, { n, m })
                return w.cancelSendingAt ~= n
            end,
            choose = function(path, sendable)
                table.insert(w.questions, path)
                table.insert(w.offered, sendable)
                step("choose " .. path)
                return w.answers[path]
            end,
            today = function()
                return "2026-12-22"
            end,
            repository = "artengin/notes",
            branch = "main",
            notesDir = NOTES,
            dataDir = "/data",
            cacheDir = CACHE,
            manifestPath = MANIFEST,
        }
        for name, value in pairs(overrides or {}) do
            options[name] = value
        end
        return options
    end

    function w.sync(overrides)
        return Sync.new(w.options(overrides)):run()
    end

    w.mkdirs("/data/settings")
    return w
end

local function summary(fields)
    local result = { downloaded = 0, moved = 0, deleted = 0, skipped = {}, modified = {}, failed = {}, undeleted = {} }
    for name, value in pairs(fields or {}) do
        result[name] = value
    end
    return result
end

local function indexOf(list, value)
    local found
    for index, item in ipairs(list) do
        if item == value and not found then
            found = index
        end
    end
    return found
end

local function assertOrder(events, ...)
    local previous = 0
    for _, event in ipairs({ ... }) do
        local index = indexOf(events, event)
        assert.is_truthy(index, event .. " not in\n" .. table.concat(events, "\n"))
        assert.is_true(index > previous, event .. " out of order in\n" .. table.concat(events, "\n"))
        previous = index
    end
end

local function snapshot(w)
    local copy = {}
    for name, content in pairs(w.files) do
        copy[name] = content
    end
    return copy
end

local function breakEverywhere(world, check)
    local k, crashed = 1, true
    while crashed do
        local w = world()
        w.crashAt = k
        crashed = not pcall(w.sync)
        w.crashAt = nil
        check(w, "break at step " .. k, crashed)
        k = k + 1
    end
    return k - 1
end

describe("sync before the network", function()
    it("stops without a repository and touches nothing", function()
        for _, repository in ipairs({ false, "", "artengin" }) do
            local w = newWorld()
            local before = snapshot(w)

            assert.are.same({ stop = { kind = "repository" }, anonymous = true }, w.sync({ repository = repository }))
            assert.are.same({}, w.github.calls)
            assert.are.same({}, w.events)
            assert.are.same(before, snapshot(w))
        end
    end)

    it("stops on a token file that is empty or has characters a token never has", function()
        for _, reason in ipairs({ "empty", "invalid" }) do
            local w = newWorld()
            w.reason = reason

            assert.are.same({ stop = { kind = "token", reason = reason }, anonymous = true }, w.sync())
            assert.are.same({}, w.github.calls)
            assert.are.same({}, w.events)
        end
    end)

    it("stops when the device is offline", function()
        local w = newWorld()
        w.online = false

        assert.are.same({ stop = { kind = "offline" }, anonymous = true }, w.sync())
        assert.are.same({}, w.github.calls)
        assert.are.same({}, w.events)
    end)

    it("asks without a token when there is no token file", function()
        local w = newWorld()
        w.tree({ w.entry("Note.md", "# Note\n") })

        local result = w.sync()

        assert.are.same({ "tree", "artengin/notes", "main" }, w.github.calls[1])
        assert.are.equal("blob", w.github.calls[2][1])
        assert.is_nil(w.github.calls[2][4])
        assert.is_true(result.anonymous)
    end)

    it("hands the token to every request when the file has one", function()
        local w = newWorld()
        w.token, w.reason = "github_pat_TOKEN", nil
        w.tree({ w.entry("Note.md", "# Note\n") })

        local result = w.sync()

        assert.are.equal("github_pat_TOKEN", w.github.calls[1][4])
        assert.are.equal("github_pat_TOKEN", w.github.calls[2][4])
        assert.is_false(result.anonymous)
    end)
end)

describe("sync tree", function()
    it("stops on a GitHub error without touching the disk", function()
        local w = newWorld()
        w.github.err = { kind = "not_found", repository = "artengin/notes", branch = "draft" }

        assert.are.same(
            { stop = { kind = "not_found", repository = "artengin/notes", branch = "draft" }, anonymous = true },
            w.sync()
        )
        assert.are.same({}, w.events)
        assert.is_nil(w.fs.mode(NOTES))
    end)

    it("stops on a truncated tree", function()
        local w = newWorld()
        w.github.result = { entries = { w.entry("Note.md", "x") }, truncated = true }

        assert.are.same({ stop = { kind = "truncated" }, anonymous = true }, w.sync())
        assert.are.same({}, w.events)
    end)

    it("stops when nothing is left after the selection and names what was skipped", function()
        local w = newWorld()
        w.tree({ w.entry("Code.lua", "x"), w.entry(".obsidian/app.json", "{}") })

        assert.are.same({
            stop = { kind = "nothing" },
            anonymous = true,
            skipped = {
                { path = ".obsidian/app.json", reason = "hidden" },
                { path = "Code.lua", reason = "extension" },
            },
        }, w.sync())
        assert.are.same({}, w.events)
    end)

    it("stops on entries the selection cannot read", function()
        local w = newWorld()
        w.tree({ { path = "Note.md", type = "blob", mode = "100644", sha = gitSha("x") } })

        assert.are.same({ stop = { kind = "response" }, anonymous = true }, w.sync())
        assert.are.same({}, w.events)
    end)
end)

describe("sync notes folder", function()
    it("refuses a folder that holds the KOReader data folder, compared by real paths", function()
        local w = newWorld()
        w.mkdirs("/mnt/ext1/applications/koreader")
        w.aliases["."] = "/mnt/ext1/applications/koreader"
        w.tree({ w.entry("Note.md", "x") })

        for _, dir in ipairs({ "/mnt/ext1", "/mnt/ext1/applications/koreader", "/" }) do
            assert.are.same(
                { stop = { kind = "notes", reason = "data", dir = dir }, anonymous = true, skipped = {} },
                w.sync({ notesDir = dir, dataDir = "." })
            )
        end
        for _, call in ipairs(w.github.calls) do
            assert.are.equal("tree", call[1])
        end
        assert.is_nil(w.read(NOTES .. "/Note.md"))
    end)

    it("creates a missing folder before it compares it", function()
        local w = newWorld()
        w.mkdirs("/mnt/ext1/applications/koreader")
        w.tree({ w.entry("Note.md", "x") })

        local result = w.sync({ notesDir = "/mnt/ext1/gitnotes", dataDir = "/mnt/ext1/applications/koreader" })

        assert.are.same({}, result.failed)
        assert.is_nil(result.stop)
        assert.are.equal("x", w.read("/mnt/ext1/gitnotes/Note.md"))
    end)

    it("takes a folder whose name only starts like the data folder", function()
        local w = newWorld()
        w.mkdirs("/mnt/ext1/applications")
        w.tree({ w.entry("Note.md", "x") })

        local result = w.sync({ notesDir = "/mnt/ext1/app", dataDir = "/mnt/ext1/applications" })

        assert.is_nil(result.stop)
    end)

    it("reports a folder it cannot create", function()
        local w = newWorld()
        w.put("/mnt/ext1", "a file")
        w.tree({ w.entry("Note.md", "x") })

        local result = w.sync({ notesDir = "/mnt/ext1/gitnotes" })

        assert.are.same({ kind = "notes", reason = "create", dir = "/mnt/ext1/gitnotes" }, result.stop)
    end)
end)

describe("Sync.notesFolder", function()
    it("gives the real path of a folder outside the data folder", function()
        local w = newWorld()
        w.mkdirs("/storage/notes")
        w.mkdirs("/data")
        w.aliases["/sdcard/notes"] = "/storage/notes"

        assert.are.same({ "/storage/notes" }, { Sync.notesFolder(w.fs, "/sdcard/notes", "/data") })
    end)

    it("refuses the data folder itself and any folder above it", function()
        local w = newWorld()
        w.mkdirs("/mnt/ext1/applications/koreader")
        w.aliases["."] = "/mnt/ext1/applications/koreader"

        assert.are.same(
            { nil, { kind = "notes", reason = "data", dir = "/mnt/ext1/applications/koreader" } },
            { Sync.notesFolder(w.fs, "/mnt/ext1/applications/koreader", ".") }
        )
        assert.are.same(
            { nil, { kind = "notes", reason = "data", dir = "/mnt/ext1" } },
            { Sync.notesFolder(w.fs, "/mnt/ext1", ".") }
        )
    end)
end)

describe("sync downloads", function()
    it("downloads every selected file through a temporary file and lists it in the manifest", function()
        local w = newWorld()
        local note, picture = w.entry("Work/Plan.md", "# Plan\n"), w.entry("img/diagram.png", "PNG")
        w.tree({ note, picture, w.entry("Code.lua", "x") })

        local result = w.sync()

        assert.are.same(
            summary({ downloaded = 2, anonymous = true, skipped = { { path = "Code.lua", reason = "extension" } } }),
            result
        )
        assert.are.equal("# Plan\n", w.read(NOTES .. "/Work/Plan.md"))
        assert.are.equal("PNG", w.read(NOTES .. "/img/diagram.png"))
        local temporary = NOTES .. "/.gitnotes-" .. note.sha .. ".tmp"
        assert.are.same({ "blob", "artengin/notes", note.sha, nil, temporary }, w.github.calls[2])
        assertOrder(
            w.events,
            "blob " .. note.sha .. " " .. temporary,
            "makePath " .. NOTES .. "/Work",
            "flush " .. temporary,
            "rename " .. temporary .. " " .. NOTES .. "/Work/Plan.md"
        )
        assert.are.same({
            repo = "artengin/notes",
            branch = "main",
            notes = NOTES,
            files = { ["Work/Plan.md"] = note.sha, ["img/diagram.png"] = picture.sha },
            lfs = {},
        }, w.manifest())
        assert.are.equal(w.read(MANIFEST), w.read(MANIFEST .. ".bak"))
        assert.is_nil(w.read(temporary))
    end)

    it("downloads nothing on the next run", function()
        local w = newWorld()
        w.tree({ w.entry("Work/Plan.md", "# Plan\n"), w.entry("img/diagram.png", "PNG") })
        w.sync()
        w.github.calls, w.opened = {}, {}

        assert.are.same(summary({ anonymous = true }), w.sync())
        assert.are.same({ { "tree", "artengin/notes", "main" } }, w.github.calls)
        assert.are.same({ MANIFEST }, w.opened)
    end)

    it("writes the manifest only when it changes, after a flush and with a copy first", function()
        local w = newWorld()
        w.tree({ w.entry("Note.md", "x") })

        w.sync()

        local written = indexOf(w.events, "write " .. MANIFEST .. ".bak")
        assert.are.equal("flush disk", w.events[written - 1])
        assert.are.equal("flush disk", w.events[written + 1])
        assert.are.equal("write " .. MANIFEST, w.events[written + 2])
        w.events = {}

        w.sync()

        assert.are.same({ "makePath " .. NOTES }, w.events)
    end)

    it("writes the manifest again before the downloads even when it is the same", function()
        local w = newWorld()
        local note = w.entry("New.md", "new")
        w.put(NOTES .. "/Same.md", "same")
        w.saveManifest({ ["Same.md"] = gitSha("same") })
        w.tree({ w.entry("Same.md", "same"), note })

        w.sync()

        local downloaded = "blob " .. note.sha .. " " .. NOTES .. "/.gitnotes-" .. note.sha .. ".tmp"
        assertOrder(w.events, "write " .. MANIFEST, downloaded)
    end)

    it("leaves the manifest alone when its copy cannot be written", function()
        local w = newWorld()
        w.put(NOTES .. "/Gone.md", "gone")
        w.saveManifest({ ["Gone.md"] = gitSha("gone") })
        w.tree({ w.entry("A.md", "a") })
        w.refuse("writeFile", "No space left on device", function(path)
            return path == MANIFEST .. ".bak"
        end)

        assert.are.same({ kind = "manifest", detail = "No space left on device" }, w.sync().stop)
        assert.are.same({ ["Gone.md"] = gitSha("gone") }, w.manifest().files)
    end)

    it("restores a broken manifest from its copy before anything else", function()
        local w = newWorld()
        w.put(NOTES .. "/Gone.md", "gone")
        w.saveManifest({ ["Gone.md"] = gitSha("gone") })
        local text = w.read(MANIFEST)
        w.put(MANIFEST .. ".bak", text)
        w.put(MANIFEST, "text of another file")
        w.tree({ w.entry("A.md", "a") })
        w.crashOn = "^meta deleted "

        assert.is_false(pcall(w.sync))
        assert.are.equal(text, w.read(MANIFEST))
    end)

    it("stops before any change when a broken manifest cannot be restored", function()
        local w = newWorld()
        w.put(NOTES .. "/Gone.md", "gone")
        w.saveManifest({ ["Gone.md"] = gitSha("gone") })
        local text = w.read(MANIFEST)
        w.put(MANIFEST .. ".bak", text)
        w.put(MANIFEST, "text of another file")
        w.tree({ w.entry("A.md", "a") })
        w.refuse("writeFile", "No space left on device", function(path)
            return path == MANIFEST
        end)

        assert.are.same({ kind = "manifest", detail = "No space left on device" }, w.sync().stop)
        assert.are.equal("gone", w.read(NOTES .. "/Gone.md"))
        assert.are.equal(text, w.read(MANIFEST .. ".bak"))
    end)

    it("stores the repository name without the .git tail", function()
        local w = newWorld()
        w.tree({ w.entry("Note.md", "x") })

        w.sync({ repository = "Artengin/Notes.git" })

        assert.are.equal("Artengin/Notes", w.manifest().repo)
    end)

    it("keeps a local file whose SHA already matches and only lists it", function()
        local w = newWorld()
        local note = w.entry("Note.md", "same")
        w.put(NOTES .. "/Note.md", "same")
        w.tree({ note })

        assert.are.same(summary({ anonymous = true }), w.sync())
        assert.are.same({ "tree", "artengin/notes", "main" }, w.github.calls[1])
        assert.is_nil(w.github.calls[2])
        assert.are.equal(note.sha, w.manifest().files["Note.md"])
    end)

    it("leaves a file changed on the reader alone and keeps its old SHA", function()
        local w = newWorld()
        local old = gitSha("old")
        w.put(NOTES .. "/Note.md", "edited on the reader")
        w.saveManifest({ ["Note.md"] = old })
        w.tree({ w.entry("Note.md", "new") })

        assert.are.same(summary({ anonymous = true, modified = { "Note.md" } }), w.sync())
        assert.are.equal("edited on the reader", w.read(NOTES .. "/Note.md"))
        assert.are.equal(old, w.manifest().files["Note.md"])
        assert.is_nil(w.github.calls[2])
    end)

    it("does not download files that are empty in the repository again", function()
        local w = newWorld()
        local entries = {}
        for index = 1, 20 do
            table.insert(entries, w.entry("N" .. index .. ".md", ""))
        end
        w.tree(entries)
        w.sync()
        w.github.calls = {}

        assert.are.same(summary({ anonymous = true }), w.sync())
        assert.are.equal(1, #w.github.calls)
    end)

    it("downloads again a file of the manifest that became empty", function()
        local w = newWorld()
        w.tree({ w.entry("Note.md", "text"), w.entry("Empty.md", "") })
        w.sync()
        w.put(NOTES .. "/Note.sdr", "bookmarks")
        w.put(NOTES .. "/Note.md", "")

        assert.are.same(summary({ anonymous = true, downloaded = 1 }), w.sync())
        assert.are.equal("text", w.read(NOTES .. "/Note.md"))
        assert.are.equal("bookmarks", w.read(NOTES .. "/Note.sdr"))

        w.put(NOTES .. "/Note.md", "")
        w.tree({ w.entry("Note.md", "new text"), w.entry("Empty.md", "") })

        assert.are.same(summary({ anonymous = true, downloaded = 1 }), w.sync())
        assert.are.equal("new text", w.read(NOTES .. "/Note.md"))
    end)

    it("keeps updated notes at every step but the removal itself", function()
        local checked = 0
        local steps = breakEverywhere(function()
            local w = newWorld()
            w.put(NOTES .. "/Work/A.md", "old A")
            w.put(NOTES .. "/Work/B.md", "old B")
            w.saveManifest({ ["Work/A.md"] = gitSha("old A"), ["Work/B.md"] = gitSha("old B") })
            w.tree({ w.entry("Work/A.md", "new A"), w.entry("Work/B.md", "new B") })
            return w
        end, function(w, at)
            local event = w.events[#w.events] or ""
            w.loseFolders()
            if not event:match("^remove .*/Work/[AB]%.md$") then
                assert.are.same({}, w.sync().modified, at)
                assert.are.equal("new A", w.read(NOTES .. "/Work/A.md"), at)
                assert.are.equal("new B", w.read(NOTES .. "/Work/B.md"), at)
                checked = checked + 1
            end
        end)
        assert.are.equal(steps - 2, checked)
    end)

    it("keeps the manifest when the power goes out after a sync", function()
        local w = newWorld()
        w.tree({ w.entry("A.md", "old A"), w.entry("Edited.md", "old") })
        w.sync()
        w.put(NOTES .. "/Edited.md", "edited on the reader")
        w.tree({ w.entry("A.md", "new A"), w.entry("Edited.md", "new") })
        w.sync()
        w.loseFolders()

        assert.are.same(summary({ anonymous = true, modified = { "Edited.md" } }), w.sync())
        assert.are.equal("edited on the reader", w.read(NOTES .. "/Edited.md"))
    end)

    it("takes an updated note off the disk before the new one comes", function()
        local w = newWorld()
        local full = NOTES .. "/Work/Note.md"
        local note = w.entry("Work/Note.md", "new")
        w.put(full, "old")
        w.saveManifest({ ["Work/Note.md"] = gitSha("old") })
        w.tree({ note })

        w.sync()

        local temporary = NOTES .. "/.gitnotes-" .. note.sha .. ".tmp"
        local removed = indexOf(w.events, "remove " .. full)
        assert.are.equal("flush " .. temporary, w.events[removed - 1])
        assert.are.equal("flush disk", w.events[removed + 1])
        assert.are.equal("rename " .. temporary .. " " .. full, w.events[removed + 2])
    end)

    it("puts a new note in place without a flush of the disk before it", function()
        local w = newWorld()
        local note = w.entry("Work/Note.md", "x")
        w.tree({ note })

        w.sync()

        local temporary = NOTES .. "/.gitnotes-" .. note.sha .. ".tmp"
        local flushed = indexOf(w.events, "flush " .. temporary)
        assert.are.equal("rename " .. temporary .. " " .. NOTES .. "/Work/Note.md", w.events[flushed + 1])
        assert.are.equal("flush disk", w.events[flushed + 2])
        assert.are.equal("write " .. MANIFEST .. ".bak", w.events[flushed + 3])
    end)

    it("keeps the old note when it cannot be replaced", function()
        local w = newWorld()
        local full = NOTES .. "/Note.md"
        w.put(full, "old")
        w.saveManifest({ ["Note.md"] = gitSha("old") })
        w.tree({ w.entry("Note.md", "new") })
        w.refuse("remove", "Read-only file system", function(path)
            return path == full
        end)

        assert.are.same(summary({ anonymous = true, failed = { "Note.md" } }), w.sync())
        assert.are.equal("old", w.read(full))
        assert.are.equal(gitSha("old"), w.manifest().files["Note.md"])
    end)

    it("downloads an updated note again when the new one could not take its place", function()
        local w = newWorld()
        local full = NOTES .. "/Note.md"
        w.put(full, "old")
        w.put(NOTES .. "/Note.sdr", "bookmarks")
        w.saveManifest({ ["Note.md"] = gitSha("old") })
        w.tree({ w.entry("Note.md", "new") })
        local refusing = true
        w.refuse("rename", "Input/output error", function(_, to)
            return refusing and to == full
        end)

        assert.are.same(summary({ anonymous = true, failed = { "Note.md" } }), w.sync())
        assert.are.equal(gitSha("old"), w.manifest().files["Note.md"])

        refusing = false
        assert.are.same(summary({ anonymous = true, downloaded = 1 }), w.sync())
        assert.are.equal("new", w.read(full))
        assert.are.equal("bookmarks", w.read(NOTES .. "/Note.sdr"))
    end)

    it("does not place a file it cannot flush to the disk", function()
        local w = newWorld()
        local bad = w.entry("Bad.md", "bad")
        w.tree({ bad, w.entry("Good.md", "good") })
        w.refuse("flush", "Input/output error", function(path)
            return path:find(bad.sha, 1, true) ~= nil
        end)

        assert.are.same(summary({ anonymous = true, downloaded = 1, failed = { "Bad.md" } }), w.sync())
        assert.is_nil(w.read(NOTES .. "/Bad.md"))
        assert.is_nil(w.read(NOTES .. "/.gitnotes-" .. bad.sha .. ".tmp"))
        assert.is_nil(w.manifest().files["Bad.md"])
    end)

    it("checks the new SHA before the manifest SHA, so its own file left by a break is no change", function()
        local w = newWorld()
        local note = w.entry("Note.md", "new")
        w.put(NOTES .. "/Note.md", "new")
        w.saveManifest({ ["Note.md"] = gitSha("old") })
        w.tree({ note })

        assert.are.same(summary({ anonymous = true }), w.sync())
        assert.are.equal(note.sha, w.manifest().files["Note.md"])
    end)

    it("leaves alone a file the manifest does not list", function()
        local w = newWorld()
        w.put(NOTES .. "/Note.md", "stray")
        w.tree({ w.entry("Note.md", "new") })

        for _ = 1, 2 do
            assert.are.same(summary({ anonymous = true, modified = { "Note.md" } }), w.sync())
            assert.are.equal("stray", w.read(NOTES .. "/Note.md"))
            assert.are.same({}, w.manifest().files)
        end
    end)

    it("reads local files only for paths that have something to do", function()
        local w = newWorld()
        w.put(NOTES .. "/Same.md", "same")
        w.put(NOTES .. "/Changed.md", "old")
        local changed = w.entry("Changed.md", "new")
        w.saveManifest({ ["Same.md"] = gitSha("same"), ["Changed.md"] = gitSha("old") })
        w.tree({ w.entry("Same.md", "same"), changed })

        w.sync()

        local temporary = NOTES .. "/.gitnotes-" .. changed.sha .. ".tmp"
        assert.are.same({ MANIFEST, NOTES .. "/Changed.md", temporary, temporary }, w.opened)
    end)

    it("does not place a file whose size or SHA does not match and goes on", function()
        local w = newWorld()
        local short, wrong, good = w.entry("Short.md", "abcd", 5), w.entry("Wrong.md", "abc"), w.entry("Good.md", "ok")
        w.github.blobs[wrong.sha] = "abd"
        w.tree({ short, wrong, good })

        assert.are.same(summary({ anonymous = true, downloaded = 1, failed = { "Short.md", "Wrong.md" } }), w.sync())
        assert.is_nil(w.read(NOTES .. "/Short.md"))
        assert.is_nil(w.read(NOTES .. "/Wrong.md"))
        assert.are.same({ ["Good.md"] = good.sha }, w.manifest().files)
        local names = {}
        for name in w.fs.dir(NOTES) do
            table.insert(names, name)
        end
        assert.are.same({ ".", "..", "Good.md" }, names)
    end)

    it("skips a Git LFS pointer, lists it with a mark and does not fetch it again", function()
        local w = newWorld()
        local video = w.entry("video.md", LFS_POINTER)
        w.tree({ video, w.entry("Note.md", "x") })

        local first = w.sync()
        w.github.calls = {}
        local second = w.sync()

        local skipped = { { path = "video.md", reason = "lfs" } }
        assert.are.same(summary({ anonymous = true, downloaded = 1, skipped = skipped }), first)
        assert.are.same(summary({ anonymous = true, skipped = skipped }), second)
        assert.is_nil(w.read(NOTES .. "/video.md"))
        assert.is_nil(w.read(NOTES .. "/.gitnotes-" .. video.sha .. ".tmp"))
        assert.are.same({ ["video.md"] = true }, w.manifest().lfs)
        assert.are.equal(1, #w.github.calls)
    end)

    it("removes the old copy of a file that moved to Git LFS", function()
        local w = newWorld()
        w.put(NOTES .. "/Docs/Book.pdf", "pdf")
        w.put(NOTES .. "/Docs/Book.sdr", "bookmarks")
        w.put(CACHE .. "/Docs/Book.pdf", "copy")
        w.saveManifest({ ["Docs/Book.pdf"] = gitSha("pdf") })
        local pointer = w.entry("Docs/Book.pdf", LFS_POINTER)
        w.tree({ pointer, w.entry("Note.md", "x") })

        local result = w.sync()

        assert.are.same({ { path = "Docs/Book.pdf", reason = "lfs" } }, result.skipped)
        assertOrder(w.events, "meta deleted " .. NOTES .. "/Docs/Book.pdf", "remove " .. NOTES .. "/Docs/Book.pdf")
        assert.is_nil(w.fs.mode(NOTES .. "/Docs"))
        assert.is_nil(w.read(CACHE .. "/Docs/Book.pdf"))
        assert.are.same({ ["Docs/Book.pdf"] = true }, w.manifest().lfs)
    end)

    it("reports an old copy it cannot remove when the file moved to Git LFS", function()
        local w = newWorld()
        w.put(NOTES .. "/Book.pdf", "pdf")
        w.saveManifest({ ["Book.pdf"] = gitSha("pdf") })
        w.tree({ w.entry("Book.pdf", LFS_POINTER) })
        w.refuse("remove", "Permission denied", function(path)
            return path == NOTES .. "/Book.pdf"
        end)

        assert.are.same(summary({ anonymous = true, undeleted = { "Book.pdf" } }), w.sync())
        assert.are.equal("pdf", w.read(NOTES .. "/Book.pdf"))
        assert.are.same({ ["Book.pdf"] = gitSha("pdf") }, w.manifest().files)
        assert.are.same({}, w.manifest().lfs)
    end)

    it("downloads a file of 1024 bytes that starts like an LFS pointer", function()
        local w = newWorld()
        local content = LFS_POINTER .. ("x"):rep(1024 - #LFS_POINTER)
        w.tree({ w.entry("big.md", content), w.entry("small.md", LFS_POINTER:sub(1, 41) .. "!") })

        assert.are.same(summary({ anonymous = true, downloaded = 2 }), w.sync())
        assert.are.equal(content, w.read(NOTES .. "/big.md"))
    end)

    it("marks a file not downloaded on an HTTP error for its blob and goes on", function()
        local w = newWorld()
        local broken, good = w.entry("A.md", "a"), w.entry("B.md", "b")
        w.github.errors[broken.sha] = { kind = "http", status = 502 }
        w.tree({ broken, good })

        assert.are.same(summary({ anonymous = true, downloaded = 1, failed = { "A.md" } }), w.sync())
        assert.is_nil(w.read(NOTES .. "/.gitnotes-" .. broken.sha .. ".tmp"))
        assert.are.same({ ["B.md"] = good.sha }, w.manifest().files)
    end)

    it("stops on a general error, keeps what it has and saves the manifest", function()
        for _, kind in ipairs({
            "auth",
            "rate_limit",
            "network",
            "timeout",
            "proxy",
            "certificate",
            "file",
            "moved",
            "not_found",
            "response",
        }) do
            local w = newWorld()
            local a, b, c = w.entry("A.md", "a"), w.entry("B.md", "b"), w.entry("C.md", "c")
            w.github.errors[b.sha] = { kind = kind }
            w.tree({ a, b, c })

            assert.are.same(summary({ anonymous = true, downloaded = 1, stop = { kind = kind } }), w.sync(), kind)
            assert.are.same({ ["A.md"] = a.sha }, w.manifest().files, kind)
            assert.is_nil(w.read(NOTES .. "/.gitnotes-" .. b.sha .. ".tmp"), kind)
            assert.are.equal(3, #w.github.calls, kind)
        end
    end)

    it("marks a file not downloaded when its folder cannot be made", function()
        local w = newWorld()
        w.put(NOTES .. "/Work", "a file")
        local plan = w.entry("Work/Plan.md", "x")
        w.tree({ plan, w.entry("B.md", "b") })

        assert.are.same(summary({ anonymous = true, downloaded = 1, failed = { "Work/Plan.md" } }), w.sync())
        assert.is_nil(w.read(NOTES .. "/.gitnotes-" .. plan.sha .. ".tmp"))
    end)
end)

describe("sync deletions", function()
    it("clears KOReader metadata before the file, then the cached copy and the empty folders", function()
        local w = newWorld()
        w.put(NOTES .. "/Work/Deep/Old.md", "old")
        w.put(NOTES .. "/Work/Deep/Old.sdr", "bookmarks")
        w.put(NOTES .. "/Keep.md", "keep")
        w.put(CACHE .. "/Work/Deep/Old.md", "copy")
        w.saveManifest({ ["Work/Deep/Old.md"] = gitSha("old"), ["Keep.md"] = gitSha("keep") })
        w.tree({ w.entry("Keep.md", "keep") })

        assert.are.same(summary({ anonymous = true, deleted = 1 }), w.sync())
        assertOrder(
            w.events,
            "meta deleted " .. NOTES .. "/Work/Deep/Old.md",
            "remove " .. NOTES .. "/Work/Deep/Old.md",
            "remove " .. CACHE .. "/Work/Deep/Old.md",
            "rmdir " .. NOTES .. "/Work/Deep",
            "rmdir " .. NOTES .. "/Work"
        )
        assert.is_nil(indexOf(w.events, "rmdir " .. NOTES))
        assert.is_nil(w.fs.mode(NOTES .. "/Work"))
        assert.is_nil(w.fs.mode(CACHE .. "/Work"))
        assert.are.equal("directory", w.fs.mode(NOTES))
        assert.are.equal("directory", w.fs.mode(CACHE))
        assert.is_nil(w.read(NOTES .. "/Work/Deep/Old.sdr"))
        assert.are.same({ ["Keep.md"] = gitSha("keep") }, w.manifest().files)
    end)

    it("stops pruning at the first folder that is not empty", function()
        local w = newWorld()
        w.put(NOTES .. "/Work/Deep/Old.md", "old")
        w.put(NOTES .. "/Work/Other.md", "other")
        w.saveManifest({ ["Work/Deep/Old.md"] = gitSha("old"), ["Work/Other.md"] = gitSha("other") })
        w.tree({ w.entry("Work/Other.md", "other") })

        w.sync()

        assert.is_nil(w.fs.mode(NOTES .. "/Work/Deep"))
        assert.are.equal("directory", w.fs.mode(NOTES .. "/Work"))
    end)

    it("keeps a file it cannot remove in the manifest and reports it", function()
        local w = newWorld()
        w.put(NOTES .. "/Old.md", "old")
        w.put(NOTES .. "/Keep.md", "keep")
        w.saveManifest({ ["Old.md"] = gitSha("old"), ["Keep.md"] = gitSha("keep") })
        w.tree({ w.entry("Keep.md", "keep") })
        w.refuse("remove", "Permission denied", function(path)
            return path == NOTES .. "/Old.md"
        end)

        assert.are.same(summary({ anonymous = true, undeleted = { "Old.md" } }), w.sync())
        assert.are.equal(gitSha("old"), w.manifest().files["Old.md"])
    end)

    it("takes a file that is already gone as deleted", function()
        local w = newWorld()
        w.put(NOTES .. "/Keep.md", "keep")
        w.saveManifest({ ["Gone.md"] = gitSha("gone"), ["Keep.md"] = gitSha("keep") })
        w.tree({ w.entry("Keep.md", "keep") })

        assert.are.same(summary({ anonymous = true, deleted = 1 }), w.sync())
        assert.are.same({ ["Keep.md"] = gitSha("keep") }, w.manifest().files)
    end)

    it("keeps a file changed on the reader together with its old SHA", function()
        local w = newWorld()
        w.put(NOTES .. "/Old.md", "edited")
        w.put(NOTES .. "/Keep.md", "keep")
        w.saveManifest({ ["Old.md"] = gitSha("old"), ["Keep.md"] = gitSha("keep") })
        w.tree({ w.entry("Keep.md", "keep") })

        assert.are.same(summary({ anonymous = true, modified = { "Old.md" } }), w.sync())
        assert.are.equal("edited", w.read(NOTES .. "/Old.md"))
        assert.are.equal(gitSha("old"), w.manifest().files["Old.md"])
        assert.is_nil(indexOf(w.events, "meta deleted " .. NOTES .. "/Old.md"))
    end)

    it("deletes a file that became empty", function()
        local w = newWorld()
        w.put(NOTES .. "/Old.md", "")
        w.put(NOTES .. "/Keep.md", "keep")
        w.saveManifest({ ["Old.md"] = gitSha("old"), ["Keep.md"] = gitSha("keep") })
        w.tree({ w.entry("Keep.md", "keep") })

        assert.are.same(summary({ anonymous = true, deleted = 1 }), w.sync())
        assert.is_nil(w.read(NOTES .. "/Old.md"))
    end)

    it("never touches a manifest path that leaves the notes folder", function()
        local w = newWorld()
        w.put("/secret.md", "secret")
        w.put(NOTES .. "/Keep.md", "keep")
        w.saveManifest({ ["../secret.md"] = gitSha("secret"), ["Keep.md"] = gitSha("keep") })
        w.tree({ w.entry("Keep.md", "keep") })

        assert.are.same(summary({ anonymous = true }), w.sync())
        assert.are.equal("secret", w.read("/secret.md"))
        assert.are.same({ ["Keep.md"] = gitSha("keep") }, w.manifest().files)
        assert.is_nil(indexOf(w.events, "meta deleted " .. NOTES .. "/../secret.md"))
    end)

    it("never moves a file in from a manifest path that leaves the notes folder", function()
        local w = newWorld()
        w.put("/secret.md", "secret")
        w.saveManifest({ ["../secret.md"] = gitSha("secret") })
        w.tree({ w.entry("Secret.md", "secret") })

        assert.are.same(summary({ anonymous = true, downloaded = 1 }), w.sync())
        assert.are.equal("secret", w.read("/secret.md"))
        assert.are.equal("secret", w.read(NOTES .. "/Secret.md"))
    end)

    it("drops an LFS path from the manifest without touching the disk", function()
        local w = newWorld()
        w.put(NOTES .. "/Keep.md", "keep")
        w.saveManifest(
            { ["video.md"] = gitSha(LFS_POINTER), ["Keep.md"] = gitSha("keep") },
            { lfs = { ["video.md"] = true } }
        )
        w.tree({ w.entry("Keep.md", "keep") })

        assert.are.same(summary({ anonymous = true }), w.sync())
        assert.are.same({ ["Keep.md"] = gitSha("keep") }, w.manifest().files)
        assert.are.same({}, w.manifest().lfs)
    end)

    it("removes the old name before it writes a name that differs only in case", function()
        local w = newWorld({ caseless = true })
        w.put(NOTES .. "/Plan.md", "old")
        w.saveManifest({ ["Plan.md"] = gitSha("old") })
        w.tree({ w.entry("plan.md", "new") })

        assert.are.same(summary({ anonymous = true, deleted = 1, downloaded = 1 }), w.sync())
        assert.are.equal("new", w.files[NOTES .. "/plan.md"])
        assert.is_nil(w.files[NOTES .. "/Plan.md"])
    end)
end)

describe("sync renames", function()
    it("moves a file with the same SHA to its new path together with its metadata", function()
        local w = newWorld()
        local sha = gitSha("note")
        w.put(NOTES .. "/Old/Note.md", "note")
        w.put(NOTES .. "/Old/Note.sdr", "bookmarks")
        w.put(CACHE .. "/Old/Note.md", "copy")
        w.saveManifest({ ["Old/Note.md"] = sha })
        w.tree({ w.entry("New/Note.md", "note") })

        assert.are.same(summary({ anonymous = true, moved = 1 }), w.sync())
        assertOrder(
            w.events,
            "makePath " .. NOTES .. "/New",
            "rename " .. NOTES .. "/Old/Note.md " .. NOTES .. "/New/Note.md",
            "meta moved " .. NOTES .. "/Old/Note.md " .. NOTES .. "/New/Note.md",
            "remove " .. CACHE .. "/Old/Note.md"
        )
        assert.are.equal("note", w.read(NOTES .. "/New/Note.md"))
        assert.are.equal("bookmarks", w.read(NOTES .. "/New/Note.sdr"))
        assert.is_nil(w.fs.mode(NOTES .. "/Old"))
        assert.is_nil(w.fs.mode(CACHE .. "/Old"))
        assert.are.equal(1, #w.github.calls)
        assert.are.same({ ["New/Note.md"] = sha }, w.manifest().files)
    end)

    it("keeps the metadata where it is when the rename fails", function()
        local w = newWorld()
        w.put(NOTES .. "/Old.md", "note")
        w.put(NOTES .. "/Old.sdr", "bookmarks")
        w.put(NOTES .. "/Sub", "a file")
        w.saveManifest({ ["Old.md"] = gitSha("note") })
        w.tree({ w.entry("Sub/Old.md", "note") })

        local result = w.sync()

        assert.are.same({ "Sub/Old.md" }, result.failed)
        assert.are.equal("bookmarks", w.read(NOTES .. "/Old.sdr"))
        assert.is_nil(indexOf(w.events, "rename " .. NOTES .. "/Old.md " .. NOTES .. "/Sub/Old.md"))
        assert.are.equal(gitSha("note"), w.manifest().files["Old.md"])
    end)

    it("moves the bookmarks of a file that became empty and downloads it at the new path", function()
        for _, path in ipairs({ "Sub/Note.md", "note.md" }) do
            local w = newWorld()
            w.put(NOTES .. "/Note.md", "")
            w.put(NOTES .. "/Note.sdr", "bookmarks")
            w.saveManifest({ ["Note.md"] = gitSha("text") })
            w.tree({ w.entry(path, "text") })
            w.github.errors[gitSha("text")] = { kind = "http", status = 502 }

            assert.are.same(summary({ anonymous = true, failed = { path } }), w.sync())
            assert.are.equal("bookmarks", w.read(sidecar(NOTES .. "/" .. path)))
            assert.is_nil(w.read(NOTES .. "/Note.md"))

            w.github.errors = {}

            assert.are.same(summary({ anonymous = true, downloaded = 1 }), w.sync())
            assert.are.equal("text", w.read(NOTES .. "/" .. path))
            assert.are.equal("bookmarks", w.read(sidecar(NOTES .. "/" .. path)))
            assert.are.same({ [path] = gitSha("text") }, w.manifest().files)
        end
    end)

    it("moves the bookmarks again when the file moves once more before it is downloaded", function()
        local w = newWorld()
        w.put(NOTES .. "/Note.md", "")
        w.put(NOTES .. "/Note.sdr", "bookmarks")
        w.saveManifest({ ["Note.md"] = gitSha("text") })
        w.tree({ w.entry("Sub/Note.md", "text") })
        w.github.errors[gitSha("text")] = { kind = "http", status = 502 }
        w.sync()
        w.github.errors = {}
        w.tree({ w.entry("New/Note.md", "text") })

        assert.are.same(summary({ anonymous = true, downloaded = 1 }), w.sync())
        assert.are.equal("text", w.read(NOTES .. "/New/Note.md"))
        assert.are.equal("bookmarks", w.read(NOTES .. "/New/Note.sdr"))
        assert.is_nil(w.read(NOTES .. "/Sub/Note.md"))
    end)

    it("counts a moved empty file once in the progress", function()
        local w = newWorld()
        w.put(NOTES .. "/Note.md", "")
        w.saveManifest({ ["Note.md"] = gitSha("text") })
        w.tree({ w.entry("Sub/Note.md", "text"), w.entry("Z.md", "z") })

        w.sync()

        assert.are.same({ { 1, 3 }, { 2, 3 }, { 3, 3 } }, w.progress)
    end)

    it("pairs each deleted path with at most one new path, both in path order", function()
        local w = newWorld()
        local sha = gitSha("same")
        w.put(NOTES .. "/A.md", "same")
        w.put(NOTES .. "/B.md", "same")
        w.put(NOTES .. "/C.md", "same")
        w.saveManifest({ ["A.md"] = sha, ["B.md"] = sha, ["C.md"] = sha })
        w.tree({ w.entry("X.md", "same"), w.entry("Y.md", "same") })

        assert.are.same(summary({ anonymous = true, moved = 2, deleted = 1 }), w.sync())
        assertOrder(
            w.events,
            "meta deleted " .. NOTES .. "/C.md",
            "rename " .. NOTES .. "/A.md " .. NOTES .. "/X.md",
            "rename " .. NOTES .. "/B.md " .. NOTES .. "/Y.md"
        )
        assert.are.same({ ["X.md"] = sha, ["Y.md"] = sha }, w.manifest().files)
    end)

    it("downloads the new paths that have no old path left to move", function()
        local w = newWorld()
        local sha = gitSha("same")
        w.put(NOTES .. "/A.md", "same")
        w.saveManifest({ ["A.md"] = sha })
        w.tree({ w.entry("X.md", "same"), w.entry("Y.md", "same") })

        assert.are.same(summary({ anonymous = true, moved = 1, downloaded = 1 }), w.sync())
        assert.are.equal("same", w.read(NOTES .. "/Y.md"))
    end)

    it("deletes and downloads instead of moving a source changed on the reader", function()
        local w = newWorld()
        w.put(NOTES .. "/Old.md", "edited")
        w.saveManifest({ ["Old.md"] = gitSha("note") })
        w.tree({ w.entry("New.md", "note") })

        assert.are.same(summary({ anonymous = true, modified = { "Old.md" }, downloaded = 1 }), w.sync())
        assert.are.equal("edited", w.read(NOTES .. "/Old.md"))
        assert.are.equal("note", w.read(NOTES .. "/New.md"))
    end)

    it("downloads a file that could not be moved in path order with the rest", function()
        local w = newWorld()
        w.put(NOTES .. "/Old.md", "edited")
        w.saveManifest({ ["Old.md"] = gitSha("note") })
        local moved, added = w.entry("A.md", "note"), w.entry("B.md", "new")
        w.tree({ moved, added })

        w.sync()

        assert.are.equal(moved.sha, w.github.calls[2][3])
        assert.are.equal(added.sha, w.github.calls[3][3])
    end)

    it("downloads when the source is gone", function()
        local w = newWorld()
        w.saveManifest({ ["Old.md"] = gitSha("note") })
        w.tree({ w.entry("New.md", "note") })

        assert.are.same(summary({ anonymous = true, deleted = 1, downloaded = 1 }), w.sync())
    end)

    it("does not move over a file that is already at the new path", function()
        local w = newWorld()
        w.put(NOTES .. "/Old.md", "note")
        w.put(NOTES .. "/New.md", "note")
        w.saveManifest({ ["Old.md"] = gitSha("note") })
        w.tree({ w.entry("New.md", "note") })

        assert.are.same(summary({ anonymous = true, deleted = 1 }), w.sync())
        assert.is_nil(w.read(NOTES .. "/Old.md"))
        assert.are.equal(1, #w.github.calls)
    end)

    it("does not move an LFS path", function()
        local w = newWorld()
        local sha = gitSha(LFS_POINTER)
        w.github.blobs[sha] = LFS_POINTER
        w.saveManifest({ ["old.md"] = sha }, { lfs = { ["old.md"] = true } })
        w.tree({ w.entry("new.md", LFS_POINTER) })

        assert.are.same(summary({ anonymous = true, skipped = { { path = "new.md", reason = "lfs" } } }), w.sync())
        assert.are.same({ ["new.md"] = true }, w.manifest().lfs)
    end)
end)

describe("sync on a file system without case", function()
    it("reproduces the evidence: a plain rename keeps the old name and the metadata move erases it", function()
        local w = newWorld({ caseless = true })
        w.put(NOTES .. "/Plan.md", "x")
        w.put(NOTES .. "/Plan.sdr", "bookmarks")

        assert.is_true(w.fs.rename(NOTES .. "/Plan.md", NOTES .. "/plan.md"))
        w.metadata.moved(NOTES .. "/Plan.md", NOTES .. "/plan.md")

        assert.are.equal("x", w.files[NOTES .. "/Plan.md"])
        assert.is_nil(w.files[NOTES .. "/plan.md"])
        assert.is_nil(w.read(NOTES .. "/plan.sdr"))
    end)

    it("keeps a file changed on the reader when the new name differs only in case", function()
        local w = newWorld({ caseless = true })
        w.put(NOTES .. "/Plan.md", "edited")
        w.saveManifest({ ["Plan.md"] = gitSha("old") })
        w.tree({ w.entry("plan.md", "new") })

        assert.are.same(summary({ anonymous = true, modified = { "Plan.md", "plan.md" } }), w.sync())
        assert.are.equal("edited", w.files[NOTES .. "/Plan.md"])
        assert.are.same({ ["Plan.md"] = gitSha("old") }, w.manifest().files)
    end)

    it("leaves a stray file alone once the manifest path that differs in case is deleted", function()
        local w = newWorld()
        w.put(NOTES .. "/Plan.md", "old")
        w.put(NOTES .. "/plan.md", "stray")
        w.saveManifest({ ["Plan.md"] = gitSha("old") })
        w.tree({ w.entry("plan.md", "new") })

        assert.are.same(summary({ anonymous = true, deleted = 1, modified = { "plan.md" } }), w.sync())
        assert.are.equal("stray", w.read(NOTES .. "/plan.md"))
        assert.are.same({}, w.manifest().files)
    end)

    it("renames a path that changes only in case in two steps and keeps the bookmarks", function()
        local w = newWorld({ caseless = true })
        local sha = gitSha("x")
        local middle = NOTES .. "/Work/.gitnotes-" .. sha .. ".md"
        w.put(NOTES .. "/Work/Plan.md", "x")
        w.put(NOTES .. "/Work/Plan.sdr", "bookmarks")
        w.saveManifest({ ["Work/Plan.md"] = sha })
        w.tree({ w.entry("Work/plan.md", "x") })

        assert.are.same(summary({ anonymous = true, moved = 1 }), w.sync())
        assertOrder(
            w.events,
            "rename " .. NOTES .. "/Work/Plan.md " .. middle,
            "meta moved " .. NOTES .. "/Work/Plan.md " .. middle,
            "rename " .. middle .. " " .. NOTES .. "/Work/plan.md",
            "meta moved " .. middle .. " " .. NOTES .. "/Work/plan.md"
        )
        assert.are.equal("x", w.files[NOTES .. "/Work/plan.md"])
        assert.is_nil(w.files[NOTES .. "/Work/Plan.md"])
        assert.are.equal("bookmarks", w.files[NOTES .. "/Work/plan.sdr"])
        assert.are.same({ ["Work/plan.md"] = sha }, w.manifest().files)
    end)

    it("puts the file and its bookmarks back when the second step fails", function()
        local w = newWorld({ caseless = true })
        local sha = gitSha("x")
        local middle = NOTES .. "/Work/.gitnotes-" .. sha .. ".md"
        w.put(NOTES .. "/Work/Plan.md", "x")
        w.put(NOTES .. "/Work/Plan.sdr", "bookmarks")
        w.saveManifest({ ["Work/Plan.md"] = sha })
        w.tree({ w.entry("Work/plan.md", "x") })
        w.refuse("rename", "Input/output error", function(from, to)
            return from == middle and to ~= NOTES .. "/Work/Plan.md"
        end)

        assert.are.same(summary({ anonymous = true, failed = { "Work/plan.md" } }), w.sync())
        assertOrder(
            w.events,
            "rename " .. NOTES .. "/Work/Plan.md " .. middle,
            "meta moved " .. NOTES .. "/Work/Plan.md " .. middle,
            "rename " .. middle .. " " .. NOTES .. "/Work/Plan.md",
            "meta moved " .. middle .. " " .. NOTES .. "/Work/Plan.md"
        )
        assert.are.equal("x", w.files[NOTES .. "/Work/Plan.md"])
        assert.are.equal("bookmarks", w.files[NOTES .. "/Work/Plan.sdr"])
        assert.is_nil(w.read(middle))
        assert.are.same({ ["Work/Plan.md"] = sha }, w.manifest().files)
    end)

    it("uses two steps on a file system with case too", function()
        local w = newWorld()
        local sha = gitSha("x")
        w.put(NOTES .. "/Plan.md", "x")
        w.saveManifest({ ["Plan.md"] = sha })
        w.tree({ w.entry("plan.md", "x") })

        w.sync()

        assert.is_truthy(indexOf(w.events, "rename " .. NOTES .. "/Plan.md " .. NOTES .. "/.gitnotes-" .. sha .. ".md"))
        assert.are.equal("x", w.files[NOTES .. "/plan.md"])
    end)
end)

describe("sync with another source", function()
    local function switched(accept)
        local w = newWorld()
        w.accept = accept
        w.put(NOTES .. "/Same.md", "same")
        w.put(NOTES .. "/Same.sdr", "bookmarks")
        w.put(NOTES .. "/Gone.md", "gone")
        w.put(NOTES .. "/.gitnotes-dead.tmp", "left")
        w.saveManifest({ ["Same.md"] = gitSha("same"), ["Gone.md"] = gitSha("gone") }, { branch = "draft" })
        w.tree({ w.entry("Same.md", "same"), w.entry("New.md", "new") })
        return w
    end

    it("asks first and changes nothing when the answer is no", function()
        local w = switched(false)
        local before = snapshot(w)

        assert.are.same(summary({ anonymous = true, stop = { kind = "declined" } }), w.sync())
        assert.are.same(
            { { { repo = "artengin/notes", branch = "draft" }, { repo = "artengin/notes", branch = "main" } } },
            w.confirms
        )
        assert.are.same(before, snapshot(w))
        assert.are.equal(1, #w.github.calls)
    end)

    it("keeps the files with the same SHA and their bookmarks when the answer is yes", function()
        local w = switched(true)

        assert.are.same(summary({ anonymous = true, deleted = 1, downloaded = 1 }), w.sync())
        assert.are.equal("bookmarks", w.read(NOTES .. "/Same.sdr"))
        assert.are.equal("same", w.read(NOTES .. "/Same.md"))
        assert.is_nil(w.read(NOTES .. "/Gone.md"))
        local manifest = w.manifest()
        assert.are.equal("main", manifest.branch)
        assert.are.same({ ["Same.md"] = gitSha("same"), ["New.md"] = gitSha("new") }, manifest.files)
    end)

    it("writes the new source at the first save, so a break does not ask again", function()
        local w = switched(true)
        w.github.errors[gitSha("new")] = { kind = "network" }

        w.sync()
        w.github.errors = {}
        w.confirms = {}
        local result = w.sync()

        assert.are.equal("main", w.manifest().branch)
        assert.are.same({}, w.confirms)
        assert.are.same(summary({ anonymous = true, downloaded = 1 }), result)
    end)

    it("does not ask when the manifest lists no files", function()
        local w = newWorld()
        w.saveManifest({}, { branch = "draft" })
        w.tree({ w.entry("Note.md", "x") })

        w.sync()

        assert.are.same({}, w.confirms)
    end)

    it("asks first and changes nothing when the only note is changed and the answer is no", function()
        local w = newWorld()
        w.accept = false
        w.put(NOTES .. "/Only.md", "mine")
        w.saveManifest({ ["Only.md"] = gitSha("only") }, { branch = "draft" })
        w.tree({ w.entry("Only.md", "only") })
        local before = snapshot(w)

        assert.are.same({ kind = "declined" }, w.sync().stop)
        assert.are.equal(1, #w.confirms)
        assert.are.same(before, snapshot(w))
    end)

    for name, token in pairs({ ["with a token"] = "TOKEN", ["without a token"] = false }) do
        it("forgets a changed file the new source has too and leaves its text alone, " .. name, function()
            local w = switched(true)
            w.token = token or nil
            w.put(NOTES .. "/Same.md", "same but mine")

            local first, second = w.sync(), w.sync()

            assert.are.same({ "Same.md" }, first.modified)
            assert.are.same({ "Same.md" }, second.modified)
            assert.are.equal(1, #w.confirms)
            assert.are.equal("same but mine", w.read(NOTES .. "/Same.md"))
            assert.are.same({ ["New.md"] = gitSha("new") }, w.manifest().files)
            assert.are.same({}, w.sending)
        end)
    end

    it("forgets every changed file the new source has, with the same text there or another one", function()
        local w = switched(true)
        local mine = { ["First.md"] = "my first", ["Second.md"] = "my second", ["Third.md"] = "my third" }
        for path, text in pairs(mine) do
            w.put(NOTES .. "/" .. path, text)
        end
        w.saveManifest({
            ["First.md"] = gitSha("first"),
            ["Second.md"] = gitSha("second"),
            ["Third.md"] = gitSha("third"),
        }, { branch = "draft" })
        w.tree({ w.entry("First.md", "first"), w.entry("Second.md", "second there"), w.entry("Third.md", "third") })

        assert.are.same({ "First.md", "Second.md", "Third.md" }, w.sync().modified)

        assert.are.same({}, w.manifest().files)
        for path, text in pairs(mine) do
            assert.are.equal(text, w.read(NOTES .. "/" .. path))
        end
    end)

    it("remembers a changed file the new source does not have and never sends it there", function()
        local w = switched(true)
        w.token = "TOKEN"
        w.put(NOTES .. "/Gone.md", "gone but mine")

        local first, second = w.sync(), w.sync()

        assert.are.same({ "Gone.md" }, first.modified)
        assert.are.same({ "Gone.md" }, second.modified)
        assert.are.equal("gone but mine", w.read(NOTES .. "/Gone.md"))
        assert.are.equal(gitSha("gone"), w.manifest().files["Gone.md"])
        assert.are.same({}, w.sending)
    end)

    it("does not download a skipped LFS file again when the new source has the same one", function()
        local w = switched(true)
        local pointer = w.entry("video.md", LFS_POINTER)
        w.saveManifest({ ["video.md"] = pointer.sha }, { branch = "draft", lfs = { ["video.md"] = true } })
        w.tree({ pointer })

        assert.are.same({ { path = "video.md", reason = "lfs" } }, w.sync().skipped)
        assert.are.equal(1, #w.github.calls)
    end)
end)

describe("sync of a renamed repository", function()
    local function renamedWorld()
        local w = newWorld()
        local note = w.entry("Note.md", "x")
        w.tree({ note })
        w.sync()
        w.events, w.github.calls = {}, {}
        w.github.result.renamed = "team/ideas"
        return w, note
    end

    it("goes on under the new name without a question", function()
        local w, note = renamedWorld()
        local fresh = w.entry("New.md", "new")
        w.tree({ note, fresh })
        w.github.result.renamed = "team/ideas"

        local result = w.sync()

        assert.are.same(summary({ anonymous = true, downloaded = 1, renamed = "team/ideas" }), result)
        assert.are.same({}, w.confirms)
        assert.are.same({ "tree", "artengin/notes", "main" }, w.github.calls[1])
        assert.are.same({ "blob", "team/ideas", fresh.sha }, {
            w.github.calls[2][1],
            w.github.calls[2][2],
            w.github.calls[2][3],
        })
        assert.are.same({ "team/ideas" }, w.renames)
        assert.are.equal("team/ideas", w.manifest().repo)
    end)

    it("saves the new name in the manifest before the settings even when no file changed", function()
        local w = renamedWorld()

        assert.are.same(summary({ anonymous = true, renamed = "team/ideas" }), w.sync())
        assertOrder(w.events, "write " .. MANIFEST, "renamed team/ideas")
        assert.are.equal("team/ideas", w.manifest().repo)
    end)

    it("keeps the name in the settings when the manifest cannot be saved", function()
        local w = renamedWorld()
        w.refuse("writeFile", "No space left on device", function(path)
            return path == MANIFEST
        end)

        local result = w.sync()

        assert.are.equal("manifest", result.stop.kind)
        assert.is_nil(result.renamed)
        assert.are.same({}, w.renames)
    end)

    it("takes the new name again after a break between the manifest and the settings", function()
        local w = renamedWorld()
        w.saveManifest(w.manifest().files, { repo = "team/ideas" })

        assert.are.same(summary({ anonymous = true, renamed = "team/ideas" }), w.sync())
        assert.are.same({}, w.confirms)
    end)

    it("still asks when the folder holds the files of another repository", function()
        local w = renamedWorld()
        w.saveManifest(w.manifest().files, { repo = "artengin/other" })
        w.accept = false

        assert.are.same({ kind = "declined" }, w.sync().stop)
        assert.are.same(
            { { { repo = "artengin/other", branch = "main" }, { repo = "team/ideas", branch = "main" } } },
            w.confirms
        )
        assert.are.same({}, w.renames)
    end)

    it("reports the new name even when the settings refuse it", function()
        local w = renamedWorld()
        w.renameRefused = true

        assert.are.same(summary({ anonymous = true, renamed = "team/ideas" }), w.sync())
    end)

    it("knows its own manifest by the old name in another letter case or with the .git tail", function()
        for _, repository in ipairs({ "Artengin/Notes", "artengin/notes.git" }) do
            local w = renamedWorld()

            w.sync({ repository = repository })

            assert.are.same({}, w.confirms, repository)
        end
    end)

    it("downloads a file by its commit under the new name", function()
        local w, note = renamedWorld()
        w.tree({ note, w.entry("New.md", "new") })
        w.github.result.renamed, w.github.result.commit = "team/ideas", COMMIT

        assert.are.equal(1, w.sync().downloaded)
        assert.are.same({ "raw", "team/ideas" }, { w.github.calls[2][1], w.github.calls[2][2] })
        assert.are.equal(2, #w.github.calls)
    end)

    it("downloads the archive under the new name", function()
        local w = newWorld()
        w.tree(many(w, 25))
        w.github.result.renamed = "team/ideas"

        assert.are.equal(25, w.sync().downloaded)
        assert.are.same({ "archive", "team/ideas" }, { w.github.calls[2][1], w.github.calls[2][2] })
        assert.are.equal(2, #w.github.calls)
    end)

    it("saves the new name when the synchronization is cancelled", function()
        local w, note = renamedWorld()
        w.tree({ note, w.entry("New.md", "new") })
        w.github.result.renamed = "team/ideas"
        w.cancelAt = 1

        local result = w.sync()

        assert.are.same({ kind = "cancelled" }, result.stop)
        assert.are.equal("team/ideas", result.renamed)
        assert.are.same({ "team/ideas" }, w.renames)
        assert.are.equal("team/ideas", w.manifest().repo)
    end)
end)

describe("sync of changes made on the reader", function()
    local BASE = { commit = "c0" }

    local function change(kind, fields)
        local result = { kind = kind, commit = BASE.commit }
        for name, value in pairs(fields or {}) do
            result[name] = value
        end
        return result
    end

    local function worldWith(notes, setup)
        local w = newWorld(setup)
        local entries, files = {}, {}
        for path, content in pairs(notes) do
            table.insert(entries, w.entry(path, content))
            files[path] = gitSha(content)
            w.put(NOTES .. "/" .. path, content)
        end
        w.tree(entries)
        w.github.result.commit = COMMIT
        w.history[BASE.commit] = files
        w.saveManifest(files)
        w.token, w.reason = "TOKEN", nil
        return w
    end

    local function edit(w, path, content, fields)
        w.put(NOTES .. "/" .. path, content)
        w.changes[path] = change("edited", fields)
    end

    local function erase(w, path, fields)
        w.drop(NOTES .. "/" .. path)
        w.changes[path] = change("deleted", fields)
    end

    local function push(w, notes)
        local entries = {}
        for path, content in pairs(notes) do
            table.insert(entries, w.entry(path, content))
        end
        w.tree(entries)
        w.github.result.commit = hash("theirs")
    end

    local function online(w)
        local result = {}
        for _, entry in ipairs(w.github.result.entries) do
            result[entry.path] = w.github.blobs[entry.sha]
        end
        return result
    end

    local function names(w)
        local result = {}
        for _, call in ipairs(w.github.calls) do
            table.insert(result, call[1])
        end
        return result
    end

    local function report(fields)
        local result = summary({ anonymous = false, sent = 0, unsent = {}, kept = {} })
        for name, value in pairs(fields or {}) do
            result[name] = value
        end
        return result
    end

    it("sends an edited note over the version it was made from", function()
        local w = worldWith({ ["Work/Plan.md"] = "v1", ["Other.md"] = "other" })
        edit(w, "Work/Plan.md", "mine")

        assert.are.same(report({ sent = 1 }), w.sync())

        assert.are.same({
            { "tree", "artengin/notes", "main", "TOKEN" },
            { "put", "artengin/notes", "main", "Work/Plan.md", "mine", gitSha("v1"), "TOKEN" },
            { "tree", "artengin/notes", hash("commit 1"), "TOKEN" },
        }, w.github.calls)
        assert.are.same({}, w.changes)
        assert.are.equal("mine", w.read(NOTES .. "/Work/Plan.md"))
        assert.are.equal(gitSha("mine"), w.manifest().files["Work/Plan.md"])
        assert.are.equal(hash("commit 1"), w.commit)
        assert.are.same({ { 1, 1 } }, w.sending)
    end)

    it("remembers the text before sending it and lets the change go after the manifest is saved", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        edit(w, "Plan.md", "mine")
        local marked
        local put = w.github.put
        w.github.put = function(...)
            marked = w.changes["Plan.md"]
            return put(...)
        end

        w.sync()

        assert.are.same({ kind = "edited", commit = "c0", sent = gitSha("mine") }, marked)
        assertOrder(w.events, "mark Plan.md edited", "put Plan.md", "write " .. MANIFEST, "mark Plan.md none")
    end)

    it("saves the manifest once when there is nothing to download after sending", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        edit(w, "Plan.md", "mine")

        w.sync()

        local writes = 0
        for _, event in ipairs(w.events) do
            writes = writes + (event == "write " .. MANIFEST and 1 or 0)
        end
        assert.are.equal(1, writes)
    end)

    it("sends a new note and keeps it on the reader", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        edit(w, "Work/New.md", "new")

        assert.are.same(report({ sent = 1 }), w.sync())

        assert.are.equal("new", w.github.calls[2][6])
        assert.are.equal("new", w.read(NOTES .. "/Work/New.md"))
        assert.are.equal(gitSha("new"), w.manifest().files["Work/New.md"])
        assert.are.same({ ["Plan.md"] = "v1", ["Work/New.md"] = "new" }, online(w))
    end)

    it("sends the first note to a repository without a file to download", function()
        local w = worldWith({ ["tool.py"] = "code" })
        edit(w, "New.md", "new")

        assert.are.equal(1, w.sync().sent)
        assert.are.same({ ["tool.py"] = "code", ["New.md"] = "new" }, online(w))
    end)

    it("sends an edited note again when GitHub has it no more", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        push(w, { ["Other.md"] = "other" })
        edit(w, "Plan.md", "mine")

        assert.are.same(report({ sent = 1 }), w.sync())
        assert.are.same({ ["Plan.md"] = "mine", ["Other.md"] = "other" }, online(w))
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
    end)

    it("downloads what others changed after it sent its own", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        push(w, { ["Plan.md"] = "v1", ["Other.md"] = "theirs", ["Fresh.md"] = "fresh" })
        edit(w, "Plan.md", "mine")

        assert.are.same(report({ sent = 1, downloaded = 2 }), w.sync())
        assert.are.equal("theirs", w.read(NOTES .. "/Other.md"))
        assert.are.equal("fresh", w.read(NOTES .. "/Fresh.md"))
    end)

    it("leaves a note changed on both sides alone and downloads the rest", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        push(w, { ["Plan.md"] = "theirs", ["Other.md"] = "newer" })
        edit(w, "Plan.md", "mine")

        assert.are.same(report({ unsent = { { path = "Plan.md", reason = "conflict" } }, downloaded = 1 }), w.sync())

        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
        assert.are.equal(gitSha("v1"), w.manifest().files["Plan.md"])
        assert.are.same({ ["Plan.md"] = change("edited") }, w.changes)
        assert.are.same({ "tree", "merge", "blob" }, names(w))
    end)

    it("never replaces an unsent note even without a manifest", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        w.drop(MANIFEST)
        push(w, { ["Plan.md"] = "theirs", ["Other.md"] = "other" })
        edit(w, "Plan.md", "mine")

        for _ = 1, 2 do
            assert.are.same({ { path = "Plan.md", reason = "conflict" } }, w.sync().unsent)
            assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
            assert.is_nil(w.manifest().files["Plan.md"])
            assert.are.equal("edited", w.changes["Plan.md"].kind)
        end
    end)

    it("never replaces an unsent note under its name in another letter case", function()
        local w = worldWith({ ["Other.md"] = "other" }, { caseless = true })
        push(w, { ["plan.md"] = "theirs", ["Other.md"] = "other" })
        edit(w, "Plan.md", "mine")

        assert.are.same(report({ unsent = { { path = "Plan.md", reason = "conflict" } } }), w.sync())
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
        assert.are.same({ "tree" }, names(w))
    end)

    it("never moves an unsent note to a new path of the same text", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        push(w, { ["Moved.md"] = "v1" })
        edit(w, "Plan.md", "mine", { kind = "edited" })
        w.token, w.reason = nil, "missing"

        assert.are.equal(1, w.sync().downloaded)
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
        assert.are.equal("v1", w.read(NOTES .. "/Moved.md"))
    end)

    it("lets go of a change that changed nothing", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Old.md"] = "old" })
        w.changes["Plan.md"], w.changes["Old.md"] = change("edited"), change("deleted")

        assert.are.same(report(), w.sync())
        assert.are.same({}, w.changes)
        assert.are.same({ "tree" }, names(w))
        assert.are.equal("old", w.read(NOTES .. "/Old.md"))
    end)

    it("takes an empty or missing note from GitHub instead of sending it", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Gone.md"] = "gone" })
        edit(w, "Plan.md", "")
        w.drop(NOTES .. "/Gone.md")
        w.changes["Gone.md"] = change("edited")

        assert.are.same(report({ downloaded = 2 }), w.sync())
        assert.are.same({}, w.changes)
        assert.are.equal("v1", w.read(NOTES .. "/Plan.md"))
        assert.are.equal("gone", w.read(NOTES .. "/Gone.md"))
    end)

    it("accepts the same text written on both sides", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        push(w, { ["Plan.md"] = "same" })
        edit(w, "Plan.md", "same")

        assert.are.same(report(), w.sync())
        assert.are.same({}, w.changes)
        assert.are.equal(gitSha("same"), w.manifest().files["Plan.md"])
        assert.are.same({ "tree" }, names(w))
    end)

    it("deletes a note on GitHub", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        erase(w, "Plan.md")
        w.put(CACHE .. "/Plan.md", "copy")

        assert.are.same(report({ sent = 1 }), w.sync())
        assert.is_nil(w.read(CACHE .. "/Plan.md"))
        assert.are.same({ "delete", "artengin/notes", "main", "Plan.md", gitSha("v1"), "TOKEN" }, w.github.calls[2])
        assert.are.same({ ["Other.md"] = "other" }, online(w))
        assert.are.same({ ["Other.md"] = gitSha("other") }, w.manifest().files)
        assert.are.same({}, w.changes)
        assert.is_nil(w.read(NOTES .. "/Plan.md"))
    end)

    it("downloads a deleted note again when GitHub has a newer version", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        push(w, { ["Plan.md"] = "theirs" })
        erase(w, "Plan.md")

        assert.are.same(report({ kept = { "Plan.md" }, downloaded = 1 }), w.sync())
        assert.are.same({}, w.changes)
        assert.are.equal("theirs", w.read(NOTES .. "/Plan.md"))
    end)

    it("deletes a note later when GitHub refused it", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        erase(w, "Plan.md")
        w.github.refusals["Plan.md"] = { kind = "refused", detail = "Try later" }

        assert.are.equal(1, #w.sync().unsent)
        assert.are.equal(gitSha("v1"), w.manifest().files["Plan.md"])

        w.github.refusals = {}
        assert.are.equal(1, w.sync().sent)
        assert.are.same({ ["Other.md"] = "other" }, online(w))
    end)

    it("saves the text accepted from GitHub before it stops at the next note", function()
        local w = worldWith({ ["A.md"] = "a", ["B.md"] = "b" })
        push(w, { ["A.md"] = "same", ["B.md"] = "b" })
        edit(w, "A.md", "same")
        edit(w, "B.md", "mine")
        w.github.refusals["B.md"] = { kind = "network" }

        assert.are.equal("network", w.sync().stop.kind)
        assert.are.equal(gitSha("same"), w.manifest().files["A.md"])
        assert.is_nil(w.changes["A.md"])
    end)

    it("forgets a note deleted on both sides", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        push(w, { ["Other.md"] = "other" })
        erase(w, "Plan.md")

        w.put(CACHE .. "/Plan.md", "copy")

        assert.are.same(report({ deleted = 1 }), w.sync())
        assert.are.same({}, w.changes)
        assert.are.same({ ["Other.md"] = gitSha("other") }, w.manifest().files)
        assert.is_nil(w.read(CACHE .. "/Plan.md"))
    end)

    it("has deleted the last note before it finds nothing to download", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        erase(w, "Plan.md")

        assert.are.same(report({ sent = 1, stop = { kind = "nothing" } }), w.sync())
        assert.are.same({}, w.changes)
        assert.are.same({}, w.manifest().files)
    end)

    it("sends nothing without a token and downloads the rest", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Old.md"] = "old", ["Other.md"] = "other" })
        push(w, { ["Plan.md"] = "v1", ["Old.md"] = "old", ["Other.md"] = "newer" })
        edit(w, "Plan.md", "mine")
        erase(w, "Old.md")
        w.token, w.reason = nil, "missing"

        assert.are.same(
            report({
                anonymous = true,
                downloaded = 1,
                unsent = { { path = "Old.md", reason = "token" }, { path = "Plan.md", reason = "token" } },
            }),
            w.sync()
        )
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
        assert.is_nil(w.read(NOTES .. "/Old.md"))
        assert.are.same({ ["Plan.md"] = change("edited"), ["Old.md"] = change("deleted") }, w.changes)
        assert.are.same({}, w.sending)
    end)

    it("asks GitHub once when the token cannot write and still downloads", function()
        local w = worldWith({ ["A.md"] = "a", ["B.md"] = "b", ["Other.md"] = "other" })
        push(w, { ["A.md"] = "a", ["B.md"] = "b", ["Other.md"] = "newer" })
        edit(w, "A.md", "mine a")
        edit(w, "B.md", "mine b")
        w.github.refusals["A.md"] = { kind = "denied", detail = "No access" }

        assert.are.same(
            report({
                downloaded = 1,
                unsent = {
                    { path = "A.md", reason = "denied", detail = "No access" },
                    { path = "B.md", reason = "denied", detail = "No access" },
                },
            }),
            w.sync()
        )
        assert.are.same({ "tree", "put", "blob" }, names(w))
        assert.are.equal("mine a", w.read(NOTES .. "/A.md"))
        assert.are.equal("edited", w.changes["A.md"].kind)
        assert.are.equal("edited", w.changes["B.md"].kind)
    end)

    it("counts a note GitHub refused among the changes it has tried to send", function()
        local w = worldWith({ ["A.md"] = "a", ["B.md"] = "b" })
        edit(w, "A.md", "mine a")
        edit(w, "B.md", "mine b")
        w.github.refusals["A.md"] = { kind = "refused" }

        w.sync()

        assert.are.same({ { 1, 2 }, { 2, 2 } }, w.sending)
    end)

    it("goes on after GitHub refused one note", function()
        local w = worldWith({ ["A.md"] = "a", ["B.md"] = "b" })
        edit(w, "A.md", "mine a")
        edit(w, "B.md", "mine b")
        w.github.refusals["A.md"] = { kind = "refused", detail = "Try later" }

        assert.are.same(
            report({ sent = 1, unsent = { { path = "A.md", reason = "refused", detail = "Try later" } } }),
            w.sync()
        )
        assert.are.equal("mine a", w.read(NOTES .. "/A.md"))
        assert.are.equal(gitSha("a"), w.manifest().files["A.md"])
        assert.are.same({ ["A.md"] = change("edited", { sent = gitSha("mine a") }) }, w.changes)

        w.github.refusals = {}
        assert.are.equal(1, w.sync().sent)
        assert.are.same({ ["A.md"] = "mine a", ["B.md"] = "mine b" }, online(w))
    end)

    it("stops at any other error and keeps what it has sent", function()
        for _, kind in ipairs({ "auth", "network", "timeout", "rate_limit", "moved" }) do
            local w = worldWith({ ["A.md"] = "a", ["B.md"] = "b", ["C.md"] = "c", ["Other.md"] = "other" })
            push(w, { ["A.md"] = "a", ["B.md"] = "b", ["C.md"] = "c", ["Other.md"] = "newer" })
            for _, path in ipairs({ "A.md", "B.md", "C.md" }) do
                edit(w, path, "mine " .. path)
            end
            w.github.refusals["B.md"] = { kind = kind }

            assert.are.same(
                report({
                    sent = 1,
                    stop = { kind = kind },
                    unsent = { { path = "B.md", reason = "stopped" }, { path = "C.md", reason = "stopped" } },
                }),
                w.sync(),
                kind
            )
            assert.are.same({ "tree", "put", "put" }, names(w), kind)
            assert.are.equal(gitSha("mine A.md"), w.manifest().files["A.md"], kind)
            assert.is_nil(w.changes["A.md"], kind)
            assert.are.equal("edited", w.changes["B.md"].kind, kind)
            assert.are.same(change("edited"), w.changes["C.md"], kind)
            assert.is_nil(w.commit, kind)
        end
    end)

    it("remembers the text GitHub took however many times the next one fails", function()
        for _, kind in ipairs({ "timeout", "network", "refused" }) do
            local w = worldWith({ ["Plan.md"] = "v1" })
            edit(w, "Plan.md", "mine")
            w.lostAnswer = true
            w.sync()
            w.lostAnswer = nil
            w.put(NOTES .. "/Plan.md", "mine again")
            w.github.refusals["Plan.md"] = { kind = kind }
            w.sync()
            w.github.refusals = {}

            assert.are.same(report({ sent = 1 }), w.sync(), kind)
            assert.are.same({ ["Plan.md"] = "mine again" }, online(w), kind)
        end
    end)

    it("sends nothing until the text GitHub took is saved in the manifest", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        edit(w, "Plan.md", "mine")
        w.lostAnswer = true
        w.sync()
        w.lostAnswer, w.github.calls = nil, {}
        w.put(NOTES .. "/Plan.md", "mine again")
        w.refuse("writeFile", "No space left on device", function(path)
            return path == MANIFEST
        end)

        assert.are.equal("manifest", w.sync().stop.kind)
        assert.are.same({ "tree" }, names(w))
        assert.are.equal(gitSha("mine"), w.changes["Plan.md"].sent)
    end)

    it("keeps the change when the manifest cannot be saved", function()
        for _, deleted in ipairs({ false, true }) do
            local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
            edit(w, "Plan.md", "mine")
            if deleted then
                erase(w, "Plan.md")
            end
            w.refuse("writeFile", "No space left on device", function(path)
                return path == MANIFEST
            end)

            assert.are.equal("manifest", w.sync().stop.kind)
            assert.is_not_nil(w.changes["Plan.md"])
        end
    end)

    it("never replaces a Git LFS pointer with a note", function()
        local w = worldWith({ ["Other.md"] = "other" })
        push(w, { ["Plan.md"] = LFS_POINTER, ["Other.md"] = "other" })
        w.sync()
        edit(w, "Plan.md", "mine")

        assert.are.same({ { path = "Plan.md", reason = "conflict" } }, w.sync().unsent)
        assert.are.equal(LFS_POINTER, online(w)["Plan.md"])
        assert.are.same({}, w.questions)
    end)

    it("lets go of a restored note that is a Git LFS pointer on GitHub", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        push(w, { ["Plan.md"] = LFS_POINTER })
        edit(w, "Plan.md", "mine", { kind = "restore" })

        w.sync()

        assert.are.same({}, w.changes)
    end)

    it("does not send a note next to a skipped file with its name in another letter case", function()
        local w = worldWith({ ["Other.md"] = "other" })
        local link = w.entry("plan.md", "target")
        link.mode = "120000"
        w.tree({ link, w.entry("Other.md", "other") })
        edit(w, "Plan.md", "mine")

        assert.are.same({ { path = "Plan.md", reason = "conflict" } }, w.sync().unsent)
        assert.are.same({ "tree" }, names(w))
        assert.are.same({}, w.questions)
    end)

    it("keeps a note it cannot read for the next time", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        edit(w, "Plan.md", "mine")
        local open, readFile = w.fs.open, w.fs.readFile
        w.fs.open = function(path, mode)
            local handle
            if path ~= NOTES .. "/Plan.md" then
                handle = open(path, mode)
            end
            return handle
        end
        w.fs.readFile = function(path)
            local text
            if path ~= NOTES .. "/Plan.md" then
                text = readFile(path)
            end
            return text
        end

        assert.are.same(report({ unsent = { { path = "Plan.md", reason = "refused" } } }), w.sync())
        assert.are.equal("mine", w.files[NOTES .. "/Plan.md"])
        assert.are.equal("edited", w.changes["Plan.md"].kind)
    end)

    it("names a restored note it cannot remove", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        push(w, { ["Other.md"] = "other" })
        edit(w, "Plan.md", "mine", { kind = "restore" })
        w.refuse("remove", "Permission denied", function(path)
            return path == NOTES .. "/Plan.md"
        end)

        assert.are.same(report({ undeleted = { "Plan.md" } }), w.sync())
        assert.are.equal("restore", w.changes["Plan.md"].kind)
    end)

    it("names the changes left on the reader when it stops before the first one", function()
        for _, stop in ipairs({ { kind = "empty" }, { kind = "not_found" } }) do
            local w = worldWith({ ["Plan.md"] = "v1", ["Back.md"] = "back" })
            edit(w, "Plan.md", "mine")
            edit(w, "Back.md", "mine", { kind = "restore" })
            w.github.result, w.github.err = nil, stop

            assert.are.same({
                anonymous = false,
                stop = stop,
                unsent = { { path = "Plan.md", reason = "stopped" } },
            }, w.sync())
        end
    end)

    it("removes the folder of the last note deleted in it", function()
        local w = worldWith({ ["Work/Old/Plan.md"] = "v1", ["Other.md"] = "other" })
        erase(w, "Work/Old/Plan.md")

        assert.are.same(report({ sent = 1 }), w.sync())
        assert.is_nil(w.fs.mode(NOTES .. "/Work"))
        assert.are.equal("directory", w.fs.mode(NOTES))
    end)

    it("stops sending on a tap", function()
        local w = worldWith({ ["A.md"] = "a", ["B.md"] = "b" })
        edit(w, "A.md", "mine a")
        edit(w, "B.md", "mine b")
        w.cancelSendingAt = 2

        assert.are.same(
            report({
                sent = 1,
                stop = { kind = "cancelled" },
                unsent = { { path = "B.md", reason = "stopped" } },
            }),
            w.sync()
        )
        assert.are.same({ { 1, 2 }, { 2, 2 } }, w.sending)
        assert.are.same({ ["A.md"] = "mine a", ["B.md"] = "b" }, online(w))
    end)

    it("replaces a restored note with the version of GitHub", function()
        for _, theirs in ipairs({ "v1", "theirs" }) do
            local w = worldWith({ ["Plan.md"] = "v1" })
            push(w, { ["Plan.md"] = theirs })
            edit(w, "Plan.md", "mine", { kind = "restore" })

            assert.are.same(report({ downloaded = 1 }), w.sync(), theirs)
            assert.are.equal(theirs, w.read(NOTES .. "/Plan.md"), theirs)
            assert.are.same({}, w.changes, theirs)
            assert.are.equal(gitSha(theirs), w.manifest().files["Plan.md"], theirs)
        end
    end)

    it("keeps a restored note until its version is downloaded", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        edit(w, "Plan.md", "mine", { kind = "restore" })
        w.github.errors[gitSha("v1")] = { kind = "http", status = 502 }

        assert.are.same({ "Plan.md" }, w.sync().failed)
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
        assert.are.equal("restore", w.changes["Plan.md"].kind)
        assert.are.equal(gitSha("v1"), w.manifest().files["Plan.md"])

        w.github.errors = {}
        assert.are.equal(1, w.sync().downloaded)
        assert.are.equal("v1", w.read(NOTES .. "/Plan.md"))
        assert.are.same({}, w.changes)
    end)

    it("removes a restored note GitHub has no more", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        push(w, { ["Other.md"] = "other" })
        edit(w, "Plan.md", "mine", { kind = "restore" })

        assert.are.same(report({ deleted = 1 }), w.sync())
        assert.is_nil(w.read(NOTES .. "/Plan.md"))
        assert.are.same({}, w.changes)
        assert.are.same({ ["Other.md"] = gitSha("other") }, w.manifest().files)
    end)

    it("brings a note deleted on the reader back from GitHub without a token", function()
        local w = worldWith({ ["Work/Plan.md"] = "v1", ["Other.md"] = "other" })
        w.token, w.reason = nil, "missing"
        erase(w, "Work/Plan.md", { kind = "restore" })

        assert.are.same(report({ anonymous = true, downloaded = 1 }), w.sync())
        assert.are.equal("v1", w.read(NOTES .. "/Work/Plan.md"))
        assert.are.same({}, w.changes)
        assert.are.same({ "tree", "raw" }, names(w))
    end)

    it("lets go of a note deleted on the reader and restored when GitHub has it no more", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        push(w, { ["Other.md"] = "other" })
        erase(w, "Plan.md", { kind = "restore" })

        w.sync()

        assert.is_nil(w.read(NOTES .. "/Plan.md"))
        assert.are.same({}, w.changes)
        assert.are.same({ ["Other.md"] = gitSha("other") }, w.manifest().files)
    end)

    it("removes a restored note GitHub never had without a token", function()
        local w = worldWith({ ["Other.md"] = "other" })
        w.token, w.reason = nil, "missing"
        edit(w, "Work/New.md", "mine", { kind = "restore" })

        assert.are.same(report({ anonymous = true, deleted = 1 }), w.sync())
        assert.is_nil(w.read(NOTES .. "/Work/New.md"))
        assert.is_nil(w.fs.mode(NOTES .. "/Work"))
        assert.are.same({}, w.changes)
    end)

    it("takes the note of GitHub under a name in another letter case for a restored one", function()
        for _, caseless in ipairs({ false, true }) do
            local w = worldWith({ ["Plan.md"] = "v1" }, { caseless = caseless })
            push(w, { ["plan.md"] = "theirs" })
            edit(w, "Plan.md", "mine", { kind = "restore" })

            w.sync()

            assert.are.equal("theirs", w.read(NOTES .. "/plan.md"), tostring(caseless))
            assert.are.same({}, w.changes, tostring(caseless))
            assert.are.same({ ["plan.md"] = gitSha("theirs") }, w.manifest().files, tostring(caseless))
            assert.are.same(summary({ anonymous = false }), w.sync(), tostring(caseless))
        end
    end)

    it("does not name a note that has nothing to send", function()
        local w = worldWith({ ["Plan.md"] = "v1", ["Sent.md"] = "v1", ["Gone.md"] = "v1", ["Mine.md"] = "v1" })
        w.online = false
        edit(w, "Empty.md", "")
        edit(w, "Lost.md", "lost")
        w.drop(NOTES .. "/Lost.md")
        edit(w, "Plan.md", "v1")
        edit(w, "Sent.md", "v1", { sent = gitSha("sent") })
        edit(w, "Mine.md", "mine")
        edit(w, "New.md", "new")
        erase(w, "Gone.md")

        assert.are.same({
            { path = "Gone.md", reason = "stopped" },
            { path = "Mine.md", reason = "stopped" },
            { path = "New.md", reason = "stopped" },
            { path = "Sent.md", reason = "stopped" },
        }, w.sync().unsent)
    end)

    it("names the same changes as the list of unsent changes", function()
        local w = worldWith({ ["Emptied.md"] = "v1", ["Lost.md"] = "v1", ["Back.md"] = "v1", ["Gone.md"] = "v1" })
        w.online = false
        edit(w, "Emptied.md", "")
        edit(w, "Lost.md", "mine")
        w.drop(NOTES .. "/Lost.md")
        erase(w, "Back.md")
        w.put(NOTES .. "/Back.md", "back")
        erase(w, "Gone.md")

        assert.are.same({ { path = "Gone.md", reason = "stopped" } }, w.sync().unsent)

        w.drop(MANIFEST)
        assert.are.same({ { path = "Gone.md", reason = "stopped" } }, w.sync().unsent)
    end)

    it("names a new note when the folder of the repository is out of reach", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        w.online = false
        edit(w, "New.md", "new")

        assert.are.same({ { path = "New.md", reason = "stopped" } }, w.sync({ notesDir = "/missing" }).unsent)
    end)

    it("says nothing of unsent changes when every note opened in the editor was left as it was", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        w.online = false
        edit(w, "Plan.md", "v1")

        assert.is_nil(w.sync().unsent)
    end)

    it("sends nothing from the files of another repository", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        w.saveManifest({ ["Plan.md"] = gitSha("v1") }, { repo = "artengin/other" })
        edit(w, "Plan.md", "mine")

        local result = w.sync()

        assert.is_nil(result.sent)
        assert.are.same({ { path = "Plan.md", reason = "stopped" } }, result.unsent)
        assert.are.same({ "tree" }, names(w))
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
        assert.are.equal("edited", w.changes["Plan.md"].kind)
    end)

    it("sends under the new name of a renamed repository", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        w.github.result.renamed = "team/ideas"
        edit(w, "Plan.md", "mine")

        local result = w.sync()

        assert.are.equal(1, result.sent)
        assert.are.equal("team/ideas", result.renamed)
        assert.are.equal("team/ideas", w.github.calls[2][2])
        assert.are.equal("team/ideas", w.github.calls[3][2])
        assert.are.same({}, w.confirms)
    end)

    it("asks for the branch when GitHub does not name the commit", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        edit(w, "Plan.md", "mine")
        local put = w.github.put
        w.github.put = function(...)
            put(...)
            return {}
        end

        assert.are.equal(1, w.sync().sent)
        assert.are.equal("main", w.github.calls[3][3])
    end)

    it("remembers the commit only after a whole synchronization", function()
        local w = worldWith({ ["Plan.md"] = "v1" })
        push(w, { ["Plan.md"] = "v1", ["New.md"] = "new" })
        w.cancelAt = 1
        w.sync()
        assert.is_nil(w.commit)

        w.cancelAt = nil
        w.sync()
        assert.are.equal(hash("theirs"), w.commit)
    end)

    local COPY = "Plan (device 2026-12-22).md"

    local function conflicting(answer, theirs)
        local w = worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" })
        push(w, theirs or { ["Plan.md"] = "theirs", ["Other.md"] = "other" })
        edit(w, "Plan.md", "mine")
        w.answers["Plan.md"] = answer
        return w
    end

    it("sends the text of the reader over the version of GitHub when it is chosen", function()
        local w = conflicting("mine")

        assert.are.same(report({ sent = 1 }), w.sync())

        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.same(
            { "put", "artengin/notes", "main", "Plan.md", "mine", gitSha("theirs"), "TOKEN" },
            w.github.calls[3]
        )
        assert.are.same({ ["Plan.md"] = "mine", ["Other.md"] = "other" }, online(w))
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
        assert.are.equal(gitSha("mine"), w.manifest().files["Plan.md"])
        assert.are.same({}, w.changes)
        assert.are.same({ { 1, 1 }, { 1, 1 } }, w.sending)
    end)

    it("remembers the choice of the text of the reader until GitHub changes again", function()
        local w = conflicting("mine")
        w.github.refusals["Plan.md"] = { kind = "network" }
        assert.are.equal("network", w.sync().stop.kind)

        w.github.refusals, w.answers = {}, {}
        assert.are.equal(1, w.sync().sent)
        assert.are.same({ "Plan.md" }, w.questions)

        w = conflicting("mine")
        w.github.refusals["Plan.md"] = { kind = "network" }
        w.sync()
        push(w, { ["Plan.md"] = "theirs again", ["Other.md"] = "other" })
        w.github.refusals, w.answers = {}, {}
        assert.are.same({ { path = "Plan.md", reason = "conflict" } }, w.sync().unsent)
        assert.are.same({ "Plan.md", "Plan.md" }, w.questions)
        assert.are.equal("theirs again", online(w)["Plan.md"])
    end)

    it("takes the version of GitHub when it is chosen", function()
        local w = conflicting("theirs")

        assert.are.same(report({ downloaded = 1 }), w.sync())

        assert.are.equal("theirs", w.read(NOTES .. "/Plan.md"))
        assert.are.equal(gitSha("theirs"), w.manifest().files["Plan.md"])
        assert.are.same({}, w.changes)
        assert.are.same({ "tree", "merge", "blob" }, names(w))
    end)

    it("does not ask again when the chosen version of GitHub was not downloaded", function()
        local w = conflicting("theirs")
        w.github.errors[gitSha("theirs")] = { kind = "network" }
        assert.are.equal("network", w.sync().stop.kind)
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))

        w.github.errors = {}
        assert.are.equal(1, w.sync().downloaded)
        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.equal("theirs", w.read(NOTES .. "/Plan.md"))
        assert.are.same({}, w.changes)
    end)

    it("keeps both versions: the text of the reader goes into a copy next to the note", function()
        local w = worldWith({ ["Work/Plan.md"] = "v1" })
        push(w, { ["Work/Plan.md"] = "theirs" })
        edit(w, "Work/Plan.md", "mine")
        w.answers["Work/Plan.md"] = "both"
        local copy = "Work/" .. COPY

        assert.are.same(report({ sent = 1, downloaded = 1 }), w.sync())

        assert.are.equal("theirs", w.read(NOTES .. "/Work/Plan.md"))
        assert.are.equal("mine", w.read(NOTES .. "/" .. copy))
        assertOrder(w.events, "write " .. NOTES .. "/" .. copy, "flush disk", "mark " .. copy .. " edited")
        assert.are.same({ ["Work/Plan.md"] = "theirs", [copy] = "mine" }, online(w))
        assert.are.same({ ["Work/Plan.md"] = gitSha("theirs"), [copy] = gitSha("mine") }, w.manifest().files)
        assert.are.same({}, w.changes)
    end)

    it("gives the copy a name that is free both on the reader and on GitHub", function()
        local w = conflicting("both", {
            ["Plan.md"] = "theirs",
            ["Other.md"] = "other",
            ["plan (Device 2026-12-22).md"] = "taken",
        })
        w.put(NOTES .. "/Plan (device 2026-12-22 2).md", "taken")

        assert.are.equal(1, w.sync().sent)
        assert.are.equal("mine", online(w)["Plan (device 2026-12-22 3).md"])
        assert.are.equal("taken", online(w)["plan (Device 2026-12-22).md"])
        assert.are.equal("taken", w.read(NOTES .. "/Plan (device 2026-12-22 2).md"))
    end)

    it("keeps the copy for the next time when GitHub does not take it", function()
        local w = conflicting("both")
        w.github.refusals[COPY] = { kind = "denied", detail = "No access" }

        assert.are.same(
            report({ downloaded = 1, unsent = { { path = COPY, reason = "denied", detail = "No access" } } }),
            w.sync()
        )
        assert.are.equal("theirs", w.read(NOTES .. "/Plan.md"))
        assert.are.equal("mine", w.read(NOTES .. "/" .. COPY))

        w.github.refusals = {}
        assert.are.equal(1, w.sync().sent)
        assert.are.equal("mine", online(w)[COPY])
        assert.are.same({ "Plan.md" }, w.questions)
    end)

    it("stops and leaves the note alone when the copy cannot be written", function()
        local w = conflicting("both")
        w.refuse("writeFile", "No space left on device", function(path)
            return path == NOTES .. "/" .. COPY
        end)

        local result = w.sync()

        assert.are.same({ kind = "file", detail = "No space left on device" }, result.stop)
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
        assert.are.same({ ["Plan.md"] = change("edited") }, w.changes)
        assert.is_nil(w.read(NOTES .. "/" .. COPY))
    end)

    it("asks about a new note whose name is taken on GitHub by another text", function()
        for answer, texts in pairs({
            mine = { ["New.md"] = "mine" },
            theirs = { ["New.md"] = "theirs" },
            both = { ["New.md"] = "theirs", ["New (device 2026-12-22).md"] = "mine" },
        }) do
            local w = worldWith({})
            push(w, { ["New.md"] = "theirs" })
            w.drop(MANIFEST)
            edit(w, "New.md", "mine")
            w.answers["New.md"] = answer

            assert.is_nil(w.sync().stop, answer)
            assert.are.same(texts, online(w), answer)
            for path, content in pairs(texts) do
                assert.are.equal(content, w.read(NOTES .. "/" .. path), answer)
            end
            assert.are.same({}, w.changes, answer)
        end
    end)

    it("asks after it has sent the other changes", function()
        local w = worldWith({ ["A.md"] = "a", ["B.md"] = "b" })
        push(w, { ["A.md"] = "theirs", ["B.md"] = "b" })
        edit(w, "A.md", "mine a")
        edit(w, "B.md", "mine b")
        w.answers["A.md"] = "mine"

        assert.are.equal(2, w.sync().sent)
        assertOrder(w.events, "put B.md", "choose A.md", "put A.md")
        assert.are.same({ { 1, 1 }, { 2, 2 }, { 2, 2 } }, w.sending)
    end)

    local OLD, MINE, THEIRS, MERGED = "a\nb\nc", "a\nb\nmine", "theirs\nb\nc", "theirs\nb\nmine"

    local function mergeable()
        local w = worldWith({ ["Plan.md"] = OLD, ["Other.md"] = "other" })
        push(w, { ["Plan.md"] = THEIRS, ["Other.md"] = "other" })
        edit(w, "Plan.md", MINE)
        return w
    end

    local function anonymous(w)
        w.token, w.reason = nil, "missing"
        return w
    end

    it("keeps the text of the reader without a token until GitHub changes the note again", function()
        local w = anonymous(conflicting("keep", { ["Plan.md"] = "theirs", ["Other.md"] = "newer" }))
        local kept = report({ anonymous = true, unsent = { { path = "Plan.md", reason = "kept" } } })

        local first = w.sync()

        kept.downloaded = 1
        assert.are.same(kept, first)
        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.same({ false }, w.offered)
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
        assert.are.equal("newer", w.read(NOTES .. "/Other.md"))
        assert.are.equal(gitSha("v1"), w.manifest().files["Plan.md"])
        assert.are.same({ ["Plan.md"] = change("edited", { seen = gitSha("theirs") }) }, w.changes)
        assert.are.same({ "tree", "raw" }, names(w))

        w.answers = {}
        kept.downloaded = 0
        assert.are.same(kept, w.sync())
        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
    end)

    local DENIED = { kind = "denied", detail = "No access" }

    local function readOnly(w)
        w.github.mergeError = DENIED
        w.github.refusals = setmetatable({}, {
            __index = function()
                return DENIED
            end,
        })
        return w
    end

    local function writable(w)
        w.token, w.reason = "TOKEN", nil
        w.github.mergeError, w.github.refusals = nil, {}
        return w
    end

    local function reedit(w, path, content)
        w.put(NOTES .. "/" .. path, content)
        w.changes[path] = Changes.edited(w.changes[path], "c9")
    end

    it("takes the version of GitHub without a token when it is chosen", function()
        local w = anonymous(conflicting("theirs", { ["Plan.md"] = "theirs", ["Other.md"] = "newer" }))

        assert.are.same(report({ anonymous = true, downloaded = 2 }), w.sync())

        assert.are.same({ false }, w.offered)
        assert.are.equal("theirs", w.read(NOTES .. "/Plan.md"))
        assert.are.equal(gitSha("theirs"), w.manifest().files["Plan.md"])
        assert.are.same({}, w.changes)
    end)

    it("keeps both versions without a token and leaves the copy on the reader", function()
        local w = anonymous(conflicting("both", { ["Plan.md"] = "theirs", ["Other.md"] = "newer" }))

        assert.are.same(
            report({ anonymous = true, downloaded = 2, unsent = { { path = COPY, reason = "token" } } }),
            w.sync()
        )

        assert.are.same({ false }, w.offered)
        assert.are.equal("theirs", w.read(NOTES .. "/Plan.md"))
        assert.are.equal("mine", w.read(NOTES .. "/" .. COPY))
        assert.are.same({ [COPY] = change("edited") }, w.changes)
        assert.are.same({ ["Plan.md"] = "theirs", ["Other.md"] = "newer" }, online(w))

        assert.are.same(report({ anonymous = true, unsent = { { path = COPY, reason = "token" } } }), w.sync())
        assert.are.same({ "Plan.md" }, w.questions)
    end)

    it("asks again at the next synchronization when the answer without a token is put off", function()
        local w = anonymous(conflicting(nil, { ["Plan.md"] = "theirs", ["Other.md"] = "newer" }))
        local later = report({ anonymous = true, unsent = { { path = "Plan.md", reason = "conflict" } } })

        later.downloaded = 1
        assert.are.same(later, w.sync())
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
        assert.are.same({ ["Plan.md"] = change("edited") }, w.changes)

        later.downloaded = 0
        assert.are.same(later, w.sync())
        assert.are.same({ "Plan.md", "Plan.md" }, w.questions)
        assert.are.same({ false, false }, w.offered)
    end)

    it("asks again when GitHub has changed the kept note once more and remembers the new answer", function()
        local w = anonymous(conflicting("keep"))
        w.sync()

        push(w, { ["Plan.md"] = "theirs again", ["Other.md"] = "other" })
        assert.are.same({ { path = "Plan.md", reason = "kept" } }, w.sync().unsent)
        assert.are.same({ "Plan.md", "Plan.md" }, w.questions)
        assert.are.same({ ["Plan.md"] = change("edited", { seen = gitSha("theirs again") }) }, w.changes)

        w.sync()
        assert.are.same({ "Plan.md", "Plan.md" }, w.questions)
        assert.are.equal("mine", w.read(NOTES .. "/Plan.md"))
    end)

    it("remembers the kept version when the note is edited again", function()
        local w = anonymous(conflicting("keep"))
        w.sync()
        reedit(w, "Plan.md", "mine again")

        assert.are.same({ { path = "Plan.md", reason = "kept" } }, w.sync().unsent)
        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.equal("mine again", w.read(NOTES .. "/Plan.md"))
    end)

    it("merges a kept note once a token that can write is set", function()
        local w = anonymous(mergeable())
        w.answers["Plan.md"] = "keep"
        w.sync()

        writable(w)
        assert.are.same(report({ sent = 1, downloaded = 1 }), w.sync())
        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.equal(MERGED, w.read(NOTES .. "/Plan.md"))
        assert.are.same({}, w.changes)
    end)

    it("asks with the text of the reader to send once a kept note can be sent and cannot be merged", function()
        local w = anonymous(conflicting("keep"))
        w.sync()

        writable(w)
        w.answers["Plan.md"] = "mine"
        assert.are.same(report({ sent = 1 }), w.sync())
        assert.are.same({ false, true }, w.offered)
        assert.are.equal("mine", online(w)["Plan.md"])
        assert.are.same({}, w.changes)
    end)

    it("takes the version of GitHub when the change of a kept note is cancelled", function()
        local w = anonymous(conflicting("keep"))
        w.sync()
        w.changes["Plan.md"] = Changes.restored(w.changes["Plan.md"])

        assert.are.same(report({ anonymous = true, downloaded = 1 }), w.sync())
        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.equal("theirs", w.read(NOTES .. "/Plan.md"))
        assert.are.same({}, w.changes)
    end)

    it("downloads a kept note again when it is deleted on the reader", function()
        local w = anonymous(conflicting("keep"))
        w.sync()
        w.drop(NOTES .. "/Plan.md")
        w.changes["Plan.md"] = Changes.deleted(w.changes["Plan.md"], gitSha("v1"), "c9")

        assert.are.same(report({ anonymous = true, downloaded = 1, kept = { "Plan.md" } }), w.sync())
        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.equal("theirs", w.read(NOTES .. "/Plan.md"))
        assert.are.same({}, w.changes)
    end)

    local function several()
        local w = worldWith({ ["A.md"] = "a", ["B.md"] = "b", ["C.md"] = "c", ["D.md"] = "d" })
        push(w, { ["A.md"] = "theirs a", ["B.md"] = "theirs b", ["C.md"] = "theirs c", ["D.md"] = "theirs d" })
        for _, name in ipairs({ "A", "B", "C" }) do
            edit(w, name .. ".md", "mine", { sent = "lost" })
        end
        edit(w, "D.md", "mine", { sent = "lost", seen = gitSha("theirs d") })
        return w
    end

    it("puts off every other question of the run when one is put off and nothing can be sent", function()
        local w = anonymous(several())

        assert.are.same({
            { path = "A.md", reason = "conflict" },
            { path = "B.md", reason = "conflict" },
            { path = "C.md", reason = "conflict" },
            { path = "D.md", reason = "kept" },
        }, w.sync().unsent)
        assert.are.same({ "A.md" }, w.questions)

        w.answers["A.md"] = "theirs"
        w.sync()
        assert.are.same({ "A.md", "A.md", "B.md" }, w.questions)
    end)

    it("asks about the next note when a question was put off before the token turned out unable to write", function()
        local w = readOnly(worldWith({ ["B.md"] = "b" }))
        push(w, { ["A.md"] = "theirs a", ["B.md"] = "theirs b" })
        edit(w, "A.md", "mine")
        edit(w, "B.md", "mine")

        w.sync()

        assert.are.same({ "A.md", "B.md" }, w.questions)
        assert.are.same({ true, false }, w.offered)
    end)

    it("stops when the copy cannot be written and nothing can be sent", function()
        for name, w in pairs({ anonymous = anonymous(conflicting("both")), readOnly = readOnly(mergeable()) }) do
            w.answers["Plan.md"] = "both"
            w.refuse("writeFile", "No space left on device", function(path)
                return path == NOTES .. "/" .. COPY
            end)

            assert.are.same({ kind = "file", detail = "No space left on device" }, w.sync().stop, name)
            assert.are.equal("edited", w.changes["Plan.md"].kind, name)
        end
    end)

    it("asks about every note when the changes can be sent, whatever was put off or kept", function()
        local w = several()

        assert.are.equal(4, #w.sync().unsent)
        assert.are.same({ "A.md", "B.md", "C.md", "D.md" }, w.questions)
        assert.are.same({ true, true, true, true }, w.offered)
    end)

    it("asks without the text of the reader to send when the token cannot write", function()
        local w = readOnly(mergeable())
        local later = report({ unsent = { { path = "Plan.md", reason = "conflict" } } })
        assert.are.same(later, w.sync())
        assert.are.same({ false }, w.offered)
        assert.are.same({ "tree", "merge" }, names(w))
        assert.are.same({ ["Plan.md"] = change("edited") }, w.changes)

        w = readOnly(worldWith({ ["Plan.md"] = "v1", ["Other.md"] = "other" }))
        edit(w, "Plan.md", "mine")
        assert.are.same({ { path = "Plan.md", reason = "denied", detail = "No access" } }, w.sync().unsent)
        push(w, { ["Plan.md"] = "theirs", ["Other.md"] = "other" })
        w.history[BASE.commit] = { ["Plan.md"] = gitSha("v1") }
        assert.are.same(later, w.sync())
        assert.are.same({ false }, w.offered)

        w = readOnly(conflicting())
        edit(w, "Other.md", "mine")
        assert.are.same({
            { path = "Other.md", reason = "denied", detail = "No access" },
            { path = "Plan.md", reason = "conflict" },
        }, w.sync().unsent)
        assert.are.same({ false }, w.offered)
        assert.are.same({ "tree", "put" }, names(w))
    end)

    it("keeps the text of the reader with a token that cannot write until GitHub changes the note again", function()
        local w = readOnly(mergeable())
        w.answers["Plan.md"] = "keep"
        local kept = report({ unsent = { { path = "Plan.md", reason = "kept" } } })

        assert.are.same(kept, w.sync())
        assert.are.same(kept, w.sync())
        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.equal(MINE, w.read(NOTES .. "/Plan.md"))
    end)

    it("leaves the change as it was when the token cannot write", function()
        local w = readOnly(worldWith({ ["Plan.md"] = "v1" }))
        edit(w, "Plan.md", "mine", { sent = "lost", seen = "seen" })

        w.sync()

        assert.are.same({ ["Plan.md"] = change("edited", { sent = "lost", seen = "seen" }) }, w.changes)
    end)

    it("does not ask without a token about a name in another case or a Git LFS file", function()
        for _, prepare in ipairs({
            function(w)
                w.saveManifest({ ["Plan.md"] = gitSha(OLD) }, { lfs = { ["Plan.md"] = true } })
            end,
            function(w)
                push(w, { ["plan.md"] = THEIRS, ["Other.md"] = "other" })
            end,
        }) do
            local w = anonymous(mergeable())
            prepare(w)

            assert.are.same({ { path = "Plan.md", reason = "conflict" } }, w.sync().unsent)
            assert.are.same({}, w.questions)
            assert.are.same({ ["Plan.md"] = change("edited") }, w.changes)
        end
    end)

    it("asks without a token about a new note whose name is taken on GitHub", function()
        local reasons = { keep = "kept", later = "conflict", both = "token" }
        for answer, texts in pairs({
            theirs = { ["New.md"] = "theirs" },
            both = { ["New.md"] = "theirs", ["New (device 2026-12-22).md"] = "mine" },
            keep = { ["New.md"] = "mine" },
            later = { ["New.md"] = "mine" },
        }) do
            local w = anonymous(worldWith({}))
            push(w, { ["New.md"] = "theirs" })
            w.drop(MANIFEST)
            edit(w, "New.md", "mine")
            w.answers["New.md"] = answer ~= "later" and answer or nil

            local result = w.sync()

            assert.is_nil(result.stop, answer)
            assert.are.equal(reasons[answer], (result.unsent[1] or {}).reason, answer)
            assert.are.same({ false }, w.offered, answer)
            assert.are.same({ ["New.md"] = "theirs" }, online(w), answer)
            for path, content in pairs(texts) do
                assert.are.equal(content, w.read(NOTES .. "/" .. path), answer)
            end
        end
    end)

    it("asks once about a new note whose name is taken when the token turns out unable to write", function()
        local w = readOnly(worldWith({}))
        push(w, { ["New.md"] = "theirs" })
        w.drop(MANIFEST)
        edit(w, "New.md", "mine")
        w.answers["New.md"] = "mine"
        local denied = { { path = "New.md", reason = "denied", detail = "No access" } }

        assert.are.same(denied, w.sync().unsent)
        assert.are.same({ true }, w.offered)
        assert.are.same(denied, w.sync().unsent)
        assert.are.same({ "New.md" }, w.questions)
        assert.are.equal("mine", w.read(NOTES .. "/New.md"))
    end)

    it("loses neither text without a token whatever step the break hits", function()
        for _, answer in ipairs({ "theirs", "both" }) do
            local steps = breakEverywhere(function()
                return anonymous(conflicting(answer))
            end, function(w, step)
                w.losePower()
                local at = answer .. ", " .. step
                assert.is_nil(w.sync().stop, at)
                assert.are.equal("theirs", w.read(NOTES .. "/Plan.md"), at)
                local copies = 0
                for path, mark in pairs(w.changes) do
                    copies = copies + 1
                    assert.is_truthy(path:match("^Plan %(device"), at)
                    assert.are.equal("edited", mark.kind, at)
                    assert.are.equal("mine", w.read(NOTES .. "/" .. path), at)
                end
                assert.are.equal(answer == "both", copies > 0, at)
            end)
            assert.is_true(steps > 9)
        end
    end)

    it("loses neither text whatever step the break hits", function()
        for _, answer in ipairs({ "mine", "theirs", "both" }) do
            local steps = breakEverywhere(function()
                return conflicting(answer)
            end, function(w, step)
                w.losePower()
                local at = answer .. ", " .. step
                assert.is_nil(w.sync().stop, at)
                local note = answer == "mine" and "mine" or "theirs"
                assert.are.equal(note, w.read(NOTES .. "/Plan.md"), at)
                assert.are.equal(note, online(w)["Plan.md"], at)
                if answer == "both" then
                    local copies = 0
                    for path, content in pairs(online(w)) do
                        if path:match("^Plan %(device") then
                            copies = copies + 1
                            assert.are.equal("mine", content, at)
                            assert.are.equal("mine", w.read(NOTES .. "/" .. path), at)
                        end
                    end
                    assert.is_true(copies > 0, at)
                end
                assert.are.same({}, w.changes, at)
            end)
            assert.is_true(steps > 9)
        end
    end)

    it("merges a note changed on both sides and brings the merged text to the reader", function()
        local w = mergeable()
        for _, entry in ipairs(w.github.result.entries) do
            entry.mode = entry.path == "Plan.md" and "100755" or entry.mode
        end

        assert.are.same(report({ sent = 1, downloaded = 1 }), w.sync())

        assert.are.same({
            "merge",
            "artengin/notes",
            "main",
            "Plan.md",
            { text = MINE, base = gitSha(OLD), commit = BASE.commit, mode = "100755" },
            "TOKEN",
        }, w.github.calls[2])
        assert.are.same({ "tree", "artengin/notes", hash("commit 1"), "TOKEN" }, w.github.calls[3])
        assert.are.same({ ["Plan.md"] = MERGED, ["Other.md"] = "other" }, online(w))
        assert.are.equal(MERGED, w.read(NOTES .. "/Plan.md"))
        assert.are.equal(gitSha(MERGED), w.manifest().files["Plan.md"])
        assert.are.same({}, w.changes)
        assert.are.same({}, w.questions)
        assert.are.equal(hash("commit 1"), w.commit)
    end)

    it("remembers the sent text before it forgets the change", function()
        local w = mergeable()
        w.github.errors[gitSha(MERGED)] = { kind = "network" }

        assert.are.equal("network", w.sync().stop.kind)
        assert.are.equal(gitSha(MINE), w.manifest().files["Plan.md"])
        assert.are.same({}, w.changes)
        assertOrder(w.events, "merge Plan.md", "write " .. MANIFEST, "mark Plan.md none")

        w.github.errors = {}
        assert.are.equal(1, w.sync().downloaded)
        assert.are.equal(MERGED, w.read(NOTES .. "/Plan.md"))
    end)

    it("asks when the note was merged but the merged text never reached the reader", function()
        local w = mergeable()
        w.github.errors[gitSha(MERGED)] = { kind = "network" }
        assert.are.equal("network", w.sync().stop.kind)

        w.github.errors = {}
        edit(w, "Plan.md", "a\nagain\nmine")
        assert.are.same({ { path = "Plan.md", reason = "conflict" } }, w.sync().unsent)
        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.equal(MERGED, online(w)["Plan.md"])
        assert.are.equal("a\nagain\nmine", w.read(NOTES .. "/Plan.md"))
    end)

    it("asks instead of merging when an earlier sending may have reached GitHub", function()
        local w = worldWith({ ["Plan.md"] = OLD, ["Other.md"] = "other" })
        edit(w, "Plan.md", MINE)
        w.lostAnswer = true
        assert.are.equal("timeout", w.sync().stop.kind)

        w.lostAnswer = nil
        w.put(NOTES .. "/Plan.md", "a\nreader\nc")
        push(w, { ["Plan.md"] = "theirs\nb\nmine", ["Other.md"] = "other" })
        assert.are.same({ { path = "Plan.md", reason = "conflict" } }, w.sync().unsent)
        assert.are.same({ "Plan.md" }, w.questions)
        assert.are.same({ "tree", "put", "tree" }, names(w))
        assert.are.equal("theirs\nb\nmine", online(w)["Plan.md"])
        assert.are.equal("a\nreader\nc", w.read(NOTES .. "/Plan.md"))
    end)

    it("does not merge without a version the note was made from or under a name in another case", function()
        for _, prepare in ipairs({
            function(w)
                w.saveManifest({ ["Other.md"] = gitSha("other") })
            end,
            function(w)
                w.saveManifest({ ["Plan.md"] = gitSha(OLD) }, { lfs = { ["Plan.md"] = true } })
            end,
            function(w)
                w.changes["Plan.md"].commit = nil
            end,
            function(w)
                push(w, { ["plan.md"] = THEIRS, ["Other.md"] = "other" })
            end,
        }) do
            local w = mergeable()
            prepare(w)

            assert.are.same({ { path = "Plan.md", reason = "conflict" } }, w.sync().unsent)
            assert.are.same({ "tree" }, names(w))
            assert.are.equal(MINE, w.read(NOTES .. "/Plan.md"))
        end
    end)

    it("leaves the note for the next time without a question when GitHub fails to merge", function()
        local w = mergeable()
        w.github.mergeError = { kind = "refused", detail = "Oops" }

        local expected = { { path = "Plan.md", reason = "refused", detail = "Oops" } }
        assert.are.same(report({ unsent = expected }), w.sync())
        assert.are.same({}, w.questions)
        assert.are.equal(MINE, w.read(NOTES .. "/Plan.md"))
        assert.are.same({ ["Plan.md"] = change("edited") }, w.changes)

        w.github.mergeError = nil
        assert.are.equal(1, w.sync().sent)
        assert.are.equal(MERGED, w.read(NOTES .. "/Plan.md"))
    end)

    it("stops at a network error or a tap while it merges", function()
        local w = mergeable()
        w.github.mergeError = { kind = "timeout" }
        assert.are.equal("timeout", w.sync().stop.kind)

        w = mergeable()
        w.cancelSendingAt = 1
        assert.are.equal("cancelled", w.sync().stop.kind)
        assert.are.same({ "tree" }, names(w))

        assert.are.same({}, w.questions)
        assert.are.same({ ["Plan.md"] = change("edited") }, w.changes)
    end)

    it("merges once more when the answer of GitHub was lost", function()
        local w = mergeable()
        w.lostAnswer = true
        assert.are.equal("timeout", w.sync().stop.kind)
        assert.are.equal(MERGED, online(w)["Plan.md"])
        assert.are.equal(MINE, w.read(NOTES .. "/Plan.md"))

        w.lostAnswer = nil
        assert.is_nil(w.sync().stop)
        assert.are.equal(MERGED, online(w)["Plan.md"])
        assert.are.equal(MERGED, w.read(NOTES .. "/Plan.md"))
        assert.are.same({}, w.changes)
        assert.are.same({}, w.questions)
    end)

    it("ends with the merged text on both sides whatever step the break hits", function()
        local steps = breakEverywhere(mergeable, function(w, at)
            w.losePower()
            assert.is_nil(w.sync().stop, at)
            assert.are.equal(MERGED, online(w)["Plan.md"], at)
            assert.are.equal(MERGED, w.read(NOTES .. "/Plan.md"), at)
            assert.are.same({}, w.changes, at)
            assert.are.same({}, w.questions, at)
        end)
        assert.is_true(steps > 9)
    end)

    it("ends like an uninterrupted run whatever step the break hits", function()
        local function scenario()
            local w = worldWith({
                ["Edited.md"] = "e1",
                ["Deleted.md"] = "d1",
                ["Both.md"] = "b1",
                ["Restored.md"] = "r1",
                ["Withdrawn.md"] = "w1",
                ["Kept.md"] = "k1",
                ["Twice.md"] = "t1",
                ["Other.md"] = "other",
            })
            push(w, {
                ["Edited.md"] = "e1",
                ["Deleted.md"] = "d1",
                ["Both.md"] = "theirs",
                ["Restored.md"] = "r1",
                ["Kept.md"] = "k2",
                ["Twice.md"] = "same",
                ["Other.md"] = "newer",
            })
            edit(w, "Edited.md", "mine")
            edit(w, "New.md", "new")
            edit(w, "Both.md", "ours")
            edit(w, "Twice.md", "same")
            edit(w, "Restored.md", "mine", { kind = "restore" })
            edit(w, "Withdrawn.md", "mine", { kind = "restore" })
            erase(w, "Deleted.md")
            erase(w, "Kept.md")
            return w
        end

        local whole = scenario()
        local expected = whole.sync()
        local final = snapshot(whole)
        assert.are.equal(3, expected.sent)
        assert.are.equal(3, expected.downloaded)
        assert.are.same({ ["Both.md"] = change("edited") }, whole.changes)
        assert.are.same({
            ["Edited.md"] = "mine",
            ["New.md"] = "new",
            ["Both.md"] = "theirs",
            ["Restored.md"] = "r1",
            ["Kept.md"] = "k2",
            ["Twice.md"] = "same",
            ["Other.md"] = "newer",
        }, online(whole))

        local steps = breakEverywhere(scenario, function(w, at)
            w.losePower()
            assert.is_nil(w.sync().stop, at)
            assert.are.same(final, snapshot(w), at)
            assert.are.same(whole.changes, w.changes, at)
            assert.are.same(online(whole), online(w), at)
        end)
        assert.is_true(steps > 39)
    end)

    local function rename(w, from, to, fields)
        local mark = { from = from }
        for name, value in pairs(fields or {}) do
            mark[name] = value
        end
        w.fs.rename(NOTES .. "/" .. from, NOTES .. "/" .. to)
        w.metadata.moved(NOTES .. "/" .. from, NOTES .. "/" .. to)
        w.changes[to] = change("edited", mark)
        w.events, w.steps = {}, 0
    end

    local function renamedNote(theirs, mine, fields)
        local w = worldWith({ ["A.md"] = OLD, ["Other.md"] = "other" })
        w.put(NOTES .. "/A.sdr", "marks")
        if theirs then
            push(w, theirs)
        end
        rename(w, "A.md", "B.md", fields)
        if mine then
            w.put(NOTES .. "/B.md", mine)
        end
        return w
    end

    local function onReader(w)
        local result = {}
        for path, content in pairs(w.files) do
            local name = path:match("^" .. NOTES .. "/(.*%.md)$")
            if name then
                result[name] = content
            end
        end
        return result
    end

    local function settled(w, notes, at)
        local files = {}
        for path, text in pairs(notes) do
            files[path] = gitSha(text)
        end
        assert.are.same(notes, onReader(w), at)
        assert.are.same(notes, online(w), at)
        assert.are.same({}, w.changes, at)
        assert.are.same(files, w.manifest().files, at)
    end

    it("gives a renamed note its new name on GitHub in one commit and downloads nothing", function()
        local w = renamedNote()

        assert.are.same(report({ sent = 1 }), w.sync())

        local note = { sha = gitSha(OLD), mode = "100644" }
        assert.are.same({
            { "tree", "artengin/notes", "main", "TOKEN" },
            { "move", "artengin/notes", "main", COMMIT, "A.md", "B.md", note, "TOKEN" },
            { "tree", "artengin/notes", hash("commit 1"), "TOKEN" },
        }, w.github.calls)
        settled(w, { ["B.md"] = OLD, ["Other.md"] = "other" })
        assert.are.equal("marks", w.read(NOTES .. "/B.sdr"))
        assert.are.same({ { 1, 1 } }, w.sending)
        assert.are.equal(hash("commit 1"), w.commit)
        assert.is_nil(indexOf(w.events, "mark B.md edited"))
    end)

    it(
        "remembers the text that goes under the new name before the request and forgets it after the manifest",
        function()
            local w = renamedNote(nil, "mine")
            local marked
            local move = w.github.move
            w.github.move = function(...)
                marked = w.changes["B.md"]
                return move(...)
            end

            w.sync()

            assert.are.same(change("edited", { from = "A.md", sent = gitSha("mine") }), marked)
            assertOrder(w.events, "mark B.md edited", "move A.md B.md", "write " .. MANIFEST, "mark B.md none")
        end
    )

    it("sends the new name together with the text when only the reader changed the note", function()
        local w = renamedNote(nil, "mine")

        assert.are.same(report({ sent = 1 }), w.sync())

        assert.are.same({ "tree", "move", "tree" }, names(w))
        assert.are.same({ sha = gitSha(OLD), mode = "100644", text = "mine" }, w.github.calls[2][7])
        settled(w, { ["B.md"] = "mine", ["Other.md"] = "other" })
        assert.are.same({}, w.questions)
    end)

    it("builds every new name of a run on the commit of the one before and sends the rest after them", function()
        local w = renamedNote()
        rename(w, "Other.md", "D.md")
        edit(w, "C.md", "new")

        assert.are.same(report({ sent = 3 }), w.sync())

        assert.are.same({ "tree", "move", "move", "put", "tree" }, names(w))
        assert.are.equal(COMMIT, w.github.calls[2][4])
        assert.are.equal(hash("commit 1"), w.github.calls[3][4])
        settled(w, { ["B.md"] = OLD, ["D.md"] = "other", ["C.md"] = "new" })
        assert.are.same({ { 1, 3 }, { 2, 3 }, { 3, 3 } }, w.sending)
    end)

    it("brings the text GitHub changed under the new name once the name is sent", function()
        local w = renamedNote({ ["A.md"] = THEIRS, ["Other.md"] = "other" })

        assert.are.same(report({ sent = 1, downloaded = 1 }), w.sync())

        assert.are.same({ "tree", "move", "tree", "blob" }, names(w))
        assert.are.equal(gitSha(THEIRS), w.github.calls[2][7].sha)
        settled(w, { ["B.md"] = THEIRS, ["Other.md"] = "other" })
        assert.are.equal("marks", w.read(NOTES .. "/B.sdr"))
    end)

    it("merges the text under the old name first and sends the new name after it", function()
        local w = renamedNote({ ["A.md"] = THEIRS, ["Other.md"] = "other" }, MINE)

        assert.are.same(report({ sent = 1, downloaded = 1 }), w.sync())

        assert.are.same({ "tree", "merge", "tree", "move", "tree", "blob" }, names(w))
        assert.are.equal("A.md", w.github.calls[2][4])
        assert.are.equal(hash("commit 1"), w.github.calls[4][4])
        assert.are.same({}, w.questions)
        settled(w, { ["B.md"] = MERGED, ["Other.md"] = "other" })
    end)

    local function clashing(answer, mine)
        local w = renamedNote({ ["A.md"] = "theirs", ["Other.md"] = "other" }, mine or "mine")
        w.answers["B.md"] = answer
        return w
    end

    it("asks about a renamed note by its new name and does what was answered", function()
        local mine = clashing("mine")
        assert.are.same(report({ sent = 1 }), mine.sync())
        assert.are.same({ "B.md" }, mine.questions)
        assert.are.same({ true }, mine.offered)
        assert.are.same({ "tree", "merge", "put", "tree", "move", "tree" }, names(mine))
        assert.are.equal("A.md", mine.github.calls[3][4])
        settled(mine, { ["B.md"] = "mine", ["Other.md"] = "other" })

        local theirs = clashing("theirs")
        assert.are.same(report({ sent = 1, downloaded = 1 }), theirs.sync())
        settled(theirs, { ["B.md"] = "theirs", ["Other.md"] = "other" })
        assert.are.equal("marks", theirs.read(NOTES .. "/B.sdr"))

        local both = clashing("both")
        assert.are.same(report({ sent = 2, downloaded = 1 }), both.sync())
        settled(both, { ["B.md"] = "theirs", ["B (device 2026-12-22).md"] = "mine", ["Other.md"] = "other" })
    end)

    it("builds the new name on the commit GitHub has after the text when the answer names none", function()
        local w = renamedNote({ ["A.md"] = THEIRS, ["Other.md"] = "other" }, MINE)
        local merge = w.github.merge
        w.github.merge = function(...)
            merge(...)
            return {}
        end

        assert.are.equal(1, w.sync().sent)

        assert.are.equal("main", w.github.calls[3][3])
        assert.are.equal(hash("commit 1"), w.github.calls[4][4])
        settled(w, { ["B.md"] = MERGED, ["Other.md"] = "other" })
    end)

    it("does not try a refused name again when another note of the run waits for its name", function()
        local w = clashing("mine")
        rename(w, "Other.md", "D.md")
        w.github.refusals["D.md"] = { kind = "refused", detail = "Not now" }

        local result = w.sync()

        assert.are.same({ { path = "D.md", reason = "refused", detail = "Not now" } }, result.unsent)
        assert.are.same({ "tree", "move", "merge", "put", "tree", "move", "tree" }, names(w))
        assert.are.equal("B.md", w.github.calls[6][6])
    end)

    it("sends neither the text nor the name of a note whose question was put off", function()
        local w = clashing(nil)

        assert.are.same(report({ unsent = { { path = "B.md", reason = "conflict" } } }), w.sync())

        assert.are.same({ "tree", "merge" }, names(w))
        assert.are.same({ ["B.md"] = change("edited", { from = "A.md" }) }, w.changes)
        assert.are.same({ ["B.md"] = "mine", ["Other.md"] = "other" }, onReader(w))
        assert.are.same({ ["A.md"] = "theirs", ["Other.md"] = "other" }, online(w))
    end)

    it("deletes a note that was only renamed here and deleted on GitHub and names it", function()
        local w = renamedNote({ ["Other.md"] = "other" })
        w.put(CACHE .. "/B.md", "copy")

        assert.are.same(report({ deleted = 1, lost = { "B.md" } }), w.sync())

        assert.is_nil(w.read(CACHE .. "/B.md"))

        assert.are.same({ "tree" }, names(w))
        settled(w, { ["Other.md"] = "other" })
        assert.is_nil(w.read(NOTES .. "/A.sdr"))
        assert.is_nil(w.read(NOTES .. "/B.sdr"))
    end)

    it("keeps the file put in the place of a renamed note that GitHub has deleted", function()
        for _, text in ipairs({ "my own", OLD }) do
            local w = renamedNote({ ["Other.md"] = "other" })
            w.put(CACHE .. "/B.md", "copy")
            w.put(NOTES .. "/A.md", text)
            w.put(NOTES .. "/A.sdr", "my own marks")

            assert.are.same(report({ deleted = 1, lost = { "B.md" } }), w.sync())

            assert.are.same({ ["A.md"] = text, ["Other.md"] = "other" }, onReader(w))
            assert.are.equal("my own marks", w.read(NOTES .. "/A.sdr"))
            assert.is_nil(w.read(NOTES .. "/B.sdr"))
            assert.is_nil(w.read(CACHE .. "/B.md"))
            assert.are.same({ "tree" }, names(w))
            assert.are.same({}, w.changes)
            assert.are.same({ ["Other.md"] = gitSha("other") }, w.manifest().files)
        end
    end)

    it("names every renamed note GitHub has deleted when its place is taken", function()
        local w = worldWith({ ["A.md"] = OLD, ["C.md"] = "second", ["Other.md"] = "other" })
        push(w, { ["Other.md"] = "other" })
        rename(w, "A.md", "B.md")
        rename(w, "C.md", "D.md")
        w.put(NOTES .. "/A.md", "my own")
        w.put(NOTES .. "/C.md", "my own too")

        assert.are.same(report({ deleted = 2, lost = { "B.md", "D.md" } }), w.sync())

        assert.are.same({ ["A.md"] = "my own", ["C.md"] = "my own too", ["Other.md"] = "other" }, onReader(w))
    end)

    it("saves the manifest without a renamed note GitHub has deleted before the next change stops the run", function()
        local w = renamedNote({ ["Other.md"] = "other" })
        w.put(NOTES .. "/A.md", "my own")
        edit(w, "New.md", "new")
        w.github.refusals["New.md"] = { kind = "timeout" }

        assert.are.same({ kind = "timeout" }, w.sync().stop)

        assert.is_nil(w.changes["B.md"])
        assert.are.same({ ["Other.md"] = gitSha("other") }, w.manifest().files)
    end)

    it("keeps the change of a renamed note GitHub has deleted when its file cannot be removed", function()
        local w = renamedNote({ ["Other.md"] = "other" })
        w.put(NOTES .. "/A.md", "my own")
        w.refuse("remove", "Read-only file system", function(path)
            return path == NOTES .. "/B.md"
        end)

        local result = w.sync()

        assert.is_nil(result.lost)
        assert.are.equal(0, result.deleted)
        assert.are.same({ "B.md" }, result.undeleted)
        assert.are.equal("A.md", w.changes["B.md"].from)
        assert.are.same({ ["A.md"] = "my own", ["B.md"] = OLD, ["Other.md"] = "other" }, onReader(w))
    end)

    it("stops when the manifest cannot be saved without a renamed note GitHub has deleted", function()
        local w = renamedNote({ ["Other.md"] = "other" })
        w.put(NOTES .. "/A.md", "my own")
        local copies = 0
        w.refuse("writeFile", "No space left on device", function(path)
            local isCopy = path == MANIFEST .. ".bak"
            copies = copies + (isCopy and 1 or 0)
            return isCopy and copies == 1
        end)

        assert.are.same({ kind = "manifest", detail = "No space left on device" }, w.sync().stop)
        assert.are.equal("A.md", w.changes["B.md"].from)

        assert.is_nil(w.sync().stop)
        assert.are.same({}, w.changes)
        assert.are.equal("my own", w.read(NOTES .. "/A.md"))
    end)

    it("does not take a note renamed only in case for another file in its place", function()
        local w = worldWith({ ["A.md"] = OLD, ["Other.md"] = "other" }, { caseless = true })
        rename(w, "A.md", "a.md")
        w.put(NOTES .. "/a.sdr", "marks")
        push(w, { ["C.md"] = OLD, ["Other.md"] = "other" })

        assert.are.same(report({ moved = 1, lost = { "a.md" } }), w.sync())

        settled(w, { ["C.md"] = OLD, ["Other.md"] = "other" })
        assert.are.equal("marks", w.read(NOTES .. "/C.sdr"))
    end)

    it("sends a note renamed and edited here as a new one when GitHub has deleted it", function()
        local w = renamedNote({ ["Other.md"] = "other" }, "mine")

        assert.are.same(report({ sent = 1 }), w.sync())

        assert.are.same({ "tree", "put", "tree" }, names(w))
        settled(w, { ["B.md"] = "mine", ["Other.md"] = "other" })
    end)

    it("takes the name GitHub gave a note that was only renamed here and keeps its bookmarks", function()
        local w = renamedNote({ ["C.md"] = OLD, ["Other.md"] = "other" })

        assert.are.same(report({ moved = 1, lost = { "B.md" } }), w.sync())

        settled(w, { ["C.md"] = OLD, ["Other.md"] = "other" })
        assert.are.equal("marks", w.read(NOTES .. "/C.sdr"))
    end)

    it("keeps a note renamed and edited here beside the one GitHub renamed another way", function()
        local w = renamedNote({ ["C.md"] = OLD, ["Other.md"] = "other" }, "mine")

        assert.are.same(report({ sent = 1, downloaded = 1 }), w.sync())

        settled(w, { ["B.md"] = "mine", ["C.md"] = OLD, ["Other.md"] = "other" })
    end)

    it("takes a new name GitHub already has for the same note without a request", function()
        local same = renamedNote({ ["B.md"] = OLD, ["Other.md"] = "other" })
        assert.are.same(report(), same.sync())
        assert.are.same({ "tree" }, names(same))
        settled(same, { ["B.md"] = OLD, ["Other.md"] = "other" })

        local newer = renamedNote({ ["B.md"] = THEIRS, ["Other.md"] = "other" })
        assert.are.same(report({ downloaded = 1 }), newer.sync())
        assert.are.same({}, newer.questions)
        settled(newer, { ["B.md"] = THEIRS, ["Other.md"] = "other" })
        assert.are.equal("marks", newer.read(NOTES .. "/B.sdr"))
    end)

    it("asks which text to keep when GitHub has the new name with another text and the note was edited", function()
        local w = renamedNote({ ["B.md"] = "theirs", ["Other.md"] = "other" }, "mine")
        w.answers["B.md"] = "mine"

        assert.are.same(report({ sent = 1 }), w.sync())

        assert.are.same({ "B.md" }, w.questions)
        assert.are.same({ "tree", "put", "tree" }, names(w))
        settled(w, { ["B.md"] = "mine", ["Other.md"] = "other" })
    end)

    local function occupied(theirs)
        return renamedNote(theirs or { ["A.md"] = THEIRS, ["B.md"] = "taken", ["Other.md"] = "other" })
    end

    it("does not send a name another note has on GitHub and still brings the text of its own", function()
        local w = occupied()

        local expected = report({ downloaded = 1, unsent = { { path = "B.md", reason = "occupied" } } })
        assert.are.same(expected, w.sync())

        assert.are.same({ "tree", "blob" }, names(w))
        assert.are.same({ ["B.md"] = THEIRS, ["Other.md"] = "other" }, onReader(w))
        assert.are.equal("A.md", w.changes["B.md"].from)

        expected.downloaded = 0
        assert.are.same(expected, w.sync())
        assert.are.same({ ["B.md"] = THEIRS, ["Other.md"] = "other" }, onReader(w))
    end)

    it("names the taken name and not the token when nothing can be sent anyway", function()
        local w = anonymous(occupied())

        assert.are.same({ { path = "B.md", reason = "occupied" } }, w.sync().unsent)
    end)

    it("does not send a name GitHub has in another case", function()
        for _, taken in ipairs({ "b.md", "B.MD" }) do
            local w = occupied({ ["A.md"] = OLD, [taken] = "taken", ["Other.md"] = "other" })

            assert.are.same({ { path = "B.md", reason = "occupied" } }, w.sync().unsent, taken)
            assert.is_nil(indexOf(names(w), "move"), taken)
        end
    end)

    it("sends the note under the next name it is given and downloads the one that had the taken name", function()
        local w = occupied()
        w.sync()
        rename(w, "B.md", "D.md", { from = "A.md", commit = w.changes["B.md"].commit })
        w.changes["B.md"] = nil

        assert.are.same(report({ sent = 1, downloaded = 1 }), w.sync())

        settled(w, { ["D.md"] = THEIRS, ["B.md"] = "taken", ["Other.md"] = "other" })
    end)

    it("sends the name of a note whose text was wiped and brings the text back", function()
        local w = renamedNote(nil, "")

        assert.are.same(report({ sent = 1, downloaded = 1 }), w.sync())

        assert.is_nil(w.github.calls[2][7].text)
        settled(w, { ["B.md"] = OLD, ["Other.md"] = "other" })
    end)

    it("sends the name without the text of an edit that was cancelled before the note was renamed", function()
        local w = renamedNote(nil, "mine", { kind = "restore" })

        assert.are.same(report({ sent = 1, downloaded = 1 }), w.sync())

        assert.is_nil(w.github.calls[2][7].text)
        settled(w, { ["B.md"] = OLD, ["Other.md"] = "other" })
    end)

    it("lets the old note come back when the renamed one was deleted past the plugin", function()
        local w = renamedNote()
        w.drop(NOTES .. "/B.md")

        assert.are.same(report({ downloaded = 1 }), w.sync())

        assert.are.same({ "tree", "blob" }, names(w))
        settled(w, { ["A.md"] = OLD, ["Other.md"] = "other" })
    end)

    it("sends the change of a note whose file was never renamed and forgets the name it did not get", function()
        local w = worldWith({ ["A.md"] = OLD, ["Other.md"] = "other" })
        edit(w, "A.md", "mine")
        w.changes["B.md"] = change("edited", { from = "A.md" })

        assert.are.same(report({ sent = 1 }), w.sync())

        settled(w, { ["A.md"] = "mine", ["Other.md"] = "other" })
    end)

    it("replaces a cancelled edit under a new name that nothing can send", function()
        local w = anonymous(renamedNote(nil, "mine", { kind = "restore" }))

        assert.are.equal(1, w.sync().downloaded)

        assert.are.same({ ["B.md"] = OLD, ["Other.md"] = "other" }, onReader(w))
        assert.are.same({ ["B.md"] = { kind = "edited", commit = COMMIT, from = "A.md" } }, w.changes)
    end)

    it("replaces a cancelled edit under a new name another note has on GitHub", function()
        local w = renamedNote(
            { ["A.md"] = THEIRS, ["B.md"] = "taken", ["Other.md"] = "other" },
            "mine",
            { kind = "restore" }
        )

        assert.are.same({ { path = "B.md", reason = "occupied" } }, w.sync().unsent)

        assert.are.same({ ["B.md"] = THEIRS, ["Other.md"] = "other" }, onReader(w))
    end)

    it("puts a note GitHub gave the old name under the new name of the reader", function()
        local w = worldWith({ ["A.md"] = OLD, ["E.md"] = "another note", ["Other.md"] = "other" })
        rename(w, "A.md", "B.md")
        push(w, { ["A.md"] = "another note", ["Other.md"] = "other" })

        anonymous(w).sync()

        assert.are.same({ ["B.md"] = "another note", ["Other.md"] = "other" }, onReader(w))
        assert.are.equal(gitSha("another note"), w.manifest().files["A.md"])
    end)

    it("names a note that was not downloaded by its name on the reader", function()
        local w = anonymous(renamedNote({ ["A.md"] = THEIRS, ["Other.md"] = "other" }))
        w.raws["A.md"] = { err = { kind = "http", status = 404 } }
        w.github.errors[gitSha(THEIRS)] = { kind = "http", status = 500 }

        assert.are.same({ "B.md" }, w.sync().failed)

        local unplaced = anonymous(renamedNote({ ["A.md"] = THEIRS, ["Other.md"] = "other" }))
        unplaced.refuse("rename", "Input/output error", function(_, to)
            return to == NOTES .. "/B.md"
        end)
        assert.are.same({ "B.md" }, unplaced.sync().failed)
    end)

    it("remembers the commit of the text it sent under the old name while the new name waits", function()
        local w = clashing("mine")
        w.github.refusals["B.md"] = { kind = "refused", detail = "Not now" }

        w.sync()

        assert.are.same({ ["B.md"] = { kind = "edited", commit = hash("commit 1"), from = "A.md" } }, w.changes)
        assert.are.same({ ["A.md"] = "mine", ["Other.md"] = "other" }, online(w))
    end)

    it("leaves the change as it was when GitHub refuses a new name sent with the text", function()
        local w = renamedNote(nil, "mine")
        w.github.refusals["B.md"] = { kind = "refused", detail = "Not now" }

        assert.are.same({ { path = "B.md", reason = "refused", detail = "Not now" } }, w.sync().unsent)

        assert.are.same({ ["B.md"] = change("edited", { from = "A.md" }) }, w.changes)
    end)

    it("does not send a new name without the text that cannot be read", function()
        local w = renamedNote(nil, "mine")
        w.refuse("readFile", "Input/output error", function(path)
            return path == NOTES .. "/B.md"
        end)

        assert.are.same({ { path = "B.md", reason = "refused" } }, w.sync().unsent)

        assert.are.same({ "tree" }, names(w))
        assert.are.same({ ["A.md"] = OLD, ["Other.md"] = "other" }, online(w))
    end)

    it("keeps the new name of a note deleted on GitHub when its file cannot get the old one back", function()
        local w = renamedNote({ ["Other.md"] = "other" })
        w.refuse("rename", "Read-only file system", function(from)
            return from == NOTES .. "/B.md"
        end)

        assert.is_nil(w.sync().lost)

        assert.are.equal("A.md", w.changes["B.md"].from)
        assert.are.equal(OLD, w.read(NOTES .. "/B.md"))
    end)

    it("keeps the old name in the change when the manifest cannot be saved without it", function()
        local w = renamedNote({ ["Other.md"] = "other" }, "mine")
        w.refuse("writeFile", "No space left on device", function(path)
            return path:find("manifest", 1, true) ~= nil
        end)

        assert.are.equal("manifest", w.sync().stop.kind)

        assert.are.same({ ["B.md"] = change("edited", { from = "A.md" }) }, w.changes)
        assert.are.same({ "tree" }, names(w))
    end)

    it("merges the next edit from the merged text when the name was refused after the merge", function()
        local w = renamedNote({ ["A.md"] = THEIRS, ["Other.md"] = "other" }, MINE)
        w.github.refusals["B.md"] = { kind = "refused", detail = "Not now" }
        assert.are.same({ { path = "B.md", reason = "refused", detail = "Not now" } }, w.sync().unsent)
        assert.are.equal(MERGED, w.read(NOTES .. "/B.md"))
        w.history[w.changes["B.md"].commit] = { ["A.md"] = gitSha(MERGED) }
        w.github.refusals = {}
        w.put(NOTES .. "/B.md", "theirs\nb2\nmine")
        push(w, { ["A.md"] = "theirs2\nb\nmine", ["Other.md"] = "other" })

        assert.are.equal(1, w.sync().sent)

        assert.are.same({}, w.questions)
        settled(w, { ["B.md"] = "theirs2\nb2\nmine", ["Other.md"] = "other" })
    end)

    it("ends with the same notes on both sides wherever the sending of a new name breaks", function()
        local cases = {
            { nil, nil, nil, OLD },
            { { ["A.md"] = THEIRS, ["Other.md"] = "other" }, nil, nil, THEIRS },
            { { ["A.md"] = THEIRS, ["Other.md"] = "other" }, MINE, nil, MERGED },
            { { ["A.md"] = "theirs", ["Other.md"] = "other" }, "mine", "mine", "mine" },
            { { ["A.md"] = "theirs", ["Other.md"] = "other" }, "mine", "theirs", "theirs" },
        }
        for index, case in ipairs(cases) do
            local function world()
                local w = renamedNote(case[1], case[2])
                w.answers["B.md"] = case[3]
                return w
            end
            local final = { ["B.md"] = case[4], ["Other.md"] = "other" }

            local steps = breakEverywhere(world, function(w, at)
                w.losePower()
                assert.is_nil(w.sync().stop, at)
                settled(w, final, "case " .. index .. ", " .. at)
                assert.are.equal("marks", w.read(NOTES .. "/B.sdr"), at)
            end)
            assert.is_true(steps > 5)

            local w = world()
            w.lostAnswer = true
            assert.are.equal("timeout", w.sync().stop.kind)
            w.lostAnswer = nil
            w.sync()
            w.sync()
            settled(w, final, "lost answer, case " .. index)
        end
    end)

    it("sends an edit made after the answer to a new name was lost", function()
        local w = renamedNote()
        w.lostAnswer = true
        w.sync()
        w.lostAnswer = nil
        w.put(NOTES .. "/B.md", "mine")

        assert.are.same(report({ sent = 1 }), w.sync())

        assert.are.same({ "put", "artengin/notes", "main", "B.md", "mine", gitSha(OLD), "TOKEN" }, w.github.calls[4])
        settled(w, { ["B.md"] = "mine", ["Other.md"] = "other" })
    end)

    it("keeps a new name on the reader and the text of GitHub under it when nothing can be sent", function()
        local theirs = { ["A.md"] = THEIRS, ["Other.md"] = "other" }
        local waiting = { ["B.md"] = { kind = "edited", from = "A.md", commit = hash("theirs") } }

        local w = anonymous(renamedNote(theirs))
        local unsent = { { path = "B.md", reason = "token" } }
        assert.are.same(report({ anonymous = true, downloaded = 1, unsent = unsent }), w.sync())
        assert.are.same({ "tree", "raw" }, names(w))
        assert.are.equal("A.md", w.github.calls[2][4])
        assertOrder(w.events, "raw A.md", "remove " .. NOTES .. "/B.md")
        assert.are.same({ ["B.md"] = THEIRS, ["Other.md"] = "other" }, onReader(w))
        assert.are.same(waiting, w.changes)
        assert.are.equal("marks", w.read(NOTES .. "/B.sdr"))
        local files, manifest = snapshot(w), w.manifest()
        w.progress = {}
        assert.are.same(report({ anonymous = true, unsent = unsent }), w.sync())
        assert.are.same({}, w.progress)
        assert.are.same(files, snapshot(w))
        assert.are.same(manifest, w.manifest())
        assert.are.same(waiting, w.changes)

        writable(w)
        assert.are.same(report({ sent = 1 }), w.sync())
        settled(w, { ["B.md"] = THEIRS, ["Other.md"] = "other" })
    end)

    it("brings the text back under a new name that nothing can send when the note was wiped", function()
        local w = anonymous(renamedNote(nil, ""))

        assert.are.equal(1, w.sync().downloaded)

        assert.are.same({ ["B.md"] = OLD, ["Other.md"] = "other" }, onReader(w))
        assert.are.equal("A.md", w.changes["B.md"].from)
    end)

    it("brings the text under a name that nothing can send and that differs only in case", function()
        local w = worldWith({ ["plan.md"] = "v1" }, { caseless = true })
        rename(w, "plan.md", "Plan.md")
        push(w, { ["plan.md"] = "v2" })

        assert.are.equal(1, anonymous(w).sync().downloaded)

        assert.are.equal("v2", w.read(NOTES .. "/Plan.md"))
        assert.are.equal("plan.md", w.changes["Plan.md"].from)
    end)

    it("leaves the change as it was when GitHub does not let the token write a new name", function()
        local w = readOnly(renamedNote(nil, nil, { seen = "seen" }))
        rename(w, "Other.md", "D.md")
        local marks = { ["B.md"] = change("edited", { from = "A.md", seen = "seen" }), ["D.md"] = w.changes["D.md"] }

        local denied = {
            { path = "B.md", reason = "denied", detail = "No access" },
            { path = "D.md", reason = "denied", detail = "No access" },
        }
        assert.are.same(report({ unsent = denied }), w.sync())

        assert.are.same({ "tree", "move" }, names(w))
        assert.are.same(marks, w.changes)
        assert.are.same({ ["B.md"] = OLD, ["D.md"] = "other" }, onReader(w))
    end)

    it("keeps a renamed and edited note as it is on both sides when nothing can be sent", function()
        for _, prepare in ipairs({ anonymous, readOnly }) do
            local w = prepare(renamedNote(nil, "mine"))

            local first = w.sync()
            local files, marks = snapshot(w), w.changes["B.md"]
            local second = w.sync()

            assert.are.same(first.unsent, second.unsent)
            assert.are.equal(1, #first.unsent)
            assert.are.equal(0, first.downloaded + second.downloaded)
            assert.are.same(files, snapshot(w))
            assert.are.same({ ["B.md"] = marks }, w.changes)
            assert.are.same(change("edited", { from = "A.md" }), marks)
            assert.are.same({ ["B.md"] = "mine", ["Other.md"] = "other" }, onReader(w))
        end
    end)

    it("asks once about a renamed note that nothing can send and keeps its old name out of the reader", function()
        for answer, text in pairs({ theirs = "theirs", keep = "mine", both = "theirs" }) do
            local w = anonymous(clashing(answer))

            w.sync()
            w.sync()

            assert.are.same({ "B.md" }, w.questions, answer)
            assert.are.same({ false }, w.offered, answer)
            assert.are.equal(text, w.read(NOTES .. "/B.md"), answer)
            assert.are.equal("A.md", w.changes["B.md"].from, answer)
            assert.are.equal("edited", w.changes["B.md"].kind, answer)
            assert.is_nil(w.read(NOTES .. "/A.md"), answer)
            assert.are.same({ ["A.md"] = "theirs", ["Other.md"] = "other" }, online(w), answer)
        end
    end)

    it("merges an edit with what GitHub changed since the text came under the new name", function()
        local w = anonymous(renamedNote({ ["A.md"] = "a\nb\nc2", ["Other.md"] = "other" }))
        w.sync()
        w.history[hash("theirs")] = { ["A.md"] = gitSha("a\nb\nc2") }
        w.put(NOTES .. "/B.md", "a\nmine\nc2")
        push(w, { ["A.md"] = "theirs\nb\nc2", ["Other.md"] = "other" })
        writable(w)

        w.sync()

        assert.are.same({}, w.questions)
        settled(w, { ["B.md"] = "theirs\nmine\nc2", ["Other.md"] = "other" })
    end)

    it("synchronizes, sends and renames a note whose old name has a sign new names cannot have", function()
        local w = worldWith({ ["C# notes.md"] = "v1", ["Up^ [x].md"] = "v1" })
        push(w, { ["C# notes.md"] = "v2", ["Up^ [x].md"] = "v1" })
        edit(w, "Up^ [x].md", "mine")

        assert.are.same(report({ sent = 1, downloaded = 1 }), w.sync())
        assert.are.equal("v2", w.read(NOTES .. "/C# notes.md"))

        rename(w, "C# notes.md", "C sharp.md")
        assert.are.same(report({ sent = 1 }), w.sync())
        settled(w, { ["C sharp.md"] = "v2", ["Up^ [x].md"] = "mine" })
    end)

    it("sends a name that differs only in case from the old one", function()
        local w = worldWith({ ["plan.md"] = "v1" }, { caseless = true })
        rename(w, "plan.md", "Plan.md")

        assert.are.same(report({ sent = 1 }), w.sync())

        assert.are.same({ ["Plan.md"] = "v1" }, online(w))
        assert.are.same({ ["Plan.md"] = gitSha("v1") }, w.manifest().files)
        assert.are.same({}, w.changes)
    end)

    it("names a renamed note among the changes a stopped run did not send", function()
        local w = renamedNote()
        w.online = false

        assert.are.same({ { path = "B.md", reason = "stopped" } }, w.sync().unsent)
    end)
end)

describe("sync and the real path of the notes folder", function()
    it("takes a manifest of another folder as missing and leaves that folder alone", function()
        local w = newWorld()
        w.put("/old/Note.md", "x")
        w.saveManifest({ ["Note.md"] = gitSha("x"), ["Gone.md"] = gitSha("gone") }, { notes = "/old" })
        w.tree({ w.entry("Note.md", "x") })

        assert.are.same(summary({ anonymous = true, downloaded = 1, previous = "/old" }), w.sync())
        assert.are.equal("x", w.read("/old/Note.md"))
        assert.are.same({}, w.confirms)
        assert.are.equal(NOTES, w.manifest().notes)
    end)

    for name, count in pairs({ ["one by one"] = 1, ["from an archive"] = 22 }) do
        it("leaves alone the files another folder already holds, receiving " .. name, function()
            local w = newWorld()
            w.put("/old/Note.md", "old")
            w.saveManifest({ ["Note.md"] = gitSha("old") }, { notes = "/old" })
            w.put(NOTES .. "/Note.md", "my note")
            w.put(NOTES .. "/pic.png", "my picture")
            w.put(NOTES .. "/Same.md", "same")
            w.put(NOTES .. "/Empty.md", "")
            local entries = many(w, count)
            table.insert(entries, w.entry("Note.md", "old"))
            table.insert(entries, w.entry("pic.png", "their picture"))
            table.insert(entries, w.entry("Same.md", "same"))
            table.insert(entries, w.entry("Empty.md", "text"))
            w.tree(entries)

            local result = w.sync()

            assert.are.same({ "Note.md", "pic.png" }, result.modified)
            assert.are.equal(count + 1, result.downloaded)
            assert.are.equal(count > 1, indexOf(w.events, "archive " .. ARCHIVE) ~= nil)
            assert.are.equal("my note", w.read(NOTES .. "/Note.md"))
            assert.are.equal("my picture", w.read(NOTES .. "/pic.png"))
            assert.are.equal("text", w.read(NOTES .. "/Empty.md"))
            local files = w.manifest().files
            assert.is_nil(files["Note.md"])
            assert.is_nil(files["pic.png"])
            assert.are.equal(gitSha("same"), files["Same.md"])
        end)
    end

    it("hands KOReader paths under the real path of the notes folder", function()
        local w = newWorld()
        w.aliases["/sdcard/notes"] = "/storage/notes"
        w.put("/storage/notes/Old.md", "old")
        w.saveManifest({ ["Old.md"] = gitSha("old") }, { notes = "/storage/notes" })
        w.tree({ w.entry("Note.md", "x") })

        w.sync({ notesDir = "/sdcard/notes" })

        assert.is_truthy(indexOf(w.events, "meta deleted /storage/notes/Old.md"))
        assert.are.equal("/storage/notes", w.manifest().notes)
    end)
end)

describe("sync from an archive", function()
    local function notes(w, count)
        return many(w, count, "Work/")
    end

    local function extracts(w)
        local keys = {}
        for _, event in ipairs(w.events) do
            local key = event:match("^extract (%S+)")
            if key then
                table.insert(keys, key)
            end
        end
        return keys
    end

    local function calls(w, kind)
        local found = {}
        for _, call in ipairs(w.github.calls) do
            if call[1] == kind then
                table.insert(found, call)
            end
        end
        return found
    end

    it("takes 20 downloads from one archive instead of 20 blobs", function()
        local w = newWorld()
        w.token, w.reason = "github_pat_1", nil
        local entries = notes(w, 20)

        local result = w.sync()

        assert.are.same(summary({ anonymous = false, downloaded = 20 }), result)
        assert.are.same({ { "archive", "artengin/notes", "main", "github_pat_1", ARCHIVE } }, calls(w, "archive"))
        assert.are.same({}, calls(w, "blob"))
        for index, entry in ipairs(entries) do
            assert.are.equal("note " .. index, w.read(NOTES .. "/" .. entry.path))
            assert.are.equal(entry.sha, w.manifest().files[entry.path])
        end
        local temporary = NOTES .. "/.gitnotes-" .. entries[1].sha .. ".tmp"
        assertOrder(
            w.events,
            "archive " .. ARCHIVE,
            "extract " .. TOP .. entries[1].path .. " " .. temporary,
            "rename " .. temporary .. " " .. NOTES .. "/" .. entries[1].path,
            "remove " .. ARCHIVE
        )
        assert.is_nil(w.read(ARCHIVE))
        assert.are.equal(1, w.closed)
    end)

    it("extracts only regular files of the plan and cuts the first folder off their paths", function()
        local w = newWorld()
        local entries = notes(w, 20)
        local first = entries[1].path
        w.archive = {
            { path = "pax_global_header", content = "52 comment=0123abc\n" },
            { path = TOP, mode = "directory" },
            { path = TOP .. "Work/", mode = "directory" },
            { path = TOP .. first, mode = "link", content = "../../outside" },
            { path = TOP .. first, mode = "other", content = "hard link" },
            { path = first, content = "no top folder" },
            { path = TOP .. "Code.lua", content = "skipped by the selection" },
            { path = TOP .. "../../escape.md", content = "escape" },
            { path = "/abs.md", content = "absolute" },
            { path = "other-top/../../" .. first, content = "escape" },
        }
        for index, entry in ipairs(entries) do
            table.insert(w.archive, { path = TOP .. entry.path, content = "note " .. index })
        end

        w.sync()

        local extracted = extracts(w)
        assert.are.equal(20, #extracted)
        for index, entry in ipairs(entries) do
            assert.are.equal(TOP .. entry.path, extracted[index])
            assert.are.equal("note " .. index, w.read(NOTES .. "/" .. entry.path))
        end
        assert.are.same({}, calls(w, "blob"))
        assert.is_nil(w.read(NOTES .. "/Code.lua"))
        assert.is_nil(w.read("/escape.md"))
    end)

    it("keeps the checks of every download: a matching local file and a file changed on the reader", function()
        local w = newWorld()
        local entries = notes(w, 21)
        local same, edited = entries[1], entries[2]
        w.put(NOTES .. "/" .. same.path, "note 1")
        w.put(NOTES .. "/" .. edited.path, "edited on the reader")
        w.saveManifest({ [edited.path] = gitSha("the old note") })

        local result = w.sync()

        assert.are.same({ edited.path }, result.modified)
        assert.are.equal(19, result.downloaded)
        assert.are.equal("edited on the reader", w.read(NOTES .. "/" .. edited.path))
        assert.are.equal(gitSha("the old note"), w.manifest().files[edited.path])
        assert.are.equal(same.sha, w.manifest().files[same.path])
        for _, key in ipairs(extracts(w)) do
            assert.is_nil(key:match("^" .. TOP .. "Work/N0[12]%.md$"), key)
        end
        assert.are.same({}, calls(w, "blob"))
    end)

    it("downloads one by one, after the archive, each file that did not come from it whole", function()
        local w = newWorld()
        local entries = notes(w, 24)
        local video = w.entry("Work/video.md", LFS_POINTER)
        table.insert(entries, video)
        w.tree(entries)
        w.archive[#w.archive].content = "the real video"
        table.remove(w.archive, 3)
        w.archive[3].content = "note X"
        w.archive[4].content = "note 40"
        w.archive[5].broken = true

        local result = w.sync()

        assert.are.equal(24, result.downloaded)
        assert.are.same({}, result.failed)
        assert.are.same({ { path = "Work/video.md", reason = "lfs" } }, result.skipped)
        local fetched = {}
        for _, call in ipairs(calls(w, "blob")) do
            table.insert(fetched, call[3])
        end
        assert.are.same({ entries[1].sha, entries[2].sha, entries[3].sha, entries[4].sha, video.sha }, fetched)
        for index = 1, 24 do
            assert.are.equal("note " .. index, w.read(NOTES .. "/" .. entries[index].path))
        end
        assert.is_true(w.manifest().lfs["Work/video.md"])
        assertOrder(
            w.events,
            "remove " .. ARCHIVE,
            "blob " .. entries[1].sha .. " " .. NOTES .. "/.gitnotes-" .. entries[1].sha .. ".tmp"
        )
        for name in w.fs.dir(NOTES) do
            assert.is_nil(name:match("%.tmp$"), name)
        end
    end)

    it("downloads one by one when the archive fails as a whole", function()
        local cases = {
            function(w)
                w.github.archiveError = { kind = "rate_limit" }
            end,
            function(w)
                w.github.archiveError = { kind = "file", detail = "No space left on device" }
            end,
            function(w)
                w.openError = true
            end,
            function(w)
                w.archive = {}
            end,
            function(w)
                w.archive = { w.archive[1], w.archive[2], w.archive[3] }
            end,
        }
        for index, case in ipairs(cases) do
            local w = newWorld()
            local entries = notes(w, 20)
            case(w)

            local result = w.sync()

            assert.is_nil(result.stop, index)
            assert.are.equal(20, result.downloaded, index)
            assert.are.equal(20 - (index == 5 and 1 or 0), #calls(w, "blob"), index)
            assert.are.equal(entries[20].sha, w.manifest().files[entries[20].path], index)
            assert.is_nil(w.read(ARCHIVE), index)
        end
    end)

    it("stops only by the rules of the downloads one by one", function()
        local w = newWorld()
        local entries = notes(w, 20)
        w.github.archiveError = { kind = "network", detail = "closed" }
        w.github.errors[entries[2].sha] = { kind = "auth" }

        local result = w.sync()

        assert.are.same({ kind = "auth" }, result.stop)
        assert.are.equal(1, result.downloaded)
        assert.are.equal(2, #calls(w, "blob"))
        assert.are.same({ [entries[1].path] = entries[1].sha }, w.manifest().files)
    end)

    it("stops the unpacking when cancelled, removes the archive and saves what is done", function()
        local w = newWorld()
        local entries = notes(w, 20)
        w.cancelAt = 3

        local result = w.sync()

        assert.are.same({ kind = "cancelled" }, result.stop)
        assert.are.same({ { 1, 20 }, { 2, 20 }, { 3, 20 } }, w.progress)
        assert.are.equal(2, result.downloaded)
        assert.are.same({ [entries[1].path] = entries[1].sha, [entries[2].path] = entries[2].sha }, w.manifest().files)
        assert.is_nil(w.read(ARCHIVE))
        assert.are.equal(1, w.closed)
        assert.are.same({}, calls(w, "blob"))
        assert.are.same({ TOP .. entries[1].path, TOP .. entries[2].path }, extracts(w))
    end)

    it("removes an archive left by a break before anything else", function()
        local w = newWorld()
        w.put(ARCHIVE, "left")
        local entry = w.entry("A.md", "a")
        w.tree({ entry })

        w.sync()

        assert.is_nil(w.read(ARCHIVE))
        assertOrder(
            w.events,
            "remove " .. ARCHIVE,
            "blob " .. entry.sha .. " " .. NOTES .. "/.gitnotes-" .. entry.sha .. ".tmp"
        )
    end)

    it("reports the archive size in whole megabytes, only when the number changes", function()
        local w = newWorld()
        notes(w, 20)
        w.github.archiveBytes = { 100, 1048575, 1048576, 2097151, 3200000, 3300000 }

        w.sync()

        assert.are.same({ 0, 1, 3 }, w.megabytes)
    end)

    it("reports the progress of the unpacking against the planned count and counts a file once", function()
        local w = newWorld()
        notes(w, 20)
        w.archive[4].broken = true

        w.sync()

        local expected = { { 1, 20 }, { 2, 20 } }
        for n = 2, 20 do
            table.insert(expected, { n, 20 })
        end
        assert.are.same(expected, w.progress)
    end)

    it("does not fetch the archive once the manifest cannot be saved after the deletions", function()
        local w = newWorld()
        notes(w, 20)
        w.fs.writeFile = function()
            return nil, "No space left on device"
        end

        assert.are.same({ kind = "manifest", detail = "No space left on device" }, w.sync().stop)
        assert.are.same({}, calls(w, "archive"))
    end)

    it("stops the unpacking when the manifest cannot be saved on the 20th file", function()
        local w = newWorld()
        local entries = notes(w, 21)
        local saves = 0
        local writeFile = w.fs.writeFile
        w.fs.writeFile = function(path, content)
            local ok, err = writeFile(path, content)
            if path == MANIFEST then
                saves = saves + 1
                if saves > 1 then
                    ok, err = nil, "No space left on device"
                end
            end
            return ok, err
        end

        local result = w.sync()

        assert.are.same({ kind = "manifest", detail = "No space left on device" }, result.stop)
        assert.are.equal(20, result.downloaded)
        assert.are.equal(20, #extracts(w))
        assert.is_nil(w.read(ARCHIVE))
        assert.are.same({}, calls(w, "blob"))
        assert.is_nil(w.read(NOTES .. "/" .. entries[21].path))
    end)

    it("downloads 19 files one by one", function()
        local w = newWorld()
        notes(w, 19)

        assert.are.equal(19, w.sync().downloaded)
        assert.are.same({}, calls(w, "archive"))
        assert.are.equal(19, #calls(w, "blob"))
    end)

    it("takes the archive while its other files weigh at most 1 MB for a download", function()
        for _, case in ipairs({ { 20 * 1048576, 1, 0 }, { 20 * 1048576 + 1, 0, 20 } }) do
            local w = newWorld()
            local entries = notes(w, 20)
            table.insert(entries, w.entry("video.mp4", "video", case[1]))
            w.tree(entries)

            assert.are.equal(20, w.sync().downloaded)
            assert.are.equal(case[2], #calls(w, "archive"))
            assert.are.equal(case[3], #calls(w, "blob"))
        end
    end)

    it("counts the notes that are already on the device as other files of the archive", function()
        local w = newWorld()
        local entries = notes(w, 20)
        local book = w.entry("Book.pdf", "book", 20 * 1048576 + 1)
        table.insert(entries, book)
        w.put(NOTES .. "/Book.pdf", "book")
        w.saveManifest({ ["Book.pdf"] = book.sha })
        w.tree(entries)

        assert.are.equal(20, w.sync().downloaded)
        assert.are.same({}, calls(w, "archive"))
    end)

    it("takes an entry without a size, such as a folder, for an empty one", function()
        local w = newWorld()
        local entries = notes(w, 20)
        table.insert(entries, { path = "Work", type = "tree", mode = "040000", sha = gitSha("tree") })
        table.insert(entries, { path = "module", type = "commit", mode = "160000", sha = gitSha("commit") })
        table.insert(entries, { path = "tool.bin", type = "blob", mode = "100644", sha = gitSha("tool") })
        table.insert(
            entries,
            { path = "null.bin", type = "blob", mode = "100644", sha = gitSha("null"), size = newproxy() }
        )
        w.github.result = { entries = entries, truncated = false }

        assert.are.equal(20, w.sync().downloaded)
        assert.are.equal(1, #calls(w, "archive"))
    end)

    it("takes an archive of any size when GitHub has no more requests left for the downloads", function()
        local w = newWorld()
        local entries = notes(w, 15)
        table.insert(entries, w.entry("video.mp4", "video", 1073741824))
        w.tree(entries)
        w.github.result.remaining = 10

        assert.are.equal(15, w.sync().downloaded)
        assert.are.equal(1, #calls(w, "archive"))
    end)

    it("takes the archive for fewer than 20 downloads when GitHub has no more requests left for them", function()
        for _, case in ipairs({ { 15, 10 }, { 10, 10 } }) do
            local w = newWorld()
            notes(w, case[1])
            w.github.result.remaining = case[2]

            assert.are.equal(case[1], w.sync().downloaded)
            assert.are.equal(1, #calls(w, "archive"))
            assert.are.same({}, calls(w, "blob"))
        end
    end)

    it("downloads one by one while GitHub has more requests left than downloads", function()
        local w = newWorld()
        notes(w, 9)
        w.github.result.remaining = 10

        assert.are.equal(9, w.sync().downloaded)
        assert.are.same({}, calls(w, "archive"))
        assert.are.equal(9, #calls(w, "blob"))
    end)

    it("fetches no archive when nothing is left to download and no requests are left", function()
        local w = newWorld()
        local files = {}
        for _, entry in ipairs(notes(w, 3)) do
            w.put(NOTES .. "/" .. entry.path, w.github.blobs[entry.sha])
            files[entry.path] = entry.sha
        end
        w.saveManifest(files)
        w.github.result.remaining = 0

        assert.is_nil(w.sync().stop)
        assert.are.same({ "tree" }, { w.github.calls[1][1], w.github.calls[2] })
    end)

    it("fetches no archive for files it leaves alone on the reader", function()
        local w = newWorld()
        for _, entry in ipairs(many(w, 20)) do
            w.put(NOTES .. "/" .. entry.path, "mine")
        end

        local result = w.sync()

        assert.are.equal(20, #result.modified)
        assert.are.equal(1, #w.github.calls)
    end)

    it("takes the archive for empty files the manifest does not list", function()
        local w = newWorld()
        for _, entry in ipairs(many(w, 20)) do
            w.put(NOTES .. "/" .. entry.path, "")
        end

        assert.are.equal(20, w.sync().downloaded)
        assert.are.equal("archive", w.github.calls[2][1])
        assert.are.equal(2, #w.github.calls)
    end)

    it("counts only the downloads left after the moves", function()
        local w = newWorld()
        local files, entries = {}, {}
        for index = 1, 20 do
            local name, content = string.format("Old/N%02d.md", index), "moved " .. index
            w.put(NOTES .. "/" .. name, content)
            files[name] = gitSha(content)
            table.insert(entries, w.entry(string.format("New/N%02d.md", index), content))
        end
        for index = 1, 19 do
            table.insert(entries, w.entry(string.format("Fresh/N%02d.md", index), "fresh " .. index))
        end
        w.saveManifest(files)
        w.tree(entries)

        local result = w.sync()

        assert.are.equal(20, result.moved)
        assert.are.equal(19, result.downloaded)
        assert.are.same({}, calls(w, "archive"))
    end)
end)

describe("sync without a token", function()
    local function world(count, heavy)
        local w = newWorld()
        local entries = many(w, count)
        if heavy then
            table.insert(entries, w.entry("video.mp4", "video", 1073741824))
            w.tree(entries)
        end
        w.github.result.commit = COMMIT
        w.github.result.remaining = 59
        return w
    end

    local function kinds(w)
        local found = {}
        for _, call in ipairs(w.github.calls) do
            table.insert(found, call[1])
        end
        return table.concat(found, " ")
    end

    it("downloads files by the commit and spends no requests of the API on them", function()
        local w = world(2)

        assert.are.same(summary({ anonymous = true, downloaded = 2 }), w.sync())
        assert.are.equal("tree raw raw", kinds(w))
        assert.are.same({ "raw", "artengin/notes", COMMIT, "N01.md" }, { unpack(w.github.calls[2], 1, 4) })
        assert.are.equal("note 1", w.read(NOTES .. "/N01.md"))
    end)

    it("takes the files from the API with a token or without the commit", function()
        local token, commit = world(2), world(2)
        token.token, token.reason = "github_pat_x", nil
        commit.github.result.commit = nil

        token.sync()
        commit.sync()

        assert.are.equal("tree blob blob", kinds(token))
        assert.are.equal("tree blob blob", kinds(commit))
    end)

    it("takes no heavy archive for more files than the API has requests left", function()
        local heavy, light = world(100, true), world(100)

        assert.are.equal(100, heavy.sync().downloaded)
        assert.is_nil(kinds(heavy):find("archive"))
        assert.are.equal(100, light.sync().downloaded)
        assert.are.equal("tree archive", kinds(light))
    end)

    it("takes a file from the API when it did not come whole", function()
        local errors = {}
        for _, kind in ipairs({ "timeout", "network", "certificate", "not_found", "moved", "http", "response" }) do
            table.insert(errors, { err = { kind = kind } })
        end
        table.insert(errors, { content = "other text" })
        for _, answer in ipairs(errors) do
            local w = world(3)
            w.raws["N02.md"] = answer

            assert.are.same(summary({ anonymous = true, downloaded = 3 }), w.sync())
            assert.are.equal("tree raw raw blob raw", kinds(w))
            assert.are.equal("note 2", w.read(NOTES .. "/N02.md"))
        end
    end)

    it("takes the rest from the API after two misses in a row or a refusal", function()
        local misses, refusal, apart = world(4), world(3), world(4)
        misses.raws.any = { err = { kind = "timeout" } }
        refusal.raws.any = { err = { kind = "rate_limit" } }
        apart.raws["N01.md"] = { err = { kind = "timeout" } }
        apart.raws["N03.md"] = { err = { kind = "timeout" } }

        assert.are.equal(4, misses.sync().downloaded)
        assert.are.equal("tree raw blob raw blob blob blob", kinds(misses))
        assert.are.equal(3, refusal.sync().downloaded)
        assert.are.equal("tree raw blob blob blob", kinds(refusal))
        assert.are.equal(4, apart.sync().downloaded)
        assert.are.equal("tree raw blob raw raw blob raw", kinds(apart))
    end)

    it("stops and keeps what it has when the API has no requests left either", function()
        local w = world(3)
        w.raws["N02.md"] = { err = { kind = "rate_limit" } }
        w.github.errors[gitSha("note 2")] = { kind = "rate_limit" }

        local result = w.sync()

        assert.are.same({ kind = "rate_limit" }, result.stop)
        assert.are.equal(1, result.downloaded)
        assert.are.same({ ["N01.md"] = gitSha("note 1") }, w.manifest().files)
    end)

    it("tries the files by the commit again in the next repository", function()
        local w = world(2)
        w.raws.any = { err = { kind = "rate_limit" } }

        w.sync()
        w.raws.any = nil
        w.sync({ notesDir = "/other", manifestPath = "/data/settings/gitnotes.other.manifest" })

        assert.are.equal("tree raw blob blob tree raw raw", kinds(w))
    end)

    it("stops on an error of the disk without a try from the API", function()
        local w = world(2)
        w.raws.any = { err = { kind = "file", detail = "No space left on device" } }

        assert.are.same({ kind = "file", detail = "No space left on device" }, w.sync().stop)
        assert.are.equal("tree raw", kinds(w))
    end)
end)

describe("sync progress and saving", function()
    it("reports progress before every file against the planned count", function()
        local w = newWorld()
        w.put(NOTES .. "/Gone.md", "gone")
        w.put(NOTES .. "/Old.md", "moved")
        w.saveManifest({ ["Gone.md"] = gitSha("gone"), ["Old.md"] = gitSha("moved") })
        w.tree({ w.entry("A.md", "a"), w.entry("New.md", "moved") })

        w.sync()

        assert.are.same({ { 1, 4 }, { 2, 4 }, { 4, 4 } }, w.progress)
    end)

    it("reports progress once when the clock stands and still does every action", function()
        local w = newWorld()
        w.put(NOTES .. "/Gone.md", "gone")
        w.put(NOTES .. "/Old.md", "moved")
        w.saveManifest({ ["Gone.md"] = gitSha("gone"), ["Old.md"] = gitSha("moved") })
        w.tree({ w.entry("A.md", "a"), w.entry("B.md", "b"), w.entry("New.md", "moved") })

        local result = w.sync({
            clock = function()
                return 7
            end,
        })

        assert.are.same({ { 1, 5 } }, w.progress)
        assert.are.same({ 1, 1, 2 }, { result.deleted, result.moved, result.downloaded })
    end)

    it("reports progress only once a second has passed since the last one was shown", function()
        local w = newWorld()
        many(w, 6)

        local result = w.sync({ clock = clockOf({ 0, 0.5, 0.99, 1, 2, 2.5, 3, 3 }) })

        assert.are.same({ { 1, 6 }, { 4, 6 }, { 6, 6 } }, w.progress)
        assert.are.equal(6, result.downloaded)
    end)

    it("does not report progress when there is nothing to do", function()
        local w = newWorld()
        w.put(NOTES .. "/A.md", "a")
        w.saveManifest({ ["A.md"] = gitSha("a") })
        w.tree({ w.entry("A.md", "a") })

        w.sync()

        assert.are.same({}, w.progress)
    end)

    it("stops between files when cancelled and saves what is done", function()
        local w = newWorld()
        local entries = many(w, 3)
        w.cancelAt = 3

        assert.are.same(summary({ anonymous = true, downloaded = 2, stop = { kind = "cancelled" } }), w.sync())
        assert.are.same({ ["N01.md"] = entries[1].sha, ["N02.md"] = entries[2].sha }, w.manifest().files)
        assert.are.equal(3, #w.github.calls)
    end)

    it("stops when cancelled at a shown progress after quiet files", function()
        local w = newWorld()
        local entries = many(w, 4)
        w.cancelAt = 3

        local result = w.sync({ clock = clockOf({ 0, 0.5, 1, 1.5 }) })

        assert.are.same({ { 1, 4 }, { 3, 4 } }, w.progress)
        assert.are.same(summary({ anonymous = true, downloaded = 2, stop = { kind = "cancelled" } }), result)
        assert.are.same({ ["N01.md"] = entries[1].sha, ["N02.md"] = entries[2].sha }, w.manifest().files)
    end)

    it("saves the manifest right after the deletions, before any download", function()
        local w = newWorld()
        w.put(NOTES .. "/Gone.md", "gone")
        w.saveManifest({ ["Gone.md"] = gitSha("gone") })
        w.tree({ w.entry("A.md", "a") })
        w.crashOn = "^blob "

        assert.has_error(function()
            w.sync()
        end)

        assertOrder(w.events, "meta deleted " .. NOTES .. "/Gone.md", "write " .. MANIFEST)
        assert.are.same({}, w.manifest().files)
    end)

    it("saves the manifest every 20 files", function()
        local w = newWorld()
        many(w, 25)
        local saves = 0
        local writeFile = w.fs.writeFile
        w.fs.writeFile = function(path, content)
            local count = select(2, content:gsub("\tN%d%d%.md", ""))
            if path == MANIFEST then
                saves = saves + 1
                assert.are.equal(({ 0, 20, 25 })[saves], count)
            end
            return writeFile(path, content)
        end

        w.sync()

        assert.are.equal(3, saves)
    end)

    it("stops when the manifest cannot be saved", function()
        local w = newWorld()
        many(w, 2)
        w.fs.writeFile = function()
            return nil, "No space left on device"
        end

        local result = w.sync()

        assert.are.same({ kind = "manifest", detail = "No space left on device" }, result.stop)
        assert.are.equal(1, #w.github.calls)
    end)

    it("stops when the saved manifest cannot replace the old one", function()
        local w = newWorld()
        many(w, 1)
        w.refuse("writeFile", "Read-only file system", function(path)
            return path == MANIFEST
        end)

        assert.are.same({ kind = "manifest", detail = "Read-only file system" }, w.sync().stop)
    end)

    it("removes its own leftovers at the start and nothing else", function()
        local w = newWorld()
        w.put(NOTES .. "/.gitnotes-0123.tmp", "left")
        w.put(NOTES .. "/Work/.gitnotes-0123.tmp", "deeper")
        w.put(NOTES .. "/notes.tmp", "user")
        w.put(CACHE .. "/4242.tmp", "left")
        w.put(CACHE .. "/Work/Plan.md", "copy")
        w.put(CACHE .. "/Work/9.tmp", "deeper")
        w.tree({ w.entry("A.md", "a") })

        w.sync()

        assert.is_nil(w.read(NOTES .. "/.gitnotes-0123.tmp"))
        assert.is_nil(w.read(CACHE .. "/4242.tmp"))
        assert.are.equal("deeper", w.read(NOTES .. "/Work/.gitnotes-0123.tmp"))
        assert.are.equal("user", w.read(NOTES .. "/notes.tmp"))
        assert.are.equal("copy", w.read(CACHE .. "/Work/Plan.md"))
        assert.are.equal("deeper", w.read(CACHE .. "/Work/9.tmp"))
    end)
end)

describe("sync after a break", function()
    local function scenario()
        local w = newWorld()
        w.put(NOTES .. "/Gone/Old.md", "gone")
        w.put(NOTES .. "/Gone/Old.sdr", "gone bookmarks")
        w.put(CACHE .. "/Gone/Old.md", "copy")
        w.put(NOTES .. "/Moved.md", "moved")
        w.put(NOTES .. "/Moved.sdr", "moved bookmarks")
        w.put(NOTES .. "/Changed.md", "v1")
        w.put(NOTES .. "/Edited.md", "edited on the reader")
        w.put(NOTES .. "/Same.md", "same")
        w.saveManifest({
            ["Gone/Old.md"] = gitSha("gone"),
            ["Moved.md"] = gitSha("moved"),
            ["Changed.md"] = gitSha("v1"),
            ["Edited.md"] = gitSha("e1"),
            ["Same.md"] = gitSha("same"),
        })
        local entries = {
            w.entry("Changed.md", "v2"),
            w.entry("Edited.md", "e2"),
            w.entry("Same.md", "same"),
            w.entry("Sub/Moved.md", "moved"),
            w.entry("video.md", LFS_POINTER),
        }
        for index = 1, 22 do
            table.insert(entries, w.entry(string.format("New/N%02d.md", index), "new " .. index))
        end
        w.tree(entries)
        return w
    end

    local function withoutSidecars(files)
        local result = {}
        for name, content in pairs(files) do
            if not name:match("%.sdr$") then
                result[name] = content
            end
        end
        return result
    end

    it("ends like an uninterrupted run whatever step the break hits", function()
        local whole = scenario()
        local expected = whole.sync()
        local final = snapshot(whole)
        assert.are.same({ "Edited.md" }, expected.modified)
        assert.are.equal(23, expected.downloaded)
        assert.are.equal(1, expected.moved)

        local steps = breakEverywhere(scenario, function(w, at, crashed)
            local event = w.events[#w.events]
            w.losePower()
            local again = w.sync()
            assert.are.same({ "Edited.md" }, again.modified, at)
            assert.is_nil(again.stop, at)
            if crashed and tostring(event):match("^rename .*/Moved%.md .*/Sub/Moved%.md$") then
                assert.are.same(withoutSidecars(final), withoutSidecars(snapshot(w)), at)
            else
                assert.are.same(final, snapshot(w), at)
            end
        end)
        assert.is_true(steps > 39)
    end)

    it("keeps a note edited on the reader whatever step the power goes out at", function()
        local whole = scenario()
        whole.sync()
        local final = withoutSidecars(snapshot(whole))

        local checked = 0
        breakEverywhere(scenario, function(w, at)
            local settled = true
            for path in pairs(w.stale) do
                settled = settled and not path:match("^" .. NOTES .. "/.*%.md$")
            end
            w.losePower()
            w.loseFolders()
            local again = w.sync()
            assert.is_not_nil(indexOf(again.modified, "Edited.md"), at)
            assert.are.equal("edited on the reader", w.read(NOTES .. "/Edited.md"), at)
            if settled then
                assert.are.same(final, withoutSidecars(snapshot(w)), at)
                checked = checked + 1
            end
        end)
        assert.is_true(checked > 40)
    end)
end)

describe("sync after a break in receiving", function()
    local function notesOf(w)
        local result = {}
        for path, content in pairs(w.files) do
            local name = path:match("^" .. NOTES .. "/(.*%.md)$")
            if name then
                result[name] = content
            end
        end
        return result
    end

    local function push(w, notes)
        local entries = {}
        for path, content in pairs(notes) do
            table.insert(entries, w.entry(path, content))
        end
        table.sort(entries, function(a, b)
            return a.path < b.path
        end)
        w.tree(entries)
    end

    local function synchronized(notes, setup)
        local w = newWorld(setup)
        local files = {}
        for path, content in pairs(notes) do
            w.put(NOTES .. "/" .. path, content)
            files[path] = gitSha(content)
        end
        w.saveManifest(files)
        push(w, notes)
        return w
    end

    local function crash(w, pattern, overrides)
        w.crashOn = pattern
        assert.is_false(pcall(w.sync, overrides))
        w.crashOn = nil
    end

    local function brokenAfterA()
        local w = synchronized({ ["A.md"] = "A1", ["B.md"] = "B1" })
        push(w, { ["A.md"] = "A2", ["B.md"] = "B2" })
        crash(w, "^blob " .. gitSha("B2"))
        return w
    end

    it("receives a note that changed on GitHub again after the break", function()
        local w = brokenAfterA()
        assert.are.equal("A2", w.read(NOTES .. "/A.md"))
        assert.are.equal(gitSha("A1"), w.manifest().files["A.md"])
        push(w, { ["A.md"] = "A3", ["B.md"] = "B2" })

        local result = w.sync()

        assert.are.same({}, result.modified)
        assert.are.same({ ["A.md"] = "A3", ["B.md"] = "B2" }, notesOf(w))
    end)

    it("keeps a note whose folder changed only its case on GitHub", function()
        local steps = breakEverywhere(function()
            local w = synchronized({ ["Work/A.md"] = "a" }, { caseless = true })
            push(w, { ["work/A.md"] = "a" })
            return w
        end, function(w, at)
            w.sync()

            assert.are.equal("a", w.read(NOTES .. "/work/A.md"), at)
        end)
        assert.is_true(steps > 5)
    end)

    it("takes another branch after a break on the first one", function()
        local w = brokenAfterA()
        push(w, { ["A.md"] = "A dev", ["B.md"] = "B dev" })

        local result = w.sync({ branch = "dev" })

        assert.are.same({}, result.modified)
        assert.are.same({ ["A.md"] = "A dev", ["B.md"] = "B dev" }, notesOf(w))
    end)

    it("keeps the bookmarks of notes with the same text moved around a break", function()
        local w = synchronized({ ["Old/A.md"] = "same", ["Old/B.md"] = "same" })
        w.put(NOTES .. "/Old/B.sdr", "bookmarks")
        push(w, { ["New/A.md"] = "same", ["New/B.md"] = "same" })
        crash(w, "^rename " .. NOTES .. "/Old/B%.md")

        w.sync()

        assert.are.same({ ["New/A.md"] = "same", ["New/B.md"] = "same" }, notesOf(w))
        assert.are.equal("bookmarks", w.read(NOTES .. "/New/B.sdr"))
    end)

    it("moves a note back when the first branch returns after a break in the switch", function()
        local w = synchronized({ ["A.md"] = "same", ["K.md"] = "main text" })
        w.put(NOTES .. "/A.sdr", "bookmarks")
        push(w, { ["Sub/A.md"] = "same", ["K.md"] = "dev text" })
        crash(w, "^write " .. MANIFEST .. ".bak", { branch = "dev" })
        assert.are.equal("same", w.read(NOTES .. "/Sub/A.md"))
        push(w, { ["A.md"] = "same", ["K.md"] = "main text" })

        w.sync()

        assert.are.same({ ["A.md"] = "same", ["K.md"] = "main text" }, notesOf(w))
        assert.are.equal("bookmarks", w.read(NOTES .. "/A.sdr"))
    end)

    it("asks about another branch again after a break and a refusal", function()
        local w = synchronized({ ["A.md"] = "same", ["K.md"] = "main text" })
        push(w, { ["Sub/A.md"] = "same", ["K.md"] = "dev text" })
        crash(w, "^meta moved ", { branch = "dev" })
        w.accept = false
        w.sync({ branch = "dev" })

        local result = w.sync({ branch = "dev" })

        assert.are.same({ kind = "declined" }, result.stop)
        assert.are.equal("main text", w.read(NOTES .. "/K.md"))
        assert.are.equal("main", w.manifest().branch)
    end)

    it("leaves no journal after a run that was cancelled or failed on one file", function()
        local stops = {
            function(w)
                w.cancelAt = 2
            end,
            function(w)
                w.github.errors[gitSha("B2")] = { kind = "http" }
            end,
        }
        for _, stopping in ipairs(stops) do
            local w = synchronized({ ["A.md"] = "A1", ["B.md"] = "B1" })
            push(w, { ["A.md"] = "A2", ["B.md"] = "B2" })
            stopping(w)

            w.sync()

            assert.is_truthy(indexOf(w.events, "write " .. JOURNAL))
            assert.are.equal("A2", w.read(NOTES .. "/A.md"))
            assert.are.equal("B1", w.read(NOTES .. "/B.md"))
            assert.is_nil(w.read(JOURNAL))
        end
    end)

    it("keeps the journal while the manifest cannot be written", function()
        local w = synchronized({ ["A.md"] = "A1" })
        push(w, { ["A.md"] = "A2" })
        local isFull = true
        w.refuse("writeFile", "No space left on device", function(path, text)
            return isFull and path == MANIFEST .. ".bak" and text:find(gitSha("A2"), 1, true) ~= nil
        end)

        assert.are.equal("manifest", w.sync().stop.kind)
        assert.are.equal("A2", w.read(NOTES .. "/A.md"))
        assert.is_truthy(w.read(JOURNAL))

        isFull = false
        push(w, { ["A.md"] = "A3" })
        local result = w.sync()

        assert.are.same({}, result.modified)
        assert.are.equal("A3", w.read(NOTES .. "/A.md"))
        assert.is_nil(w.read(JOURNAL))
    end)

    for name, count in pairs({ ["one by one"] = 3, ["from an archive"] = 22 }) do
        it("ends equal to GitHub wherever the break hits, receiving " .. name, function()
            local first = { ["Moved.md"] = "moved", ["Gone.md"] = "gone" }
            local second = { ["Sub/Moved.md"] = "moved", ["New.md"] = "new" }
            local third = { ["Sub/Moved.md"] = "moved again" }
            for index = 1, count do
                local path = string.format("U%02d.md", index)
                first[path], second[path], third[path] = "one " .. index, "two " .. index, "three " .. index
            end

            local steps = breakEverywhere(function()
                local w = synchronized(first)
                push(w, second)
                return w
            end, function(w, at)
                push(w, third)

                local result = w.sync()

                assert.are.same({}, result.modified, at)
                assert.are.same(third, notesOf(w), at)
                assert.is_nil(w.read(JOURNAL), at)
            end)
            assert.is_true(steps > 20)
        end)
    end

    it("stops before the first change when the journal cannot be written", function()
        local w = synchronized({ ["A.md"] = "A1", ["Gone.md"] = "gone" })
        push(w, { ["A.md"] = "A2" })
        w.refuse("writeFile", "No space left on device", function(path)
            return path == JOURNAL
        end)

        local result = w.sync()

        assert.are.same({ kind = "manifest", detail = "No space left on device" }, result.stop)
        assert.are.same({ ["A.md"] = "A1", ["Gone.md"] = "gone" }, notesOf(w))
    end)

    it("flushes the journal to the disk before the first change of the notes", function()
        local w = synchronized({ ["A.md"] = "A1", ["Gone.md"] = "gone" })
        push(w, { ["A.md"] = "A2" })

        w.sync()

        local written = indexOf(w.events, "write " .. JOURNAL)
        assert.are.equal("flush disk", w.events[written + 1])
        assertOrder(w.events, "write " .. JOURNAL, "meta deleted " .. NOTES .. "/Gone.md")
    end)

    it("stops and keeps the journal when the manifest cannot catch up", function()
        local w = brokenAfterA()
        push(w, { ["A.md"] = "A3", ["B.md"] = "B2" })
        local copies = 0
        w.refuse("writeFile", "No space left on device", function(path)
            local isCopy = path == MANIFEST .. ".bak"
            copies = copies + (isCopy and 1 or 0)
            return isCopy and copies == 1
        end)

        local result = w.sync()

        assert.are.same({ kind = "manifest", detail = "No space left on device" }, result.stop)
        assert.are.equal("A2", w.read(NOTES .. "/A.md"))
        assert.is_truthy(w.read(JOURNAL))
    end)

    it("ends equal to GitHub after a second break at any step", function()
        local third = { ["A.md"] = "A4", ["B.md"] = "B4" }
        local steps = breakEverywhere(function()
            local w = brokenAfterA()
            push(w, { ["A.md"] = "A3", ["B.md"] = "B3" })
            w.steps = 0
            return w
        end, function(w, at)
            push(w, third)

            local result = w.sync()

            assert.are.same({}, result.modified, at)
            assert.are.same(third, notesOf(w), at)
        end)
        assert.is_true(steps > 10)
    end)

    it("finishes a first run that broke at any step", function()
        local notes = { ["A.md"] = "A1", ["Work/B.md"] = "B1" }
        local steps = breakEverywhere(function()
            local w = newWorld()
            push(w, notes)
            return w
        end, function(w, at)
            local result = w.sync()

            assert.is_nil(result.stop, at)
            assert.are.same(notes, notesOf(w), at)
            assert.is_nil(w.read(JOURNAL), at)
        end)
        assert.is_true(steps > 5)
    end)

    it("ignores a journal that was cut short", function()
        local w = brokenAfterA()
        w.put(JOURNAL, w.read(JOURNAL):sub(1, -5))
        push(w, { ["A.md"] = "A3", ["B.md"] = "B2" })

        local result = w.sync()

        assert.is_nil(result.stop)
        assert.are.same({ "A.md" }, result.modified)
        assert.are.same({ ["A.md"] = "A2", ["B.md"] = "B2" }, notesOf(w))
        assert.is_nil(w.read(JOURNAL))
    end)

    it("receives a note after a break that also spoiled the manifest", function()
        local w = brokenAfterA()
        w.put(MANIFEST, "")
        push(w, { ["A.md"] = "A3", ["B.md"] = "B2" })

        local result = w.sync()

        assert.are.same({}, result.modified)
        assert.are.same({ ["A.md"] = "A3", ["B.md"] = "B2" }, notesOf(w))
    end)

    it("no longer skips a file that left LFS before the break", function()
        local w = synchronized({ ["B.md"] = "B1" })
        push(w, { ["A.md"] = LFS_POINTER, ["B.md"] = "B1" })
        assert.are.same({ { path = "A.md", reason = "lfs" } }, w.sync().skipped)
        push(w, { ["A.md"] = "A1", ["B.md"] = "B2" })
        crash(w, "^blob " .. gitSha("B2"))
        assert.are.equal("A1", w.read(NOTES .. "/A.md"))

        local result = w.sync()

        assert.are.same({}, result.skipped)
        assert.are.same({ ["A.md"] = "A1", ["B.md"] = "B2" }, notesOf(w))
    end)

    it("leaves alone a note edited on the reader after the break", function()
        local w = brokenAfterA()
        w.put(NOTES .. "/A.md", "A2 edited")
        push(w, { ["A.md"] = "A3", ["B.md"] = "B2" })

        local result = w.sync()

        assert.are.same({ "A.md" }, result.modified)
        assert.are.equal("A2 edited", w.read(NOTES .. "/A.md"))
        assert.are.equal(gitSha("A1"), w.manifest().files["A.md"])
    end)
end)

describe("Sync.runAll", function()
    local function repository(name, folder, token)
        local reason
        if not token then
            reason = "missing"
        end
        return {
            repository = name,
            branch = "main",
            notesDir = NOTES .. "/" .. folder,
            manifestPath = "/data/settings/gitnotes." .. folder .. ".manifest",
            cacheDir = CACHE .. "/" .. folder,
            tokenPath = "/data/settings/gitnotes." .. folder .. ".token",
            token = function()
                return token, reason
            end,
        }
    end

    local function answering(w, answers)
        w.github.tree = function(_, name, branch, token)
            table.insert(w.github.calls, { "tree", name, branch, token })
            local answer = answers[name]
            if answer.throw then
                error(answer.throw, 0)
            end
            return answer.result, answer.err
        end
    end

    local function treeOf(entries)
        return { result = { entries = entries, truncated = false } }
    end

    local function run(w, repositories, overrides)
        local started = {}
        local options = w.options({
            notesDir = NOTES,
            repositories = repositories,
            starting = function(index, count, item)
                table.insert(started, { index, count, item.repository })
                return w.stopAt ~= index
            end,
        })
        for name, value in pairs(overrides or {}) do
            options[name] = value
        end
        return Sync.runAll(options), started
    end

    local function names(list)
        local result = {}
        for _, item in ipairs(list) do
            table.insert(result, item.repository)
        end
        return result
    end

    local function ran(result)
        local list = {}
        for _, done in ipairs(result.results) do
            table.insert(list, done.repository.repository)
        end
        return list
    end

    it("puts README.md of two repositories each into its own folder with its own manifest and token", function()
        local w = newWorld()
        local work = w.entry("README.md", "# Work\n")
        local obsidian = w.entry("README.md", "# Obsidian\n")
        answering(w, { ["artengin/work"] = treeOf({ work }), ["artengin/obsidian"] = treeOf({ obsidian }) })
        local repositories = {
            repository("artengin/work", "work", "ghp_work"),
            repository("artengin/obsidian", "obsidian"),
        }

        local result, started = run(w, repositories)

        assert.are.same({ { 1, 2, "artengin/work" }, { 2, 2, "artengin/obsidian" } }, started)
        assert.is_nil(result.stop)
        assert.are.same({}, result.left)
        assert.are.equal(2, #result.results)
        assert.are.equal(repositories[1], result.results[1].repository)
        assert.are.same(summary({ downloaded = 1, anonymous = false }), result.results[1].summary)
        assert.are.same(summary({ downloaded = 1, anonymous = true }), result.results[2].summary)
        assert.are.equal("# Work\n", w.read(NOTES .. "/work/README.md"))
        assert.are.equal("# Obsidian\n", w.read(NOTES .. "/obsidian/README.md"))
        assert.is_nil(w.read(NOTES .. "/README.md"))
        local workManifest = Manifest.parse(w.read("/data/settings/gitnotes.work.manifest"))
        local obsidianManifest = Manifest.parse(w.read("/data/settings/gitnotes.obsidian.manifest"))
        assert.are.same({ "artengin/work", NOTES .. "/work", { ["README.md"] = work.sha } }, {
            workManifest.repo,
            workManifest.notes,
            workManifest.files,
        })
        assert.are.same({ "artengin/obsidian", NOTES .. "/obsidian", { ["README.md"] = obsidian.sha } }, {
            obsidianManifest.repo,
            obsidianManifest.notes,
            obsidianManifest.files,
        })
        assert.are.same({ "tree", "artengin/work", "main", "ghp_work" }, w.github.calls[1])
        assert.are.same({ "blob", "artengin/work", work.sha, "ghp_work" }, {
            w.github.calls[2][1],
            w.github.calls[2][2],
            w.github.calls[2][3],
            w.github.calls[2][4],
        })
        assert.are.same({ "tree", "artengin/obsidian", "main" }, w.github.calls[3])
        assert.is_nil(w.github.calls[4][4])
    end)

    it("goes on with the next repository after a stop of its own", function()
        for _, err in ipairs({
            { kind = "not_found", repository = "artengin/work", branch = "main" },
            { kind = "rate_limit" },
            { kind = "auth" },
            { kind = "network", detail = "closed" },
        }) do
            local w = newWorld()
            answering(w, {
                ["artengin/work"] = { err = err },
                ["artengin/obsidian"] = treeOf({ w.entry("README.md", "# Obsidian\n") }),
            })

            local result = run(w, { repository("artengin/work", "work"), repository("artengin/obsidian", "obsidian") })

            assert.are.same({ "artengin/work", "artengin/obsidian" }, ran(result))
            assert.are.same(err, result.results[1].summary.stop)
            assert.are.equal(1, result.results[2].summary.downloaded)
            assert.is_nil(result.stop)
            assert.are.same({}, result.left)
        end
    end)

    it("stops the whole run on a stop that the next repositories would meet too", function()
        for _, err in ipairs({
            { kind = "cancelled" },
            { kind = "offline" },
            { kind = "proxy" },
            { kind = "certificate", date = "2026-12-21" },
        }) do
            local w = newWorld()
            answering(w, {
                ["artengin/work"] = { err = err },
                ["artengin/obsidian"] = treeOf({ w.entry("README.md", "# Obsidian\n") }),
            })
            local repositories = {
                repository("artengin/work", "work"),
                repository("artengin/obsidian", "obsidian"),
                repository("artengin/notes", "notes"),
            }

            local result, started = run(w, repositories)

            assert.are.same({ "artengin/work" }, ran(result))
            assert.are.same(err, result.results[1].summary.stop)
            assert.are.same({ repositories[2], repositories[3] }, result.left)
            assert.are.equal(1, #started)
            assert.are.equal(1, #w.github.calls)
        end
    end)

    it("stops the whole run when a repository stops itself by a tap", function()
        local w = newWorld()
        answering(w, {
            ["artengin/work"] = treeOf(many(w, 3)),
            ["artengin/obsidian"] = treeOf({ w.entry("README.md", "# Obsidian\n") }),
        })
        w.cancelAt = 2

        local result = run(w, { repository("artengin/work", "work"), repository("artengin/obsidian", "obsidian") })

        assert.are.same({ kind = "cancelled" }, result.results[1].summary.stop)
        assert.are.same({ "artengin/obsidian" }, names(result.left))
    end)

    it("writes an exception into the result of its repository and goes on", function()
        local w = newWorld()
        answering(w, {
            ["artengin/work"] = { throw = "tree exploded" },
            ["artengin/obsidian"] = treeOf({ w.entry("README.md", "# Obsidian\n") }),
        })

        local result = run(w, { repository("artengin/work", "work"), repository("artengin/obsidian", "obsidian") })

        assert.are.same({ "artengin/work", "artengin/obsidian" }, ran(result))
        assert.are.equal("tree exploded", result.results[1].error)
        assert.is_nil(result.results[1].summary)
        assert.are.equal(1, result.results[2].summary.downloaded)
        assert.are.equal("# Obsidian\n", w.read(NOTES .. "/obsidian/README.md"))
    end)

    it("stops before the next repository when the start of it says so", function()
        local w = newWorld()
        answering(w, {
            ["artengin/work"] = treeOf({ w.entry("README.md", "# Work\n") }),
            ["artengin/obsidian"] = treeOf({ w.entry("README.md", "# Obsidian\n") }),
        })
        w.stopAt = 2
        local repositories = {
            repository("artengin/work", "work"),
            repository("artengin/obsidian", "obsidian"),
            repository("artengin/notes", "notes"),
        }

        local result, started = run(w, repositories)

        assert.are.same({ kind = "cancelled" }, result.stop)
        assert.are.same({ "artengin/work" }, ran(result))
        assert.are.same({ repositories[2], repositories[3] }, result.left)
        assert.are.equal(2, #started)
        assert.is_nil(w.read(NOTES .. "/obsidian/README.md"))
    end)

    it("checks the network and the notes folder once, before any request", function()
        local w = newWorld()
        answering(w, {})
        w.online = false
        local repositories = { repository("artengin/work", "work"), repository("artengin/obsidian", "obsidian") }

        local result, started = run(w, repositories)

        assert.are.same({ kind = "offline" }, result.stop)
        assert.are.same({}, result.results)
        assert.are.same(repositories, result.left)
        assert.are.same({}, started)
        assert.are.same({}, w.github.calls)

        w.online = true
        w.put("/mnt/ext1", "a file")
        result = run(w, repositories, { notesDir = "/mnt/ext1/gitnotes" })

        assert.are.same({ kind = "notes", reason = "create", dir = "/mnt/ext1/gitnotes" }, result.stop)
        assert.are.same(repositories, result.left)
        assert.are.same({}, w.github.calls)

        w.mkdirs("/data")
        result = run(w, repositories, { notesDir = "/" })

        assert.are.same({ kind = "notes", reason = "data", dir = "/" }, result.stop)
        assert.are.same({}, w.github.calls)
    end)

    it("removes the temporary files v0.1.0 left in the notes folder and keeps the notes beside them", function()
        local w = newWorld()
        answering(w, { ["artengin/work"] = treeOf({ w.entry("README.md", "# Work\n") }) })
        for _, name in ipairs({ ".gitnotes-archive.tmp", ".gitnotes-0123abc.tmp", ".gitnotes-ideas.md", "Old.tmp" }) do
            w.put(NOTES .. "/" .. name, "x")
        end

        run(w, { repository("artengin/work", "work") })

        assert.is_nil(w.read(NOTES .. "/.gitnotes-archive.tmp"))
        assert.is_nil(w.read(NOTES .. "/.gitnotes-0123abc.tmp"))
        assert.are.equal("x", w.read(NOTES .. "/.gitnotes-ideas.md"))
        assert.are.equal("x", w.read(NOTES .. "/Old.tmp"))
    end)

    it("runs nothing for an empty list", function()
        local w = newWorld()

        local result = run(w, {})

        assert.are.same({ results = {}, left = {} }, result)
        assert.are.same({}, w.github.calls)
    end)
end)
