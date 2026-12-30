local Changes = {}

local DECISIONS = {}

local function changed(change, kind, commit)
    local previous = change or { commit = commit }
    return { kind = kind, commit = previous.commit, sent = previous.sent, seen = previous.seen, from = previous.from }
end

local function baseOf(change, known)
    return change.sent and change.sent == known.remote and change.sent or known.base
end

local function alike(names, path, lower)
    local wanted, found = lower(path), nil
    for name in pairs(names) do
        if lower(name) == wanted then
            found = name
        end
    end
    return found
end

function DECISIONS.edited(base, known)
    local action
    if not known.file or known.empty then
        action = "release"
    elseif known.file == known.remote then
        action = "accept"
    elseif known.file == base then
        action = "release"
    elseif not known.twin and (not known.remote or known.remote == base) then
        action = "send"
    else
        action = "conflict"
    end
    return action
end

function DECISIONS.deleted(base, known)
    local action
    if known.file or not known.remote and not known.twin then
        action = "release"
    elseif known.remote and known.remote == base then
        action = "delete"
    else
        action = "keep"
    end
    return action
end

function DECISIONS.restore(_base, known)
    local action
    if not known.remote then
        action = "remove"
    elseif known.file == known.remote then
        action = "accept"
    else
        action = "replace"
    end
    return action
end

function Changes.edited(change, commit)
    return changed(change, "edited", commit)
end

function Changes.deleted(change, base, commit)
    local result
    if base or change and change.sent then
        result = changed(change, "deleted", commit)
        result.from = nil
    end
    return result
end

function Changes.restored(change)
    return changed(change, "restore")
end

function Changes.named(change, from, commit)
    local result = changed(change, change and change.kind == "restore" and "restore" or "edited", commit)
    result.from = from
    return result
end

function Changes.kept(change, seen)
    local result = changed(change, change.kind)
    result.seen = seen
    return result
end

function Changes.path(path, files, changes, lower)
    local exact = (files[path] or changes[path]) and path
    return exact or alike(files, path, lower) or alike(changes, path, lower) or path
end

function Changes.state(change, known)
    local isEdited = known.file and not known.empty and (change.sent or known.file ~= known.base)
    local state
    if change.from then
        state = (known.hidden or known.file) and "renamed" or nil
    elseif change.kind == "restore" then
        state = "restore"
    elseif change.kind == "deleted" then
        state = (known.hidden or not known.file) and "deleted" or nil
    elseif known.hidden or isEdited then
        state = known.base and "edited" or "new"
    end
    return state
end

function Changes.decide(change, known)
    return DECISIONS[change.kind](baseOf(change, known), known)
end

function Changes.plain(change)
    local result = changed(change, change.kind)
    result.from = nil
    return result
end

function Changes.renamed(change, known)
    local base = baseOf(change, known)
    local isNameOnly = change.kind == "restore" or known.empty or known.file == base or known.file == known.remote
    local action
    if not known.file then
        action = "release"
    elseif known.remote and known.busy then
        action = "occupied"
    elseif known.remote then
        action = (isNameOnly or known.remote == base) and "move" or "conflict"
    elseif known.target then
        action = isNameOnly and "adopt" or "detach"
    else
        action = isNameOnly and "revert" or "detach"
    end
    return action, isNameOnly
end

return Changes
