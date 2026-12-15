local Vault = require("gitnotes/vault")

local Prepare = {}

local NO_BREAK_SPACE = "\194\160"
local SPECIAL = "[\\!%[`]"
local IMAGES = { png = true, jpg = true, jpeg = true, gif = true, webp = true, svg = true }

local function trimmed(text)
    return text:match("^%s*(.*%S)") or ""
end

local function display(target)
    local parts = {}
    for part in target:gmatch("[^#]+") do
        table.insert(parts, part)
    end
    return trimmed(table.concat(parts, " > "))
end

local function parsed(content)
    local whole = trimmed(content)
    local target, alias = whole:match("^([^|]+)|(.*)$")
    local text = alias and trimmed(alias) or display(whole)
    target = trimmed(target or whole):gsub("\\$", "")
    return trimmed(target:gsub(NO_BREAK_SPACE, " ")), text
end

local function address(from, found)
    local result = Vault.relative(from, found)
    if result:find("#", 1, true) then
        result = result .. "?"
    end
    return result
end

local function isImage(path)
    local extension = (path:match("%.([^./]*)$") or ""):lower()
    return IMAGES[extension] ~= nil
end

local function picture(src, text)
    local width = text:match("^(%d+)$") or text:match("^(%d+)x%d+$")
    local result = '<span><img src="' .. src:gsub("&", "&amp;"):gsub('"', "&quot;") .. '"'
    if width then
        result = result .. ' width="' .. width .. '"'
    end
    return result .. "/></span>"
end

local function wikiLink(content, embed, context)
    local target, text = parsed(content)
    local found = context.vault:wiki(context.from, target:match("^[^#]*"))
    local result = text
    if found and embed and isImage(found) then
        result = picture(context.imagePrefix .. found, text)
    elseif found then
        result = "[" .. text .. "](<" .. address(context.from, found) .. ">)"
    end
    return result
end

local function codeEnd(line, from, length)
    local result
    local runStart, runEnd = line:find("`+", from)
    while runStart and not result do
        if runEnd - runStart + 1 == length then
            result = runEnd
        end
        runStart, runEnd = line:find("`+", runEnd + 1)
    end
    return result
end

local function inline(line, context)
    local parts = {}
    local position = 1
    local at = line:find(SPECIAL)
    while at do
        local first = line:match("^!?%[%[()", at)
        local resume = at + 1
        if line:find("^\\%p", at) then
            resume = at + 2
        elseif line:find("^`", at) then
            local _, ticks = line:find("^`+", at)
            resume = (codeEnd(line, ticks + 1, ticks - at + 1) or ticks) + 1
        elseif first then
            local close = line:find("]]", first + 1, true)
            local content = close and line:sub(first, close - 1)
            if content and not content:find("[[", 1, true) then
                table.insert(parts, line:sub(position, at - 1))
                table.insert(parts, wikiLink(content, line:sub(at, at) == "!", context))
                position = close + 2
                resume = position
            end
        end
        at = line:find(SPECIAL, resume)
    end
    table.insert(parts, line:sub(position))
    return table.concat(parts)
end

local function unquoted(line, limit)
    local content, depth = line, 0
    local rest = content:match("^ ? ? ?> ?(.*)$")
    while rest and depth < limit do
        content, depth = rest, depth + 1
        rest = content:match("^ ? ? ?> ?(.*)$")
    end
    return content, depth
end

local function opening(line)
    return line:match("^ ? ? ?(```+)[^`]*$") or line:match("^ ? ? ?(~~~+)")
end

local function closes(line, fence)
    local run = line:match("^ ? ? ?([`~]+)%s*$") or ""
    return #run >= #fence and run == fence:sub(1, 1):rep(#run)
end

local function isListItem(content)
    return content:find("^ ? ? ?[-*+][ \t\r\n]") ~= nil or content:find("^ ? ? ?%d+[.)][ \t\r\n]") ~= nil
end

local function indentedCode(content, state)
    local blank = not content:find("%S")
    local indented = content:find("^    ") ~= nil or content:find("^ ? ? ?\t") ~= nil
    local result = indented and (state.indented or state.blank and not state.list)
    if isListItem(content) then
        state.list = true
    elseif content:find("^%S") then
        state.list = false
    end
    state.indented, state.blank = result, blank
    return result
end

local function isCode(line, state)
    local code = false
    if state.fence then
        local content, depth = unquoted(line, state.fence.depth)
        code = depth == state.fence.depth
        if not code or closes(content, state.fence.run) then
            state.fence = nil
        end
    end
    if not code then
        local content, depth = unquoted(line, math.huge)
        local run = opening(content)
        if run then
            state.fence = { run = run, depth = depth }
            code = true
        else
            code = indentedCode(content, state)
        end
    end
    return code
end

function Prepare.note(text, from, vault, imagePrefix)
    local context = { from = from, vault = vault, imagePrefix = imagePrefix }
    local state = { blank = true, list = false, indented = false }
    local parts = {}
    for line in text:gmatch("[^\n]*\n?") do
        table.insert(parts, isCode(line, state) and line or inline(line, context))
    end
    return table.concat(parts)
end

return Prepare
