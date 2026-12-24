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

function Notes:edit(note)
    local config, folder = self.config, note.folder
    local manifest = synchronized(self, folder)
    local changes = config:changes(folder)
    local path = manifest and Changes.path(note.relative, manifest.files, changes, self.lower)
    local session, reason
    if not manifest then
        reason = "source"
    elseif Paths.isRefused(path) then
        reason = "name"
    else
        local previous = changes[path]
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
