local Blob = require("gitnotes/blob")
local Changes = require("gitnotes/changes")
local Files = require("gitnotes/files")
local GitHub = require("gitnotes/github")
local Manifest = require("gitnotes/manifest")
local Paths = require("gitnotes/paths")
local Plan = require("gitnotes/plan")
local Text = require("gitnotes/text")

local withSlash, startsWith, dirname, byPath = Text.withSlash, Text.startsWith, Text.dirname, Text.byPath

local Sync = {}
Sync.__index = Sync

local SAVE_EVERY = 20
local ARCHIVE_FROM = 20
local REQUEST_WEIGHT = 1048576
local RAW_MISSES = 2
local ARCHIVE_NAME = ".gitnotes-archive.tmp"
local MEGABYTE = 1048576
local LFS_SIZE = 1024
local PROGRESS_EVERY = 1
local LFS_PREFIX = "version https://git-lfs.github.com/spec/v1"
local FILE_ERRORS = { http = true }
local STOP_ALL = { cancelled = true, offline = true, proxy = true, certificate = true }
local NOTES_TEMPORARY = "^%.gitnotes%-.+%.tmp$"
local CACHE_TEMPORARY = "%.tmp$"
local ORDER = { move = 1, conflict = 3 }
local COUNTED = { send = true, delete = true, move = true }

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
        ok, err = fs.writeFile(sync.manifestPath .. Manifest.BACKUP, text)
        if ok then
            fs.flushDisk()
            ok, err = fs.writeFile(sync.manifestPath, text)
        end
    end
    job.text = ok and text or nil
    return not ok and { kind = "manifest", detail = err } or nil
end

local function caughtUp(sync, manifest, text)
    local journal = Manifest.parse(sync.fs.readFile(sync.manifestPath .. Manifest.JOURNAL))
    local job, stop = { current = manifest, text = text, unchanged = text }, nil
    if journal and manifest then
        local files, twins = manifest.files, {}
        for path in pairs(files) do
            twins[sync.lower(path)] = true
        end
        for path, sha in pairs(journal.files) do
            local isFree = files[path] ~= nil or not twins[sync.lower(path)]
            if isFree and files[path] ~= sha and Blob.file(sync, manifest.notes .. "/" .. path) == sha then
                record(manifest, path, sha)
            end
        end
        stop = saved(sync, job)
    end
    return job.text, stop
end

local function announced(sync, job)
    local current = job.current
    local journal = { repo = current.repo, branch = current.branch, notes = current.notes, files = {}, lfs = {} }
    for _, entry in ipairs(job.remote.selected) do
        journal.files[entry.path] = entry.sha
    end
    local ok, err = sync.fs.writeFile(sync.manifestPath .. Manifest.JOURNAL, Manifest.serialize(journal))
    if ok then
        sync.fs.flushDisk()
    end
    return not ok and { kind = "manifest", detail = err } or nil
end

local function recalled(sync)
    local manifest, text, isBackup = Manifest.read(sync.fs, sync.manifestPath)
    local ok, err = true, nil
    if isBackup then
        ok, err = sync.fs.writeFile(sync.manifestPath, text)
    end
    local stop = not ok and { kind = "manifest", detail = err } or nil
    if not stop then
        text, stop = caughtUp(sync, manifest, text)
    end
    return manifest, text, stop
end

local function cleanup(fs, dir, pattern)
    local names = {}
    if fs.mode(dir) == "directory" then
        for name in fs.dir(dir) do
            if name:match(pattern) then
                table.insert(names, name)
            end
        end
    end
    for _, name in ipairs(names) do
        fs.remove(dir .. "/" .. name)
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
        if present and not isEmpty(fs, full) and Blob.file(sync, full) ~= current.files[path] then
            table.insert(summary.modified, path)
        elseif removed(sync, job, path, present) then
            forget(current, path)
            summary.deleted = summary.deleted + 1
        else
            table.insert(summary.undeleted, path)
        end
    end
end

local function relocate(sync, job, move, later)
    local fs, entry = sync.fs, move.entry
    local from, to = job.notes .. "/" .. move.from, job.notes .. "/" .. (job.names[entry.path] or entry.path)
    local caseOnly = sync.lower(move.from) == sync.lower(entry.path)
    local movable = fs.mode(from) == "file" and (caseOnly or fs.mode(to) == nil)
    local damaged = movable and entry.size > 0 and isEmpty(fs, from)
    if movable and (damaged or Blob.file(sync, from) == entry.sha) then
        local moved = Files.move(sync, from, to, entry.sha)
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

local function placeOf(job, path)
    return job.names[path] or path
end

local function temporaryOf(job, entry)
    return job.notes .. "/.gitnotes-" .. entry.sha .. ".tmp"
end

local function whole(sync, entry, temporary)
    return sync.fs.size(temporary) == entry.size and Blob.file(sync, temporary) == entry.sha
end

local function settled(sync, job, entry, existing, temporary)
    local fs, summary = sync.fs, job.summary
    local place = placeOf(job, entry.path)
    local full = job.notes .. "/" .. place
    local placed = false
    if entry.size < LFS_SIZE and startsWith(fs.readFile(temporary) or "", LFS_PREFIX) then
        if not existing or removed(sync, job, place, true) then
            record(job.current, entry.path, entry.sha, true)
        else
            table.insert(summary.undeleted, place)
        end
    else
        placed = fs.makePath(dirname(full))
            and fs.flush(temporary)
            and (not existing or withdrawn(fs, full))
            and fs.rename(temporary, full)
        if placed then
            record(job.current, entry.path, entry.sha)
            job.received[entry.path] = true
            summary.downloaded = summary.downloaded + 1
        else
            table.insert(summary.failed, place)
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
        table.insert(job.summary.failed, placeOf(job, entry.path))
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

local function isUnknown(sync, job, entry)
    local full = job.notes .. "/" .. placeOf(job, entry.path)
    local hasText = sync.fs.mode(full) == "file" and not isEmpty(sync.fs, full)
    return hasText and not knownSha(sync, job, entry.path)
end

local function download(sync, job, entry, fetch)
    local fs, current = sync.fs, job.current
    local place = placeOf(job, entry.path)
    local full = job.notes .. "/" .. place
    local stop, missed
    local existing = fs.mode(full) == "file" and Blob.file(sync, full)
    local known = existing and knownSha(sync, job, entry.path)
    if existing == entry.sha then
        record(current, entry.path, entry.sha)
    elseif existing ~= known and not isEmpty(fs, full) and not job.replaced[place] then
        table.insert(job.summary.modified, entry.path)
    else
        stop, missed = fetch(sync, job, entry, existing)
    end
    return stop, missed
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
    local isWorthIt = count >= ARCHIVE_FROM and job.remote.weight - weight(downloads) <= count * REQUEST_WEIGHT
    local isLimited = not job.commit and job.remote.remaining ~= nil and count >= job.remote.remaining
    return count > 0 and (isWorthIt or isLimited)
end

local function execute(sync, job, plan)
    local downloads = plan.downloads
    job.total, job.done, job.fetched = plan.total, 0, 0
    local stop
    for _, path in ipairs(plan.deletes) do
        stop = stop or step(sync, job, function()
            delete(sync, job, path)
        end)
    end
    for _, move in ipairs(plan.moves) do
        stop = stop or step(sync, job, function()
            relocate(sync, job, move, downloads)
        end)
    end
    stop = stop or saved(sync, job)
    table.sort(downloads, byPath)
    local wanted, needed = {}, {}
    for _, entry in ipairs(downloads) do
        wanted[entry.path] = entry
        if not isUnknown(sync, job, entry) then
            table.insert(needed, entry)
        end
    end
    if not stop and prefersArchive(job, needed) then
        stop = unpacked(sync, job, wanted)
    end
    for _, entry in ipairs(downloads) do
        if wanted[entry.path] then
            stop = stop or fetchStep(sync, job, entry, fetched)
        end
    end
    local final = saved(sync, job)
    local journal = sync.manifestPath .. Manifest.JOURNAL
    if not final and sync.fs.mode(journal) then
        sync.fs.remove(journal)
    end
    if not final and job.renamed then
        sync.renamed(job.renamed)
        job.summary.renamed = job.renamed
    end
    return stop or final
end

local function addLfs(summary, current)
    for path in pairs(current.lfs) do
        table.insert(summary.skipped, { path = path, reason = "lfs" })
    end
    table.sort(summary.skipped, byPath)
end

local function fetch(sync, branch, token, summary)
    local tree, err = sync.github:tree(sync.repository, branch, token)
    local remote
    if tree and tree.truncated then
        err = { kind = "truncated" }
    elseif tree then
        local ok, chosen, skipped = pcall(Paths.select, tree.entries, sync.lower)
        if not ok then
            err = { kind = "response" }
        else
            summary.skipped = skipped
            tree.selected, tree.weight = chosen, weight(tree.entries)
            remote = tree
        end
    end
    return remote, err
end

local function emptiness(remote)
    return #remote.selected == 0 and { kind = "nothing" } or nil
end

local function unsent(job, path, reason, detail)
    table.insert(job.summary.unsent, { path = path, reason = reason, detail = detail })
end

local function finished(sync, job, path, left)
    local stop = saved(sync, job)
    if not stop then
        sync.mark(path, left)
    end
    return stop
end

local function nameLeft(change, answer)
    local left
    if answer and change.from then
        left = { kind = "edited", commit = answer.commit, from = change.from }
    end
    return left
end

local function sendText(sync, job, path, change, known)
    local at = change.from or path
    local text = sync.fs.readFile(job.notes .. "/" .. path)
    local answer, err
    if known.remote and job.current.files[at] ~= known.remote then
        record(job.current, at, known.remote)
        err = saved(sync, job)
    end
    if not text then
        err = { kind = "refused" }
    elseif not err then
        local sha = Blob.text(sync, text)
        sync.mark(path, { kind = change.kind, commit = change.commit, sent = sha, from = change.from })
        answer, err = sync.github:put(sync.repository, sync.branch, at, text, known.remote, job.token)
        if answer then
            record(job.current, at, sha)
        elseif err.kind == "denied" then
            sync.mark(path, change)
        end
    end
    return answer, err, nameLeft(change, answer)
end

local function sendMove(sync, job, path, change, known)
    local from = change.from
    local isEdited = not known.nameOnly
    local text = isEdited and sync.fs.readFile(job.notes .. "/" .. path) or nil
    local answer, err = nil, { kind = "refused" }
    if text then
        local sent = Blob.text(sync, text)
        sync.mark(path, { kind = change.kind, commit = change.commit, sent = sent, from = from })
    end
    if text or not isEdited then
        local note = { sha = known.remote, mode = known.mode, text = text }
        local tip = job.tip or job.remote.commit
        answer, err = sync.github:move(sync.repository, sync.branch, tip, from, path, note, job.token)
    end
    if answer then
        forget(job.current, from)
        record(job.current, path, known.file)
    elseif text and (err.kind == "denied" or err.kind == "refused") then
        sync.mark(path, change)
    end
    return answer, err
end

local function sendDeletion(sync, job, path, _change, known)
    local answer, err = sync.github:delete(sync.repository, sync.branch, path, known.remote, job.token)
    if answer then
        forget(job.current, path)
        removed(sync, job, path, false)
    end
    return answer, err
end

local function sendable(job)
    return job.token ~= nil and not job.denied
end

local function withheld(_sync, job, path)
    if job.denied then
        unsent(job, path, "denied", job.denied.detail)
    else
        unsent(job, path, "token")
    end
end

local function sendMerge(sync, job, path, change, known)
    local at = change.from or path
    local text = sync.fs.readFile(job.notes .. "/" .. path)
    local answer, err = nil, { kind = "refused" }
    if text then
        local note = { text = text, base = known.base, commit = change.commit, mode = known.mode }
        answer, err = sync.github:merge(sync.repository, sync.branch, at, note, job.token)
        if answer then
            record(job.current, at, Blob.text(sync, text))
        end
    end
    return answer, err, nameLeft(change, answer)
end

local function sending(send, otherwise)
    local unable = otherwise or withheld
    return function(sync, job, path, change, known)
        local stop
        if not sendable(job) then
            stop = unable(sync, job, path, change, known)
        else
            local number = job.sending + 1
            job.outgoing = math.max(job.outgoing, number)
            local answer, err, left = nil, { kind = "cancelled" }, nil
            if sync.sending(number, job.outgoing) then
                answer, err, left = send(sync, job, path, change, known)
            end
            if answer then
                job.sending = number
                job.tip = answer.commit or sync.branch
                if left then
                    job.again[path] = true
                else
                    job.summary.sent = job.summary.sent + 1
                end
                stop = finished(sync, job, path, left)
            elseif err.kind == "denied" then
                job.denied = err
                stop = unable(sync, job, path, change, known)
            elseif err.kind == "refused" then
                job.sending = number
                unsent(job, path, err.kind, err.detail)
            elseif err.kind == "conflict" then
                stop = otherwise(sync, job, path, change, known)
            else
                stop = err
            end
        end
        return stop
    end
end

local REQUESTS = {
    send = sending(sendText),
    delete = sending(sendDeletion),
}

local function copyPath(sync, job, path)
    local ending = Files.extension(path)
    local stem = path:sub(1, #path - #ending) .. " (device " .. sync.today()
    local result, number = stem .. ")" .. ending, 1
    while job.taken[sync.lower(result)] or sync.fs.mode(job.notes .. "/" .. result) do
        number = number + 1
        result = stem .. " " .. number .. ")" .. ending
    end
    return result
end

local function takeTheirs(sync, job, path, change)
    sync.mark(path, Changes.restored(change))
    job.replaced[path] = true
    job.again[path] = change.from
end

local function keepBoth(sync, job, path, change)
    local fs = sync.fs
    local copy = copyPath(sync, job, path)
    local full = job.notes .. "/" .. copy
    local text = fs.readFile(job.notes .. "/" .. path)
    local stop
    if not text then
        unsent(job, path, "refused")
    else
        local ok, err = fs.writeFile(full, text)
        if ok then
            fs.flushDisk()
            local added = Changes.edited(nil, change.commit)
            sync.mark(copy, added)
            takeTheirs(sync, job, path, change)
            stop = REQUESTS.send(sync, job, copy, added, {})
        else
            fs.remove(full)
            stop = { kind = "file", detail = err }
        end
    end
    return stop
end

local function keepMine(sync, job, path, change, known)
    sync.mark(path, Changes.kept(change, known.remote))
    unsent(job, path, "kept")
end

local ANSWERS = {
    mine = REQUESTS.send,
    theirs = takeTheirs,
    both = keepBoth,
    keep = keepMine,
}

local function ask(sync, job, path, change, known)
    local able = sendable(job)
    local stop
    if known.twin or job.current.lfs[path] then
        unsent(job, path, "conflict")
    elseif not able and change.seen == known.remote then
        unsent(job, path, "kept")
    elseif job.postponed then
        unsent(job, path, "conflict")
    else
        local act = ANSWERS[sync.choose(path, able)]
        if act then
            stop = act(sync, job, path, change, known)
        else
            job.postponed = not able
            unsent(job, path, "conflict")
        end
    end
    return stop
end

local merging = sending(sendMerge, ask)

local ACTIONS = {
    send = REQUESTS.send,
    delete = REQUESTS.delete,
    release = function(sync, _job, path)
        sync.mark(path, nil)
    end,
    keep = function(sync, job, path)
        table.insert(job.summary.kept, path)
        sync.mark(path, nil)
    end,
    conflict = function(sync, job, path, change, known)
        local isMergeable = not known.twin and known.base and change.commit and not change.sent
        local act = isMergeable and merging or ask
        return act(sync, job, path, change, known)
    end,
    accept = function(sync, job, path, _change, known)
        record(job.current, path, known.remote)
        return finished(sync, job, path)
    end,
    replace = function(_sync, job, path)
        job.replaced[path] = true
    end,
    remove = function(sync, job, path, change, known)
        local stop
        if removed(sync, job, path, known.file ~= nil) then
            forget(job.current, change.from or path)
            job.summary.deleted = job.summary.deleted + 1
            stop = finished(sync, job, path)
        else
            table.insert(job.summary.undeleted, path)
        end
        return stop
    end,
}

local function knownOf(sync, job, path, change)
    local current, entries = job.current, job.entries
    local at = change.from or path
    local entry = entries[at] or {}
    local base = not current.lfs[at] and current.files[at] or nil
    local known = Blob.known(sync, job.notes, path, base)
    local isTaken = job.taken[sync.lower(path)] == true
    known.remote, known.mode = entry.sha, entry.mode
    if change.from then
        known.target = entries[path] and entries[path].sha
        known.busy = isTaken and sync.lower(path) ~= sync.lower(at)
    else
        known.twin = not entry.sha and isTaken
    end
    return known
end

local decided

local RENAMES = {
    move = sending(sendMove),
    conflict = ACTIONS.conflict,
    release = ACTIONS.release,
    occupied = function(_sync, job, path)
        unsent(job, path, "occupied")
    end,
    adopt = function(sync, job, path, change, known)
        forget(job.current, change.from)
        record(job.current, path, known.file)
        return finished(sync, job, path)
    end,
    detach = function(sync, job, path, change, known)
        forget(job.current, change.from)
        if known.target and known.target == known.base then
            record(job.current, path, known.target)
        end
        local stop = saved(sync, job)
        if not stop then
            local mark = Changes.plain(change)
            sync.mark(path, mark)
            local item = decided(sync, job, path, mark)
            stop = item.act(sync, job, path, mark, item.known)
        end
        return stop
    end,
    revert = function(sync, job, path, change, known)
        local from = change.from
        local file, place = job.notes .. "/" .. path, job.notes .. "/" .. from
        local isLost, stop = false, nil
        if sync.lower(path) ~= sync.lower(from) and sync.fs.mode(place) then
            stop = ACTIONS.remove(sync, job, path, change, known)
            isLost = not sync.fs.mode(file)
        elseif Files.move(sync, file, place, "rename") then
            isLost = true
            dropCopy(sync, path)
            sync.mark(path, nil)
        end
        if isLost then
            job.summary.lost = job.summary.lost or {}
            table.insert(job.summary.lost, path)
        end
        return stop
    end,
}

function decided(sync, job, path, change)
    local known = knownOf(sync, job, path, change)
    local item = { path = path, change = change, known = known }
    if change.from then
        item.action, known.nameOnly = Changes.renamed(change, known)
        item.act = RENAMES[item.action]
    else
        item.action = Changes.decide(change, known)
        item.act = ACTIONS[item.action]
    end
    return item
end

local function namesFirst(a, b)
    local rank, rankNext = ORDER[a.action] or 2, ORDER[b.action] or 2
    return rank < rankNext or rank == rankNext and byPath(a, b)
end

local function decisions(sync, job, changes)
    local entries, taken, list = {}, {}, {}
    for _, entry in ipairs(job.remote.selected) do
        entries[entry.path] = entry
    end
    for _, entry in ipairs(job.remote.entries) do
        taken[sync.lower(entry.path)] = true
    end
    job.entries, job.taken = entries, taken
    for path, change in pairs(changes) do
        table.insert(list, decided(sync, job, path, change))
    end
    table.sort(list, namesFirst)
    return list
end

local function perform(sync, job, isDue)
    local list = {}
    for _, item in ipairs(decisions(sync, job, sync.changes())) do
        if isDue(item) then
            table.insert(list, item)
            job.outgoing = job.outgoing + (COUNTED[item.action] and 1 or 0)
        end
    end
    local stop
    for _, item in ipairs(list) do
        stop = stop or item.act(sync, job, item.path, item.change, item.known)
    end
    if not stop and job.tip then
        job.remote, stop = fetch(sync, job.tip, job.token, job.summary)
        job.tip = nil
    end
    return stop
end

local function deliver(sync, job)
    local summary = job.summary
    summary.sent, summary.unsent, summary.kept = 0, {}, {}
    job.sending, job.outgoing, job.again = 0, 0, {}
    local stop = perform(sync, job, function()
        return true
    end)
    if not stop and next(job.again) then
        stop = perform(sync, job, function(item)
            return job.again[item.path]
        end)
    end
    return stop
end

local function holding(sync, job)
    local held = {}
    for path, change in pairs(sync.changes()) do
        local from = change.from
        if from and change.kind == "restore" then
            job.replaced[path] = true
        end
        local known = from and Blob.known(sync, job.notes, path, job.current.files[from])
        if from and (job.replaced[path] or known.empty or known.file == known.base) then
            job.names[from] = path
        elseif from then
            held[sync.lower(from)] = true
        end
        if from or not job.replaced[path] then
            held[sync.lower(path)] = true
        end
    end
    return function(path)
        return not job.names[path] and held[sync.lower(path)] == true
    end
end

local function complete(sync, job)
    local current = job.current
    for path in pairs(job.replaced) do
        if current.lfs[path] or Blob.file(sync, job.notes .. "/" .. path) == current.files[path] then
            sync.mark(path, nil)
        end
    end
    local commit = job.remote.commit
    for from, path in pairs(job.names) do
        local change = sync.changes()[path]
        if change and job.received[from] then
            sync.mark(path, { kind = "edited", commit = commit, from = from })
        end
    end
    if commit then
        sync.synchronized(commit)
    end
end

local function adoptName(sync, job)
    local manifest = job.manifest
    if manifest and sync.lower(manifest.repo) == sync.lower(GitHub.repositoryName(sync.repository)) then
        manifest.repo = job.renamed
    end
    sync.repository = job.renamed
end

local function forgetChanged(sync, job)
    local current = job.current
    for _, entry in ipairs(job.remote.selected) do
        local file = Blob.file(sync, job.notes .. "/" .. entry.path)
        if file and file ~= current.files[entry.path] then
            forget(current, entry.path)
        end
    end
end

local function receive(sync, job, manifest)
    local fs, current = sync.fs, job.current
    local isAnother = Plan.isAnotherSource(manifest, current)
    local stop
    if
        isAnother
        and not sync.confirm(
            { repo = manifest.repo, branch = manifest.branch },
            { repo = current.repo, branch = current.branch }
        )
    then
        stop = { kind = "declined" }
    else
        if isAnother then
            forgetChanged(sync, job)
        end
        local plan = Plan.build(job.remote.selected, manifest, function(entry)
            local place = placeOf(job, entry.path)
            local full = job.notes .. "/" .. place
            return not job.replaced[place]
                and (current.lfs[entry.path] or fs.mode(full) == "file" and (entry.size == 0 or not isEmpty(fs, full)))
        end, holding(sync, job))
        job.unchanged = plan.total == 0 and job.text or nil
        cleanup(fs, job.notes, NOTES_TEMPORARY)
        cleanup(fs, sync.cacheDir, CACHE_TEMPORARY)
        stop = plan.total > 0 and announced(sync, job) or execute(sync, job, plan)
        addLfs(job.summary, current)
    end
    return stop
end

local function apply(sync, job)
    local summary, manifest = job.summary, job.manifest
    summary.downloaded, summary.moved, summary.deleted = 0, 0, 0
    summary.modified, summary.failed, summary.undeleted = {}, {}, {}
    if job.renamed then
        adoptName(sync, job)
    end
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
    local stop
    job.replaced, job.names, job.received = {}, {}, {}
    if next(sync.changes()) and not Plan.isAnotherSource(manifest, current) then
        stop = deliver(sync, job)
    end
    stop = stop or emptiness(job.remote) or receive(sync, job, manifest)
    if not stop then
        complete(sync, job)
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

function Sync.new(options)
    return setmetatable(options, Sync)
end

function Sync.notesFolder(fs, dir, dataDir)
    local made = fs.makePath(dir)
    local real = made and fs.realpath(dir) or nil
    local data = fs.realpath(dataDir)
    local err
    if not real then
        err = { kind = "notes", reason = "create", dir = dir }
    elseif not data or startsWith(withSlash(data), withSlash(real)) then
        err = { kind = "notes", reason = "data", dir = dir }
        real = nil
    end
    return real, err
end

local function addStopped(sync, summary)
    local named, list, changes = {}, summary.unsent or {}, sync.changes()
    for _, item in ipairs(list) do
        named[item.path] = true
    end
    local manifest = next(changes) and Manifest.read(sync.fs, sync.manifestPath)
    local files = manifest and manifest.files or {}
    for path, change in pairs(changes) do
        local state = Changes.state(change, Blob.known(sync, sync.notesDir, path, files[path]))
        if state and state ~= "restore" and not named[path] then
            table.insert(list, { path = path, reason = "stopped" })
        end
    end
    table.sort(list, byPath)
    if #list > 0 then
        summary.unsent = list
    end
end

function Sync:run()
    local token, stop = preflight(self)
    local summary = { anonymous = token == nil }
    local remote, notes, manifest, text
    if not stop then
        remote, stop = fetch(self, self.branch, token, summary)
    end
    if not stop and not next(self.changes()) then
        stop = emptiness(remote)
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
            remote = remote,
            commit = not token and remote.commit or nil,
            misses = 0,
            renamed = remote.renamed,
            manifest = manifest,
            text = text,
        })
    end
    summary.stop = stop
    addStopped(self, summary)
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
        if real then
            cleanup(options.fs, real, NOTES_TEMPORARY)
        end
        stop = err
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
