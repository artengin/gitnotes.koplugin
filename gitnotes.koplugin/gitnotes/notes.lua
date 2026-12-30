local Blob = require("gitnotes/blob")
local Changes = require("gitnotes/changes")
local Files = require("gitnotes/files")
local Manifest = require("gitnotes/manifest")
local Paths = require("gitnotes/paths")
local Plan = require("gitnotes/plan")
local Text = require("gitnotes/text")

local Notes = {}
Notes.__index = Notes

local MARKDOWN = "%.[mM][dD]$"
local SYMBOLS = "[#%^%[%]]"

local function synchronized(notes, folder)
    local config, fs = notes.config, notes.fs
    local entry = config:entry(folder)
    local manifest = Manifest.read(fs, config:manifestPath(folder))
    local isCurrent = manifest
        and manifest.notes == fs.realpath(config:notesPath(folder))
        and not Plan.isAnotherSource(manifest, { repo = entry.repository, branch = entry.branch })
    return isCurrent and manifest or nil
end

local function isOnDisk(notes, root, path, own)
    local fs, lower = notes.fs, notes.lower
    local dir = Text.dirname(root .. "/" .. path)
    local wanted = lower(path:match("[^/]+$"))
    local found = false
    if fs.mode(dir) == "directory" then
        for name in fs.dir(dir) do
            found = found or name ~= own and lower(name) == wanted
        end
    end
    return found
end

local function isTaken(notes, manifest, changes, path, wanted, file)
    local lower = notes.lower
    local name = lower(wanted)
    local change = changes[path]
    local mine = { [path] = true, [change and change.from or path] = true }
    local taken = isOnDisk(notes, manifest.notes, wanted, file:match("[^/]+$"))
    for other in pairs(manifest.files) do
        taken = taken or lower(other) == name and not mine[other]
    end
    for other, mark in pairs(changes) do
        taken = taken or other ~= path and (lower(other) == name or mark.from ~= nil and lower(mark.from) == name)
    end
    return taken
end

local function relocated(notes, note, path, wanted, manifest)
    local config, folder = notes.config, note.folder
    local previous = config:changes(folder)[path]
    local origin = previous and previous.from or path
    local isOnGitHub = manifest.files[origin] ~= nil or previous ~= nil and previous.sent ~= nil
    local mark = Changes.named(previous, wanted ~= origin and isOnGitHub and origin or nil, config:entry(folder).commit)
    if
        not mark.from
        and not Changes.state(mark, Blob.known(notes, manifest.notes, note.relative, manifest.files[wanted]))
    then
        mark = nil
    end
    local file = Text.dirname(note.file) .. "/" .. wanted:match("[^/]+$")
    config:mark(folder, wanted, mark)
    if Files.move(notes, note.file, file, "rename") then
        if previous then
            config:mark(folder, path, nil)
        end
        notes.fs.remove(config:cachePath(folder) .. "/" .. note.relative)
    else
        config:mark(folder, wanted, nil)
        file = nil
    end
    return file
end

local function planned(notes, note, name)
    local manifest = synchronized(notes, note.folder)
    local changes = notes.config:changes(note.folder)
    local path = manifest and Changes.path(note.relative, manifest.files, changes, notes.lower)
    local current = path and (manifest.files[path] or changes[path]) and path:match("[^/]+" .. MARKDOWN)
    local plan, reason
    if not current then
        reason = "unknown"
    else
        local typed = name:gsub(MARKDOWN, "") .. current:match(MARKDOWN)
        local wanted = path:sub(1, #path - #current) .. typed
        if typed == current then
            reason = "same"
        elseif name:find("/") or Paths.isRefused(wanted) then
            reason = "name"
        elseif typed:find(SYMBOLS) then
            reason = "symbols"
        elseif isTaken(notes, manifest, changes, path, wanted, note.file) then
            reason = "taken"
        else
            plan = { path = path, wanted = wanted, manifest = manifest }
        end
    end
    return plan, reason
end

function Notes.new(options)
    return setmetatable(options, Notes)
end

function Notes:check(note)
    local manifest = synchronized(self, note.folder)
    local path, reason
    if not manifest then
        reason = "source"
    else
        path = Changes.path(note.relative, manifest.files, self.config:changes(note.folder), self.lower)
        if Paths.isRefused(path) then
            path, reason = nil, "name"
        end
    end
    return path, reason, manifest
end

function Notes:edit(note)
    local config, folder = self.config, note.folder
    local path, reason = self:check(note)
    local session
    if path then
        local previous = config:changes(folder)[path]
        session = {
            file = note.file,
            folder = folder,
            path = path,
            previous = previous,
            sha = Blob.file(self, note.file),
        }
        config:mark(folder, path, Changes.edited(previous, config:entry(folder).commit))
    end
    return session, reason
end

function Notes:delete(note)
    local config, fs, folder = self.config, self.fs, note.folder
    local path, reason, manifest = self:check(note)
    local ok, detail
    if path then
        self.metadata.deleted(note.file)
        ok, detail = fs.remove(note.file)
        reason = not ok and "file" or nil
    end
    if ok then
        local previous = config:changes(folder)[path]
        local at = previous and previous.from or path
        local base = not manifest.lfs[at] and manifest.files[at]
        config:move(folder, path, at, Changes.deleted(previous, base, config:entry(folder).commit))
        fs.remove(config:cachePath(folder) .. "/" .. note.relative)
    end
    return ok, reason, detail
end

function Notes:refusal(note, name)
    return select(2, planned(self, note, name))
end

function Notes:rename(note, name)
    local plan, reason = planned(self, note, name)
    local file
    if plan then
        file = relocated(self, note, plan.path, plan.wanted, plan.manifest)
        reason = not file and "file" or nil
    end
    return file, reason
end

function Notes:create(place, name)
    local config, folder = self.config, place.folder
    local manifest = synchronized(self, folder)
    local typed = (place.relative .. "/" .. name:gsub("%.[mM][dD]$", "") .. ".md"):gsub("^/", "")
    local session, reason, detail
    if not manifest then
        reason = "source"
    elseif name:find("/") or Paths.isRefused(typed) then
        reason = "name"
    elseif name:find(SYMBOLS) then
        reason = "symbols"
    else
        local changes = config:changes(folder)
        local path = Changes.path(typed, manifest.files, changes, self.lower)
        local previous = changes[path]
        local file = manifest.notes .. "/" .. path
        local isDeleted = previous ~= nil and previous.kind == "deleted"
        if
            manifest.files[path] and not isDeleted
            or previous and previous.from
            or isOnDisk(self, manifest.notes, path)
        then
            reason = "taken"
        else
            local ok
            ok, detail = self.fs.writeFile(file, "")
            reason = not ok and "file" or nil
        end
        if not reason then
            session = { file = file, folder = folder, path = path, previous = previous, isNew = true }
            config:mark(folder, path, Changes.edited(previous, config:entry(folder).commit))
        end
    end
    return session, reason, detail
end

function Notes:unsent(folder)
    local config, fs = self.config, self.fs
    local root = config:notesPath(folder)
    local manifest = Manifest.read(fs, config:manifestPath(folder))
    local files = manifest and manifest.files or {}
    local list, idle = {}, {}
    for path, change in pairs(config:changes(folder)) do
        local state = Changes.state(change, Blob.known(self, root, path, files[path]))
        table.insert(state and list or idle, { path = path, state = state, from = state and change.from or nil })
    end
    for _, item in ipairs(idle) do
        config:mark(folder, item.path, nil)
    end
    table.sort(list, Text.byPath)
    return list
end

function Notes:cancel(folder, path)
    local config = self.config
    local changes = config:changes(folder)
    local change = changes[path]
    local reason
    if not change.from then
        config:mark(folder, path, Changes.restored(change))
    else
        local manifest = synchronized(self, folder)
        if not manifest then
            reason = "source"
        elseif isTaken(self, manifest, changes, path, change.from, path) then
            reason = "taken"
        else
            local note = { folder = folder, relative = path, file = manifest.notes .. "/" .. path }
            reason = not relocated(self, note, path, change.from, manifest) and "file" or nil
        end
    end
    return not reason or nil, reason
end

function Notes:finish(session)
    local fs, file = self.fs, session.file
    local isEmpty = (fs.size(file) or 0) == 0
    local result = "changed"
    if session.isNew and isEmpty then
        result = "discarded"
        fs.remove(file)
    elseif Blob.file(self, file) == session.sha then
        result = "same"
    elseif isEmpty then
        result = "empty"
    end
    if result == "changed" then
        fs.flush(file)
    else
        local previous = session.previous
        local isKept = result ~= "empty" or previous ~= nil and previous.from ~= nil
        self.config:mark(session.folder, session.path, isKept and previous or nil)
    end
    return result
end

return Notes
