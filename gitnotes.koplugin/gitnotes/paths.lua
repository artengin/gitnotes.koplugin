local Paths = {}

local FULLWIDTH_NUMBER_SIGN = "\239\188\131"
local NOTE_EXTENSION = "%.[Mm][Dd]$"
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

function Paths.target(path)
    local page, source = path, nil
    if path:match(NOTE_EXTENSION) then
        page = path:gsub(NOTE_EXTENSION, ".html")
        source = ".source/" .. path
    end
    return (page:gsub("#", FULLWIDTH_NUMBER_SIGN)), source
end

local function segments(path)
    local result = {}
    for segment in (path .. "/"):gmatch("([^/]*)/") do
        table.insert(result, segment)
    end
    return result
end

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

local function isTooLongOnReader(path)
    return anySegment((Paths.target(path)), isLongSegment)
end

local function extension(path)
    return (path:match("%.([^./]+)$") or ""):lower()
end

local function rejection(entry)
    local reason
    if entry.path:find("[%z\1-\31\127\\]") or anySegment(entry.path, isUnsafeSegment) then
        reason = "unsafe"
    elseif entry.mode == SYMLINK_MODE then
        reason = "link"
    elseif anySegment(entry.path, isHiddenSegment) then
        reason = "hidden"
    elseif anySegment(entry.path, isFatUnsafeSegment) then
        reason = "fat"
    elseif isTooLongOnReader(entry.path) then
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

local function cyrillicLower(letter)
    local byte = letter:byte(2)
    local lower
    if byte == 0x81 then
        lower = "\209\145"
    elseif byte < 0xA0 then
        lower = "\208" .. string.char(byte + 0x20)
    else
        lower = "\209" .. string.char(byte - 0x20)
    end
    return lower
end

local function folded(path)
    return (path:gsub("[A-Z]", string.lower):gsub("\208[\129\144-\175]", cyrillicLower))
end

local function isNote(path)
    return path:match(NOTE_EXTENSION) ~= nil
end

local function byPath(a, b)
    return a.path < b.path
end

local function byClaimOrder(a, b)
    local aNote, bNote = isNote(a.path), isNote(b.path)
    local result = aNote
    if aNote == bNote then
        result = byPath(a, b)
    end
    return result
end

function Paths.select(entries)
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
    table.sort(candidates, byClaimOrder)
    local claimed = {}
    for _, entry in ipairs(candidates) do
        local page = folded((Paths.target(entry.path)))
        if claimed[page] then
            table.insert(skipped, { path = entry.path, reason = "conflict" })
        else
            claimed[page] = true
            table.insert(selected, entry)
        end
    end
    table.sort(selected, byPath)
    table.sort(skipped, byPath)
    return selected, skipped
end

return Paths
