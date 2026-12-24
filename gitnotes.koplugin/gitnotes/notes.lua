local Blob = require("gitnotes/blob")
local Changes = require("gitnotes/changes")
local Manifest = require("gitnotes/manifest")
local Paths = require("gitnotes/paths")
local Plan = require("gitnotes/plan")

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

function Notes:finish(session)
    local fs, file = self.fs, session.file
    local result = "changed"
    if Blob.file(self, file) == session.sha then
        result = "same"
    elseif (fs.size(file) or 0) == 0 then
        result = "empty"
    end
    if result == "changed" then
        fs.flush(file)
    else
        self.config:mark(session.folder, session.path, result == "same" and session.previous or nil)
    end
    return result
end

return Notes
