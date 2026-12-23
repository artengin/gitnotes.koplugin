local Text = require("gitnotes/text")

local startsWith, segments, trimmed = Text.startsWith, Text.segments, Text.trimmed

local Vault = {}
Vault.__index = Vault

local NO_BREAK_SPACE = "\194\160"
local RESERVED = {
    [";"] = true,
    ["/"] = true,
    ["?"] = true,
    [":"] = true,
    ["@"] = true,
    ["&"] = true,
    ["="] = true,
    ["+"] = true,
    ["$"] = true,
    [","] = true,
    ["#"] = true,
}

local function folded(lower, text)
    return (lower(text):gsub("\207\130", "\207\131"))
end

local function basename(path)
    return path:match("[^/]*$")
end

local function dirname(path)
    return path:match("^(.*)/") or ""
end

local function endsWith(text, suffix)
    return text:sub(-#suffix) == suffix
end

local function exact(candidates, key)
    local found
    for _, candidate in ipairs(candidates) do
        if not found and candidate.folded == key then
            found = candidate
        end
    end
    return found
end

local function utf16Length(path)
    local _, characters = path:gsub("[^\128-\191]", "")
    local _, astral = path:gsub("[\240-\247]", "")
    return characters + astral
end

local function byLengthThenPath(a, b)
    local aLength, bLength = utf16Length(a.path), utf16Length(b.path)
    local result = aLength < bLength
    if aLength == bLength then
        result = a.path < b.path
    end
    return result
end

local function closest(candidates, key, dir)
    local own, other = {}, {}
    for _, candidate in ipairs(candidates) do
        if endsWith(candidate.folded, key) then
            if startsWith(candidate.folded, dir) then
                table.insert(own, candidate)
            else
                table.insert(other, candidate)
            end
        end
    end
    table.sort(own, byLengthThenPath)
    table.sort(other, byLengthThenPath)
    return own[1] or other[1]
end

local function withSlash(dir)
    local result = dir
    if dir ~= "" then
        result = dir .. "/"
    end
    return result
end

local function fromFolder(key, dir)
    if startsWith(key, "./../") then
        key = key:sub(3)
    end
    if startsWith(key, "./") then
        key = withSlash(dir) .. key:sub(3)
    else
        while startsWith(key, "../") do
            key = key:sub(4)
            dir = dirname(dir)
        end
        key = withSlash(dir) .. key
    end
    return key, withSlash(dir)
end

local function pick(candidates, key, dir, rooted)
    if startsWith(key, "./") or startsWith(key, "../") then
        key, dir = fromFolder(key, dir)
    end
    if startsWith(key, "/") then
        key = key:sub(2)
    end
    local found = exact(candidates, key)
    if not found and not rooted then
        found = closest(candidates, key, dir)
    end
    return found
end

local function search(byName, lower, from, target)
    local key = folded(lower, target)
    local candidates
    if basename(key):find(".", 1, true) then
        candidates = byName[basename(key)]
    end
    if not candidates then
        key = key .. ".md"
        candidates = byName[basename(key)]
    end
    local found
    if candidates then
        found = pick(candidates, key, folded(lower, dirname(from)), startsWith(target, "/"))
    end
    return found and found.path
end

local function character(escape)
    return string.char(tonumber(escape:sub(2), 16))
end

local function unreserved(escape)
    local char = character(escape)
    return RESERVED[char] and escape or char
end

local function decoded(target, unescape)
    local result
    if not target:gsub("%%%x%x", ""):find("%", 1, true) then
        result = trimmed(target:gsub("%%%x%x", unescape):gsub(NO_BREAK_SPACE, " "))
    end
    return result
end

local function collapsed(path)
    local parts = {}
    for _, segment in ipairs(segments(path)) do
        if segment == ".." then
            table.remove(parts)
        elseif segment ~= "." then
            table.insert(parts, segment)
        end
    end
    return table.concat(parts, "/")
end

local function located(vault, from, path)
    local full = startsWith(path, "/") and path:sub(2) or withSlash(dirname(from)) .. path
    return search(vault.byName, vault.lower, from, "/" .. collapsed(full)) or vault:wiki(from, path)
end

function Vault.new(paths, lower)
    local files, byName = {}, {}
    for _, path in ipairs(paths) do
        local key = folded(lower, path)
        local name = basename(key)
        files[path] = true
        byName[name] = byName[name] or {}
        table.insert(byName[name], { path = path, folded = key })
    end
    return setmetatable({ files = files, byName = byName, lower = lower }, Vault)
end

function Vault:wiki(from, target)
    local result
    if target == "" and self.files[from] then
        result = from
    elseif not startsWith(target, "file:") then
        result = search(self.byName, self.lower, from, target)
    end
    return result
end

function Vault:link(from, target)
    local path = decoded(target, unreserved)
    return path and (located(self, from, path) or located(self, from, decoded(target, character)))
end

function Vault.relative(from, to)
    local fromParts, toParts = segments(from), segments(to)
    local common = 0
    while common < #fromParts - 1 and common < #toParts - 1 and fromParts[common + 1] == toParts[common + 1] do
        common = common + 1
    end
    local parts = {}
    for _ = common + 1, #fromParts - 1 do
        table.insert(parts, "..")
    end
    for index = common + 1, #toParts do
        table.insert(parts, toParts[index])
    end
    return table.concat(parts, "/")
end

return Vault
