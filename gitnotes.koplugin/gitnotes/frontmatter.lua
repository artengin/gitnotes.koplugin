local trimmed = require("gitnotes/text").trimmed

local FrontMatter = {}

local PLAIN = "[\\`*_%[%]~$|<&]"
local ENTITIES = { ["<"] = "&lt;", ["&"] = "&amp;" }

local function plain(text)
    return (text:gsub(PLAIN, function(char)
        return ENTITIES[char] or "\\" .. char
    end))
end

local function scalar(text)
    return text:match('^"(.*)"$') or text:match("^'(.*)'$") or text
end

local function joined(text, more, separator)
    local result = text .. separator .. more
    if text == "" or more == "" then
        result = text .. more
    end
    return result
end

local function flowItems(inner)
    local result, position = "", 1
    while position <= #inner do
        local item, after = inner:match('^%s*"([^"]*)"%s*,?()', position)
        if not item then
            item, after = inner:match("^%s*'([^']*)'%s*,?()", position)
        end
        if not item then
            item, after = inner:match("^%s*([^,]*),?()", position)
            item = trimmed(item)
        end
        result = joined(result, item, ", ")
        position = after
    end
    return result
end

local function value(text)
    local result = scalar(text)
    if text:find("^%[[^%[].*%]$") then
        result = flowItems(text:sub(2, -2))
    elseif text:find("^[|>][-+]?%d*$") or text == "[]" then
        result = ""
    end
    return result
end

local function markdown(text, link)
    local parts, position = {}, 1
    local open = text:find("[[", 1, true)
    while open do
        local close = text:find("]]", open + 3, true)
        local content = close and text:sub(open + 2, close - 1)
        local resume = open + 1
        if content and not content:find("[[", 1, true) then
            local embed = text:sub(open - 1, open - 1) == "!" and open > position
            table.insert(parts, plain(text:sub(position, open - (embed and 2 or 1))))
            table.insert(parts, link(content, embed))
            position = close + 2
            resume = position
        end
        open = text:find("[[", resume, true)
    end
    table.insert(parts, plain(text:sub(position)))
    return table.concat(parts)
end

local function property(line)
    local key, rest = line:match("^([^%s#%-][^:]*):[ \t]+(.*)$")
    return key or line:match("^([^%s#%-][^:]*):$"), rest
end

local function isSkipped(line)
    return not line:find("%S") or line:find("^%s*#") ~= nil
end

local function properties(lines, last)
    local entries = {}
    for index = 2, last - 1 do
        local line = lines[index]:gsub("\r?\n$", "")
        local key, rest = property(line)
        local entry = entries[#entries]
        if not isSkipped(line) then
            if key then
                table.insert(entries, { key = scalar(trimmed(key)), text = value(trimmed(rest or "")) })
            elseif entry then
                local item = line:match("^%s*%-%s+(.*)$") or line:match("^%s*%-$") and ""
                if item then
                    entry.text = joined(entry.text, scalar(trimmed(item)), ", ")
                else
                    entry.text = joined(entry.text, trimmed(line), " ")
                end
            end
        end
    end
    return entries
end

local function isFrontMatter(lines, last)
    local index, empty = 2, true
    while index < last and isSkipped(lines[index]) do
        empty = empty and not lines[index]:find("%S")
        index = index + 1
    end
    local first = index < last and trimmed(lines[index])
    return first and property(first) ~= nil or not first and empty
end

function FrontMatter.last(lines)
    local result = 0
    if lines[1]:find("^%-%-%-%s*$") then
        local index = 2
        while lines[index] and result == 0 do
            if lines[index]:find("^%-%-%-%s*$") or lines[index]:find("^%.%.%.%s*$") then
                result = index
            end
            index = index + 1
        end
    end
    return isFrontMatter(lines, result) and result or 0
end

function FrontMatter.lines(lines, last, link)
    local result = {}
    for _, entry in ipairs(properties(lines, last)) do
        if entry.text ~= "" then
            table.insert(result, "**" .. plain(entry.key) .. ":** " .. markdown(entry.text, link))
        end
    end
    return result
end

return FrontMatter
