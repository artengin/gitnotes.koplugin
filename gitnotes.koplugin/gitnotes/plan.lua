local GitHub = require("gitnotes/github")
local Paths = require("gitnotes/paths")
local byPath = require("gitnotes/text").byPath

local Plan = {}

local function repositoryKey(repository)
    return (GitHub.repositoryName(repository) or repository):lower()
end

local function isAnotherSource(manifest, source)
    return manifest ~= nil
        and (repositoryKey(manifest.repo) ~= repositoryKey(source.repo) or manifest.branch ~= source.branch)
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

function Plan.build(entries, manifest, source, exists)
    local files = manifest and manifest.files or {}
    local gone, missing, listed = {}, {}, {}
    for _, entry in ipairs(entries) do
        listed[entry.path] = true
        if files[entry.path] ~= entry.sha or not exists(entry) then
            table.insert(missing, entry)
        end
    end
    for path in pairs(files) do
        if not listed[path] then
            table.insert(gone, path)
        end
    end
    table.sort(gone)
    table.sort(missing, byPath)
    local plan = { total = #gone + #missing, confirm = isAnotherSource(manifest, source) and next(files) ~= nil }
    plan.deletes, plan.moves, plan.downloads = paired(files, gone, missing)
    return plan
end

return Plan
