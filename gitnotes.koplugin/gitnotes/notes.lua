local Blob = require("gitnotes/blob")
local Changes = require("gitnotes/changes")
local Manifest = require("gitnotes/manifest")
local Paths = require("gitnotes/paths")
local Plan = require("gitnotes/plan")
local Text = require("gitnotes/text")

local Notes = {}
Notes.__index = Notes

local function synchronized(notes, folder)
    local config, fs = notes.config, notes.fs
    local entry = config:entry(folder)
    local manifest = Manifest.read(fs, config:manifestPath(folder))
    local isCurrent = manifest
        and manifest.notes == fs.realpath(config:notesPath(folder))
        and not Plan.isAnotherSource(manifest, { repo = entry.repository, branch = entry.branch })
    return isCurrent and manifest or nil
end

local function isOnDisk(notes, root, path)
    local fs, lower = notes.fs, notes.lower
    local dir = Text.dirname(root .. "/" .. path)
    local wanted = lower(path:match("[^/]+$"))
    local found = false
    if fs.mode(dir) == "directory" then
        for name in fs.dir(dir) do
            found = found or lower(name) == wanted
        end
    end
    return found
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
        local base = not manifest.lfs[path] and manifest.files[path]
        local previous = config:changes(folder)[path]
        config:mark(folder, path, Changes.deleted(previous, base, config:entry(folder).commit))
        fs.remove(config:cachePath(folder) .. "/" .. note.relative)
    end
    return ok, reason, detail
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
    else
        local changes = config:changes(folder)
        local path = Changes.path(typed, manifest.files, changes, self.lower)
        local previous = changes[path]
        local file = manifest.notes .. "/" .. path
        local isDeleted = previous ~= nil and previous.kind == "deleted"
        if manifest.files[path] and not isDeleted or isOnDisk(self, manifest.notes, path) then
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
    local manifest = Manifest.read(fs, config:manifestPath(folder))
    local files = manifest and manifest.files or {}
    local root = config:notesPath(folder)
    local isHidden = fs.realpath(root) == nil
    local list, idle = {}, {}
    for path, change in pairs(config:changes(folder)) do
        local file = root .. "/" .. path
        local isPresent = fs.mode(file) == "file"
        local state = Changes.state(change, {
            base = files[path],
            file = isPresent and (Blob.file(self, file) or "") or nil,
            empty = isPresent and fs.size(file) == 0,
            hidden = isHidden,
        })
        table.insert(state and list or idle, { path = path, state = state })
    end
    for _, item in ipairs(idle) do
        config:mark(folder, item.path, nil)
    end
    table.sort(list, Text.byPath)
    return list
end

function Notes:cancel(folder, path)
    self.config:mark(folder, path, Changes.restored(self.config:changes(folder)[path]))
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
        self.config:mark(session.folder, session.path, result ~= "empty" and session.previous or nil)
    end
    return result
end

return Notes
