local GitHub = require("gitnotes/github")
local Paths = require("gitnotes/paths")
local byPath = require("gitnotes/text").byPath

local Plan = {}

local function repositoryKey(repository)
    return (GitHub.repositoryName(repository) or repository):lower()
end

function Plan.isAnotherSource(manifest, source)
    return manifest ~= nil
        and next(manifest.files) ~= nil
        and (repositoryKey(manifest.repo) ~= repositoryKey(source.repo) or manifest.branch ~= source.branch)
end

local function presentFirst(paths, exists)
    local present, absent = {}, {}
    for _, path in ipairs(paths) do
        table.insert(exists({ path = path, size = 0 }) and present or absent, path)
    end
    for _, path in ipairs(absent) do
        table.insert(present, path)
    end
    return present
end

local function paired(files, gone, missing)
    local sources = {}
    for _, path in ipairs(gone) do
        if not Paths.unsafe(path) then
            local sha = files[path]
            sources[sha] = sources[sha] or {}
            table.insert(sources[sha], path)
        end
    end
    local moves, downloads, used = {}, {}, {}
    for _, entry in ipairs(missing) do
        local from = sources[entry.sha] and table.remove(sources[entry.sha], 1)
        if from then
            used[from] = true
            table.insert(moves, { from = from, entry = entry })
        else
            table.insert(downloads, entry)
        end
    end
    local deletes = {}
    for _, path in ipairs(gone) do
        if not used[path] then
            table.insert(deletes, path)
        end
    end
    return deletes, moves, downloads
end

function Plan.build(entries, manifest, source, exists, held)
    local files = manifest and manifest.files or {}
    local gone, missing, listed = {}, {}, {}
    for _, entry in ipairs(entries) do
        listed[entry.path] = true
        if (files[entry.path] ~= entry.sha or not exists(entry)) and not held(entry.path) then
            table.insert(missing, entry)
        end
    end
    for path in pairs(files) do
        if not listed[path] and not held(path) then
            table.insert(gone, path)
        end
    end
    table.sort(gone)
    table.sort(missing, byPath)
    local plan = { total = #gone + #missing, confirm = Plan.isAnotherSource(manifest, source) }
    plan.deletes, plan.moves, plan.downloads = paired(files, presentFirst(gone, exists), missing)
    return plan
end

return Plan
