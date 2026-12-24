local Text = require("gitnotes/text")

local segments, extension, byPath = Text.segments, Text.extension, Text.byPath

local Paths = {}

local SYMLINK_MODE = "120000"
local MAX_SIZE = 100 * 1024 * 1024
local MAX_NAME_BYTES = 255
local EXTENSIONS = {
    md = true,
    png = true,
    jpg = true,
    jpeg = true,
    gif = true,
    webp = true,
    svg = true,
    pdf = true,
    epub = true,
    fb2 = true,
    djvu = true,
    docx = true,
    html = true,
    xhtml = true,
}

Paths.EXTENSIONS = EXTENSIONS

local function anySegment(path, predicate)
    local found = false
    for _, segment in ipairs(segments(path)) do
        found = found or predicate(segment)
    end
    return found
end

local function isUnsafeSegment(segment)
    return segment == "" or segment == ".."
end

local function isHiddenSegment(segment)
    return segment:sub(1, 1) == "."
end

local function isFatUnsafeSegment(segment)
    return segment:find('[<>:"|?*]') ~= nil or segment:find("[ .]$") ~= nil
end

local function isLongSegment(segment)
    return #segment > MAX_NAME_BYTES
end

function Paths.unsafe(path)
    return path:find("[%z\1-\31\127\\]") ~= nil or anySegment(path, isUnsafeSegment)
end

function Paths.unsafeName(name)
    return name:find("/") ~= nil or Paths.unsafe(name) or isHiddenSegment(name) or isFatUnsafeSegment(name)
end

local function rejection(entry)
    local reason
    if Paths.unsafe(entry.path) then
        reason = "unsafe"
    elseif entry.mode == SYMLINK_MODE then
        reason = "link"
    elseif anySegment(entry.path, isHiddenSegment) then
        reason = "hidden"
    elseif anySegment(entry.path, isFatUnsafeSegment) then
        reason = "fat"
    elseif anySegment(entry.path, isLongSegment) then
        reason = "long"
    elseif not EXTENSIONS[extension(entry.path)] then
        reason = "extension"
    elseif entry.path:lower():find("%.excalidraw%.md$") then
        reason = "excalidraw"
    elseif entry.size > MAX_SIZE then
        reason = "size"
    end
    return reason
end

function Paths.isRefused(path)
    return rejection({ path = path, size = 0 }) ~= nil
end

function Paths.select(entries, lower)
    local candidates, selected, skipped = {}, {}, {}
    for _, entry in ipairs(entries) do
        if entry.type == "blob" then
            local reason = rejection(entry)
            if reason then
                table.insert(skipped, { path = entry.path, reason = reason })
            else
                table.insert(candidates, entry)
            end
        end
    end
    table.sort(candidates, byPath)
    local claimed = {}
    for _, entry in ipairs(candidates) do
        local name = lower(entry.path)
        if claimed[name] then
            table.insert(skipped, { path = entry.path, reason = "conflict" })
        else
            claimed[name] = true
            table.insert(selected, entry)
        end
    end
    table.sort(skipped, byPath)
    return selected, skipped
end

return Paths
