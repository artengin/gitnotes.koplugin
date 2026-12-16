local GitHub = require("gitnotes/github")

local Plan = {}

local function byPath(a, b)
    return a.path < b.path
end

local function byEntryPath(a, b)
    return a.entry.path < b.entry.path
end

local function repositoryKey(repository)
    return (GitHub.repositoryName(repository) or repository):lower()
end

local function isAnotherSource(manifest, source)
    return manifest ~= nil
        and (repositoryKey(manifest.repo) ~= repositoryKey(source.repo) or manifest.branch ~= source.branch)
end

function Plan.build(entries, manifest, source, exists)
    local files = manifest and manifest.files or {}
    local actions, downloads, listed = {}, {}, {}
    for _, entry in ipairs(entries) do
        listed[entry.path] = true
        if files[entry.path] ~= entry.sha or not exists(entry.path) then
            table.insert(downloads, { kind = "download", entry = entry })
        end
    end
    for path in pairs(files) do
        if not listed[path] then
            table.insert(actions, { kind = "delete", path = path })
        end
    end
    table.sort(actions, byPath)
    table.sort(downloads, byEntryPath)
    for _, download in ipairs(downloads) do
        table.insert(actions, download)
    end
    return { actions = actions, confirm = isAnotherSource(manifest, source) and next(files) ~= nil }
end

return Plan
