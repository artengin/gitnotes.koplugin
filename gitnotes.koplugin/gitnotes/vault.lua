local Vault = {}
Vault.__index = Vault

local NO_BREAK_SPACE = "\194\160"
local SPACES = {
    "\t",
    "\n",
    "\v",
    "\f",
    "\r",
    " ",
    "\225\154\128",
    "\226\128\128",
    "\226\128\129",
    "\226\128\130",
    "\226\128\131",
    "\226\128\132",
    "\226\128\133",
    "\226\128\134",
    "\226\128\135",
    "\226\128\136",
    "\226\128\137",
    "\226\128\138",
    "\226\128\168",
    "\226\128\169",
    "\226\128\175",
    "\226\129\159",
    "\227\128\128",
    "\239\187\191",
}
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

local function segments(path)
    local result = {}
    for segment in (path .. "/"):gmatch("([^/]*)/") do
        table.insert(result, segment)
    end
    return result
end

local function dirname(path)
    return path:match("^(.*)/") or ""
end

local function startsWith(text, prefix)
    return text:sub(1, #prefix) == prefix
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

local function startsInsideCharacter(text)
    return text:find("^[\128-\191]") ~= nil
end

local function closest(candidates, key, dir)
    local own, other = {}, {}
    if not startsInsideCharacter(key) then
        for _, candidate in ipairs(candidates) do
            if endsWith(candidate.folded, key) then
                if startsWith(candidate.folded, dir) then
                    table.insert(own, candidate)
                else
                    table.insert(other, candidate)
                end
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
    local found
    if key == basename(key) and #candidates == 1 then
        found = candidates[1]
    else
        if startsWith(key, "./") or startsWith(key, "../") then
            key, dir = fromFolder(key, dir)
            found = exact(candidates, key)
        end
        if not found and startsWith(key, "/") then
            key = key:sub(2)
        end
        found = found or exact(candidates, key)
        if not found and not rooted then
            found = closest(candidates, key, dir)
        end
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

local function unescape(escape)
    local char = string.char(tonumber(escape:sub(2), 16))
    local result = char
    if RESERVED[char] then
        result = escape
    end
    return result
end

local function decoded(target)
    local result
    if not target:gsub("%%%x%x", ""):find("%", 1, true) then
        result = target:gsub("%%%x%x", unescape)
    end
    return result
end

local function edgeSpace(text, isAtEdge)
    local found
    for _, space in ipairs(SPACES) do
        if not found and isAtEdge(text, space) then
            found = space
        end
    end
    return found
end

local function trimmed(text)
    local space = edgeSpace(text, startsWith)
    while space do
        text = text:sub(#space + 1)
        space = edgeSpace(text, startsWith)
    end
    space = edgeSpace(text, endsWith)
    while space do
        text = text:sub(1, -#space - 1)
        space = edgeSpace(text, endsWith)
    end
    return text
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
    local text = decoded(target)
    local result
    if text then
        result = self:wiki(from, trimmed(text:gsub(NO_BREAK_SPACE, " ")))
    end
    return result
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
