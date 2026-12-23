local GitHub = require("gitnotes/github")
local Manifest = require("gitnotes/manifest")
local Paths = require("gitnotes/paths")
local Plan = require("gitnotes/plan")
local Text = require("gitnotes/text")

local withSlash, startsWith, dirname, byPath = Text.withSlash, Text.startsWith, Text.dirname, Text.byPath

local Sync = {}
Sync.__index = Sync

local CHUNK = 65536
local SAVE_EVERY = 20
local ARCHIVE_FROM = 20
local REQUEST_WEIGHT = 1048576
local RAW_MISSES = 2
local BACKUP = ".bak"
local ARCHIVE_NAME = ".gitnotes-archive.tmp"
local MEGABYTE = 1048576
local LFS_SIZE = 1024
local PROGRESS_EVERY = 1
local LFS_PREFIX = "version https://git-lfs.github.com/spec/v1"
local FILE_ERRORS = { http = true }
local STOP_ALL = { cancelled = true, offline = true, proxy = true, certificate = true }
local NOTES_TEMPORARY = "^%.gitnotes%-.+%.tmp$"
local CACHE_TEMPORARY = "%.tmp$"

local function extension(path)
    return path:match("(%.[^./]*)$") or ""
end

local function readAll(fs, path)
    local content
    local file = fs.open(path, "rb")
    if file then
        content = file:read("*a")
        file:close()
    end
    return content
end

local function blobSha(sync, path)
    local fs = sync.fs
    local size = fs.size(path)
    local file = size and fs.open(path, "rb")
    local result
    if file then
        local append = sync.sha1()
        append("blob " .. size .. "\0")
        local chunk = file:read(CHUNK)
        while chunk do
            append(chunk)
            chunk = file:read(CHUNK)
        end
        file:close()
        result = append()
    end
    return result
end

local function isEmpty(fs, path)
    return fs.size(path) == 0
end

local function record(current, path, sha, lfs)
    current.files[path] = sha
    current.lfs[path] = lfs or nil
end

local function forget(current, path)
    current.files[path] = nil
    current.lfs[path] = nil
end

local function prune(fs, root, dir)
    local at = dir
    while at and fs.rmdir(root .. "/" .. at) do
        at = dirname(at)
    end
end

local function dropCopy(sync, path)
    sync.fs.remove(sync.cacheDir .. "/" .. path)
    prune(sync.fs, sync.cacheDir, dirname(path))
end

local function withdrawn(fs, path)
    local ok = fs.remove(path)
    if ok then
        fs.flushDisk()
    end
    return ok
end

local function saved(sync, job)
    local fs = sync.fs
    local text = Manifest.serialize(job.current)
    local ok, err = true, nil
    if text ~= job.unchanged then
        fs.flushDisk()
        ok, err = fs.writeFile(sync.manifestPath .. BACKUP, text)
        if ok then
            fs.flushDisk()
            ok, err = fs.writeFile(sync.manifestPath, text)
        end
    end
    return not ok and { kind = "manifest", detail = err } or nil
end

local function recalled(sync)
    local fs = sync.fs
    local text = readAll(fs, sync.manifestPath)
    local manifest = Manifest.parse(text)
    local ok, err = true, nil
    if not manifest then
        text = readAll(fs, sync.manifestPath .. BACKUP)
        manifest = Manifest.parse(text)
        if manifest then
            ok, err = fs.writeFile(sync.manifestPath, text)
        end
    end
    return manifest, text, not ok and { kind = "manifest", detail = err } or nil
end

local function cleanup(fs, places)
    for _, place in ipairs(places) do
        local names = {}
        if fs.mode(place[1]) == "directory" then
            for name in fs.dir(place[1]) do
                if name:match(place[2]) then
                    table.insert(names, name)
                end
            end
        end
        for _, name in ipairs(names) do
            fs.remove(place[1] .. "/" .. name)
        end
    end
end

local function removed(sync, job, path, present)
    local fs = sync.fs
    local full = job.notes .. "/" .. path
    sync.metadata.deleted(full)
    local ok = not present or fs.remove(full)
    if ok then
        dropCopy(sync, path)
        prune(fs, job.notes, dirname(path))
    end
    return ok
end

local function delete(sync, job, path)
    local fs, current, summary = sync.fs, job.current, job.summary
    local full = job.notes .. "/" .. path
    job.done = job.done + 1
    if Paths.unsafe(path) or current.lfs[path] then
        forget(current, path)
    else
        local present = fs.mode(full) == "file"
        if present and not isEmpty(fs, full) and blobSha(sync, full) ~= current.files[path] then
            table.insert(summary.modified, path)
        elseif removed(sync, job, path, present) then
            forget(current, path)
            summary.deleted = summary.deleted + 1
        else
            table.insert(summary.undeleted, path)
        end
    end
end

local function renamed(sync, from, to, middle)
    local fs = sync.fs
    local hops = { from, to }
    if middle then
        hops = { from, middle, to }
    end
    local ok = fs.makePath(dirname(to))
    local at = 1
    while ok and at < #hops do
        ok = fs.rename(hops[at], hops[at + 1])
        if ok then
            sync.metadata.moved(hops[at], hops[at + 1])
            at = at + 1
        end
    end
    if at > 1 and not ok and fs.rename(hops[at], from) then
        sync.metadata.moved(hops[at], from)
    end
    return ok
end

local function relocate(sync, job, move, later)
    local fs, entry = sync.fs, move.entry
    local from, to = job.notes .. "/" .. move.from, job.notes .. "/" .. entry.path
    local caseOnly = sync.lower(move.from) == sync.lower(entry.path)
    local movable = fs.mode(from) == "file" and (caseOnly or fs.mode(to) == nil)
    local damaged = movable and entry.size > 0 and isEmpty(fs, from)
    if movable and (damaged or blobSha(sync, from) == entry.sha) then
        local middle = caseOnly and dirname(from) .. "/.gitnotes-" .. entry.sha .. extension(entry.path) or nil
        local moved = renamed(sync, from, to, middle)
        if moved then
            dropCopy(sync, move.from)
            prune(fs, job.notes, dirname(move.from))
            forget(job.current, move.from)
            record(job.current, entry.path, entry.sha)
        end
        if moved and damaged then
            job.done = job.done + 1
            table.insert(later, entry)
        elseif moved then
            job.done = job.done + 2
            job.summary.moved = job.summary.moved + 1
        else
            job.done = job.done + 2
            table.insert(job.summary.failed, entry.path)
        end
    else
        delete(sync, job, move.from)
        table.insert(later, entry)
    end
end

local function temporaryOf(job, entry)
    return job.notes .. "/.gitnotes-" .. entry.sha .. ".tmp"
end

local function whole(sync, entry, temporary)
    return sync.fs.size(temporary) == entry.size and blobSha(sync, temporary) == entry.sha
end

local function settled(sync, job, entry, existing, temporary)
    local fs, summary = sync.fs, job.summary
    local full = job.notes .. "/" .. entry.path
    local placed = false
    if entry.size < LFS_SIZE and startsWith(readAll(fs, temporary) or "", LFS_PREFIX) then
        if not existing or removed(sync, job, entry.path, true) then
            record(job.current, entry.path, entry.sha, true)
        else
            table.insert(summary.undeleted, entry.path)
        end
    else
        placed = fs.makePath(dirname(full))
            and fs.flush(temporary)
            and (not existing or withdrawn(fs, full))
            and fs.rename(temporary, full)
        if placed then
            record(job.current, entry.path, entry.sha)
            summary.downloaded = summary.downloaded + 1
        else
            table.insert(summary.failed, entry.path)
        end
    end
    return placed
end

local function fromRaw(sync, job, entry, temporary)
    local ok, err
    if job.commit then
        ok, err = sync.github:raw(sync.repository, job.commit, entry.path, temporary)
        ok = ok and whole(sync, entry, temporary)
        job.misses = ok and 0 or job.misses + 1
        if job.misses == RAW_MISSES or err and err.kind == "rate_limit" then
            job.commit = nil
        end
    end
    return ok, err
end

local function fromApi(sync, job, entry, temporary)
    local ok, err = sync.github:blob(sync.repository, entry.sha, job.token, temporary)
    return ok and whole(sync, entry, temporary), err
end

local function fetched(sync, job, entry, existing)
    local temporary = temporaryOf(job, entry)
    local ok, err = fromRaw(sync, job, entry, temporary)
    if not ok and not (err and err.kind == "file") then
        ok, err = fromApi(sync, job, entry, temporary)
    end
    local placed, stop = false, nil
    if ok then
        placed = settled(sync, job, entry, existing, temporary)
    elseif not err or FILE_ERRORS[err.kind] then
        table.insert(job.summary.failed, entry.path)
    else
        stop = err
    end
    if not placed then
        sync.fs.remove(temporary)
    end
    return stop
end

local function extracted(reader, key)
    return function(sync, job, entry, existing)
        local temporary = temporaryOf(job, entry)
        local missed = not (reader:extractToPath(key, temporary) and whole(sync, entry, temporary))
        local placed = not missed and settled(sync, job, entry, existing, temporary)
        if not placed then
            sync.fs.remove(temporary)
        end
        return nil, missed
    end
end

local function knownSha(sync, job, path)
    local other = job.lowered[sync.lower(path)]
    return job.current.files[path] or (other and job.current.files[other])
end

local function download(sync, job, entry, fetch)
    local fs, current = sync.fs, job.current
    local full = job.notes .. "/" .. entry.path
    local stop, missed
    local existing = fs.mode(full) == "file" and blobSha(sync, full)
    local known = existing and knownSha(sync, job, entry.path)
    if existing == entry.sha then
        record(current, entry.path, entry.sha)
    elseif existing and known and existing ~= known and not isEmpty(fs, full) then
        table.insert(job.summary.modified, entry.path)
    else
        stop, missed = fetch(sync, job, entry, existing)
    end
    return stop, missed
end

local function paired(job, plan)
    local current = job.current
    local deletes, downloads, sources = {}, {}, {}
    for _, action in ipairs(plan.actions) do
        if action.kind == "delete" then
            table.insert(deletes, action.path)
        else
            table.insert(downloads, action.entry)
        end
    end
    for _, path in ipairs(deletes) do
        local sha = current.files[path]
        if not Paths.unsafe(path) then
            sources[sha] = sources[sha] or {}
            table.insert(sources[sha], path)
        end
    end
    local moves, rest, used = {}, {}, {}
    for _, entry in ipairs(downloads) do
        local from = sources[entry.sha] and table.remove(sources[entry.sha], 1)
        if from then
            used[from] = true
            table.insert(moves, { from = from, entry = entry })
        else
            table.insert(rest, entry)
        end
    end
    local remaining = {}
    for _, path in ipairs(deletes) do
        if not used[path] then
            table.insert(remaining, path)
        end
    end
    return remaining, moves, rest
end

local function step(sync, job, action)
    local due = not job.shownAt or sync.clock() - job.shownAt >= PROGRESS_EVERY
    local going = not due or sync.progress(job.done + 1, job.total)
    if due then
        job.shownAt = sync.clock()
    end
    local stop = { kind = "cancelled" }
    if going then
        stop = action()
    end
    return stop
end

local function fetchStep(sync, job, entry, fetch)
    local missed
    local stop = step(sync, job, function()
        local err
        err, missed = download(sync, job, entry, fetch)
        if not missed then
            job.done = job.done + 1
            job.fetched = job.fetched + 1
            if not err and job.fetched % SAVE_EVERY == 0 then
                err = saved(sync, job)
            end
        end
        return err
    end)
    return stop, missed
end

local function receiver(sync)
    local shown
    return function(count)
        local megabytes = math.floor(count / MEGABYTE)
        if megabytes ~= shown then
            shown = megabytes
            sync.downloading(megabytes)
        end
    end
end

local function unpacked(sync, job, wanted)
    local archive = job.notes .. "/" .. ARCHIVE_NAME
    local ok = sync.github:archive(sync.repository, sync.branch, job.token, archive, receiver(sync))
    local reader = ok and sync.unpacker()
    local stop
    if reader and reader:open(archive) then
        local item = reader:next()
        while item do
            local path = item.mode == "file" and item.path:match("^[^/]+/(.+)$")
            local entry = path and wanted[path]
            if entry then
                local missed
                stop, missed = fetchStep(sync, job, entry, extracted(reader, item.path))
                if not missed then
                    wanted[path] = nil
                end
            end
            item = not stop and reader:next()
        end
        reader:close()
    end
    sync.fs.remove(archive)
    return stop
end

local function weight(entries)
    local result = 0
    for _, entry in ipairs(entries) do
        result = result + (tonumber(entry.size) or 0)
    end
    return result
end

local function prefersArchive(job, downloads)
    local count = #downloads
    local isWorthIt = count >= ARCHIVE_FROM and job.weight - weight(downloads) <= count * REQUEST_WEIGHT
    local isLimited = not job.commit and job.remaining ~= nil and count >= job.remaining
    return count > 0 and (isWorthIt or isLimited)
end

local function execute(sync, job, plan)
    local deletes, moves, downloads = paired(job, plan)
    job.total, job.done, job.fetched = #plan.actions, 0, 0
    local stop
    for _, path in ipairs(deletes) do
        stop = stop or step(sync, job, function()
            delete(sync, job, path)
        end)
    end
    for _, move in ipairs(moves) do
        stop = stop or step(sync, job, function()
            relocate(sync, job, move, downloads)
        end)
    end
    stop = stop or saved(sync, job)
    table.sort(downloads, byPath)
    local wanted = {}
    for _, entry in ipairs(downloads) do
        wanted[entry.path] = entry
    end
    if not stop and prefersArchive(job, downloads) then
        stop = unpacked(sync, job, wanted)
    end
    for _, entry in ipairs(downloads) do
        if wanted[entry.path] then
            stop = stop or fetchStep(sync, job, entry, fetched)
        end
    end
    local final = saved(sync, job)
    return stop or final
end

local function addLfs(summary, current)
    for path in pairs(current.lfs) do
        table.insert(summary.skipped, { path = path, reason = "lfs" })
    end
    table.sort(summary.skipped, byPath)
end

local function apply(sync, job, selected)
    local fs, summary, manifest = sync.fs, job.summary, job.manifest
    summary.downloaded, summary.moved, summary.deleted = 0, 0, 0
    summary.modified, summary.failed, summary.undeleted = {}, {}, {}
    if manifest and manifest.notes ~= job.notes then
        summary.previous = manifest.notes
        manifest = nil
    end
    local current = {
        repo = GitHub.repositoryName(sync.repository),
        branch = sync.branch,
        notes = job.notes,
        files = manifest and manifest.files or {},
        lfs = manifest and manifest.lfs or {},
    }
    job.current = current
    job.lowered = {}
    for path in pairs(current.files) do
        job.lowered[sync.lower(path)] = path
    end
    local plan = Plan.build(selected, manifest, current, function(entry)
        local full = job.notes .. "/" .. entry.path
        return current.lfs[entry.path] or fs.mode(full) == "file" and (entry.size == 0 or not isEmpty(fs, full))
    end)
    job.unchanged = #plan.actions == 0 and job.text or nil
    local stop
    if
        plan.confirm
        and not sync.confirm(
            { repo = manifest.repo, branch = manifest.branch },
            { repo = current.repo, branch = current.branch }
        )
    then
        stop = { kind = "declined" }
    else
        cleanup(fs, { { job.notes, NOTES_TEMPORARY }, { sync.cacheDir, CACHE_TEMPORARY } })
        stop = execute(sync, job, plan)
        addLfs(summary, current)
    end
    return stop
end

local function preflight(sync)
    local token, reason = sync.token()
    local err
    if not GitHub.repositoryName(sync.repository) then
        err = { kind = "repository" }
    elseif reason == "empty" or reason == "invalid" then
        err = { kind = "token", reason = reason }
    elseif not sync.online() then
        err = { kind = "offline" }
    end
    return token, err
end

local function fetch(sync, token, summary)
    local tree, err = sync.github:tree(sync.repository, sync.branch, token)
    local selected, limits
    if tree and tree.truncated then
        err = { kind = "truncated" }
    elseif tree then
        local ok, chosen, skipped = pcall(Paths.select, tree.entries, sync.lower)
        if not ok then
            err = { kind = "response" }
        else
            selected, summary.skipped = chosen, skipped
            limits = { remaining = tree.remaining, weight = weight(tree.entries), commit = tree.commit }
            if #chosen == 0 then
                err = { kind = "nothing" }
            end
        end
    end
    return selected, err, limits
end

function Sync.new(options)
    return setmetatable(options, Sync)
end

function Sync.notesFolder(fs, dir, dataDir)
    local made = fs.makePath(dir)
    local real = made and fs.realpath(dir) or nil
    local data = fs.realpath(dataDir)
    local err
    if not real then
        err = { kind = "notes", reason = "create" }
    elseif not data or startsWith(withSlash(data), withSlash(real)) then
        err = { kind = "notes", reason = "data" }
        real = nil
    end
    return real, err
end

function Sync:run()
    local token, stop = preflight(self)
    local summary = { anonymous = token == nil }
    local selected, notes, limits, manifest, text
    if not stop then
        selected, stop, limits = fetch(self, token, summary)
    end
    if not stop then
        notes, stop = Sync.notesFolder(self.fs, self.notesDir, self.dataDir)
    end
    if not stop then
        manifest, text, stop = recalled(self)
    end
    if not stop then
        stop = apply(self, {
            token = token,
            notes = notes,
            summary = summary,
            remaining = limits.remaining,
            weight = limits.weight,
            commit = not token and limits.commit or nil,
            misses = 0,
            manifest = manifest,
            text = text,
        }, selected)
    end
    summary.stop = stop
    return summary
end

local function combined(options, repository)
    local result = {}
    for name, value in pairs(options) do
        result[name] = value
    end
    for name, value in pairs(repository) do
        result[name] = value
    end
    return result
end

local function shared(options)
    local stop
    if not options.online() then
        stop = { kind = "offline" }
    else
        local real, err = Sync.notesFolder(options.fs, options.notesDir, options.dataDir)
        if err then
            err.dir = options.notesDir
            stop = err
        else
            cleanup(options.fs, { { real, NOTES_TEMPORARY } })
        end
    end
    return stop
end

function Sync.runAll(options)
    local repositories = options.repositories
    local result = { results = {}, left = {} }
    local stop = shared(options)
    local ended = stop ~= nil
    for index, repository in ipairs(repositories) do
        if not ended and not options.starting(index, #repositories, repository) then
            ended, stop = true, { kind = "cancelled" }
        end
        if ended then
            table.insert(result.left, repository)
        else
            local sync = Sync.new(combined(options, repository))
            local ok, summary = pcall(sync.run, sync)
            local done = { repository = repository }
            if ok then
                done.summary = summary
                ended = summary.stop ~= nil and STOP_ALL[summary.stop.kind] == true
            else
                done.error = tostring(summary)
            end
            table.insert(result.results, done)
        end
    end
    result.stop = stop
    return result
end

return Sync
