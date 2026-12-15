local Vault = require("gitnotes/vault")

local Prepare = {}

local NO_BREAK_SPACE = "\194\160"
local SPECIAL = "[\\!%[`]"
local SCHEME = "^(%a[%w+.%-]*):"
local LOCAL = "^([^#?]*)[^#]*(.*)$"
local DEAD_SCHEMES = { obsidian = true, file = true, javascript = true }
local TITLES = { "^%s*()", '^%s+"[^"]*"%s*()', "^%s+'[^']*'%s*()", "^%s+%([^()]*%)%s*()" }
local IMAGES = { png = true, jpg = true, jpeg = true, gif = true, webp = true, svg = true }
local DROPPED = {
    "[!-,./:-@[-^`{-~]",
    "\194[\160-\191]",
    "\226[\128-\175][\128-\191]",
    "\227\128[\128-\191]",
    "\239\184\143",
    "\240\159[\128-\171][\128-\191]",
}

local function trimmed(text)
    return text:match("^%s*(.*%S)") or ""
end

local function slug(lower, text)
    local result = lower(text)
    for _, pattern in ipairs(DROPPED) do
        result = result:gsub(pattern, "")
    end
    return (result:gsub(" ", "-"))
end

local function unique(seen, base)
    local result = base
    while seen[result] do
        seen[base] = seen[base] + 1
        result = base .. "-" .. seen[base]
    end
    seen[result] = 0
    return result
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

local function headingId(subpath, lower)
    local last
    for part in subpath:gmatch("[^#]+") do
        last = trimmed(part)
    end
    return last and last:find("^[^%^]") and slug(lower, last)
end

local function address(from, found, id)
    local result = Vault.relative(from, found)
    if id then
        result = result .. "?pos=#" .. id
    elseif result:find("#", 1, true) then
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

local function resolved(context, found, name, subpath, embed, text, size)
    local id = headingId(subpath, context.lower)
    local result = text
    if found and embed and isImage(found) then
        result = picture(context.imagePrefix .. found, size)
    elseif found and context.inLink then
        result = text
    elseif found and name == "" and id then
        result = '<a href="#' .. id .. '">' .. text .. "</a>"
    elseif found then
        result = "[" .. text .. "](<" .. address(context.from, found, id) .. ">)"
    end
    return result
end

local function wikiLink(content, embed, context)
    local target, text = parsed(content)
    local name, subpath = target:match("^([^#]*)(.*)$")
    return resolved(context, context.vault:wiki(context.from, name), name, subpath, embed, text, text)
end

local function bracketEnd(line, open)
    local depth, result = 0, nil
    local at = line:find("[\\%[%]]", open)
    while at and not result do
        local char = line:sub(at, at)
        if char == "[" then
            depth = depth + 1
        elseif char == "]" then
            depth = depth - 1
            result = depth == 0 and at or nil
        end
        at = line:find("[\\%[%]]", at + (char == "\\" and 2 or 1))
    end
    return result
end

local function rawEnd(line, start)
    local depth, result = 0, nil
    local at = line:find("[%s%c\\()]", start)
    while at and not result do
        local char = line:sub(at, at)
        if char == "(" then
            depth = depth + 1
        elseif char == ")" and depth > 0 then
            depth = depth - 1
        elseif char ~= "\\" then
            result = at
        end
        at = line:find("[%s%c\\()]", at + (char == "\\" and 2 or 1))
    end
    return result or #line + 1
end

local function titleEnd(text, at, ending)
    local result
    for _, title in ipairs(TITLES) do
        result = result or text:match(title .. ending, at)
    end
    return result
end

local function destination(line, open)
    local start = line:match("^%(%s*()", open)
    local dest, after = line:match("^<([^<>\n]*)>()", start)
    if not line:find("^<", start) then
        after = rawEnd(line, start)
        dest = line:sub(start, after - 1)
    end
    local close = after and titleEnd(line, after, "%)")
    return close and dest, close
end

local function unescaped(text)
    return (text:gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

local inline

local function nested(text, context)
    local outer = context.inLink
    context.inLink = true
    local result = inline(text, context)
    context.inLink = outer
    return result
end

local function markdownLink(text, dest, tail, embed, context)
    local scheme = dest:match(SCHEME)
    local label, size
    if embed then
        label, size = text:match("^(.*)|(.*)$")
    else
        label = nested(text, context)
    end
    label, size = label or text, size or ""
    local result
    if dest == "" or scheme and DEAD_SCHEMES[scheme:lower()] then
        result = label
    elseif scheme and (embed or context.inLink) then
        local shown = label ~= "" and label or dest
        result = context.inLink and shown or "[" .. shown .. tail
    elseif scheme then
        result = "[" .. label .. tail
    else
        local name, subpath = dest:match(LOCAL)
        local found = context.vault:link(context.from, name)
        result = resolved(context, found, name, unescaped(subpath), embed, label, size)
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

function inline(line, context)
    local parts = {}
    local position = 1
    local at = line:find(SPECIAL)
    while at do
        local first = line:match("^!?%[%[()", at)
        local open = line:match("^!?()%[", at)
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
        elseif open then
            local close = bracketEnd(line, open)
            local dest, last
            if close and line:find("^%(", close + 1) then
                dest, last = destination(line, close + 1)
            end
            if dest then
                local text, tail = line:sub(open + 1, close - 1), line:sub(close, last)
                table.insert(parts, line:sub(position, at - 1))
                table.insert(parts, markdownLink(text, dest, tail, open > at, context))
                position = last + 1
                resume = position
            end
        end
        at = line:find(SPECIAL, resume)
    end
    table.insert(parts, line:sub(position))
    return table.concat(parts)
end

local function definition(line, context)
    local head, rest = line:match("^( ? ? ?%[[^%^%]][^%]]*%]:[ \t]*)(.*)$")
    local dest, tail = (rest or ""):match("^<([^<>\n]*)>(.*)$")
    if not dest then
        dest, tail = (rest or ""):match("^([^%s<]+)(.*)$")
    end
    local result
    if dest and titleEnd(tail, 1, "$") then
        local name, subpath = dest:match(LOCAL)
        local found = name ~= "" and context.vault:link(context.from, name)
        local id = headingId(unescaped(subpath), context.lower)
        result = found and head .. "<" .. address(context.from, found, id) .. ">" .. tail or line
    end
    return result or inline(line, context)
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

local function heading(line)
    local marks, start = line:match("^ ? ? ?(#+)[ \t]+()")
    local text = ""
    if marks and #marks <= 6 then
        text = trimmed(trimmed(line:sub(start)):gsub("^#+$", ""):gsub("[ \t]+#+$", ""))
    end
    return text ~= "" and start, text
end

local function anchored(line, start, text, context)
    local id = unique(context.seen, slug(context.lower, text))
    return line:sub(1, start - 1) .. '<a id="' .. id .. '"></a>' .. inline(line:sub(start), context)
end

local function frontMatterEnd(lines)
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
    return result
end

local function isUnderlined(lines, index, opens)
    local line, below = lines[index], lines[index + 1] or ""
    local paragraph = opens
        and line:find("%S")
        and not line:find("^ ? ? ?>")
        and not line:find("^ ? ? ?<")
        and not line:find("^ ? ? ?%[[^%]]+%]:")
        and not isListItem(line)
    local underline = below:find("^ ? ? ?=+%s*$") or below:find("^ ? ? ?%-+%s*$")
    return paragraph and underline
end

function Prepare.note(text, from, vault, imagePrefix, lower)
    local context = { from = from, vault = vault, imagePrefix = imagePrefix, lower = lower, seen = {} }
    local state = { blank = true, list = false, indented = false }
    local lines, codes = {}, {}
    for line in text:gmatch("[^\n]*\n?") do
        table.insert(lines, line)
        table.insert(codes, isCode(line, state))
    end
    local front = frontMatterEnd(lines)
    local parts = {}
    for index, line in ipairs(lines) do
        local result = line
        if not codes[index] then
            local start, title = heading(line)
            local opens = index == front + 1 or not (lines[index - 1] or ""):find("%S")
            if index <= front then
                result = inline(line, context)
            elseif start then
                result = anchored(line, start, title, context)
            elseif isUnderlined(lines, index, opens) then
                result = anchored(line, line:find("%S"), trimmed(line), context)
            else
                result = definition(line, context)
            end
        end
        table.insert(parts, result)
    end
    return table.concat(parts)
end

return Prepare
