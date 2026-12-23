local Blocks = require("gitnotes/blocks")
local FrontMatter = require("gitnotes/frontmatter")
local Html = require("gitnotes/html")
local Text = require("gitnotes/text")
local Vault = require("gitnotes/vault")

local trimmed, extension = Text.trimmed, Text.extension

local Prepare = {}

local NO_BREAK_SPACE = "\194\160"
local SPECIAL = "[\\!%[`=<&$^]"
local RED_OR_BLUE = "^\240\159\148[\180\181]()"
local OTHER_COLOURS = "^\240\159\159[\160-\163\165-\170]()"
local SCHEME = "^(%a[%w+.%-]*):"
local LOCAL = "^([^#?]*)[^#]*(.*)$"
local DEAD_SCHEMES = { obsidian = true, file = true, javascript = true }
local TITLES = { "^%s*()", '^%s+"[^"]*"%s*()', "^%s+'[^']*'%s*()", "^%s+%([^()]*%)%s*()" }
local TASKS = { "^([ \t>]*[-*+][ \t]+)%[([ xX])%]([ \t])", "^([ \t>]*%d+[.)][ \t]+)%[([ xX])%]([ \t])" }
local BOXES = { [" "] = "\226\152\144", x = "\226\152\145", X = "\226\152\145" }
local BREAKS = {
    "^ ? ? ?%-[ \t]*%-[ \t]*%-[%- \t]*%s*$",
    "^ ? ? ?%*[ \t]*%*[ \t]*%*[%* \t]*%s*$",
    "^ ? ? ?_[ \t]*_[ \t]*_[_ \t]*%s*$",
}
local FOOTNOTE = "^ ? ? ?%[%^([^%s%]]+)%]:"
local IMAGES = { png = true, jpg = true, jpeg = true, gif = true, webp = true, svg = true }
local PAGED = { pdf = true, djvu = true }
local DROPPED = {
    "[!-,./:-@[-^`{-~]",
    "\194[\160-\191]",
    "\226[\128-\175][\128-\191]",
    "\227\128[\128-\191]",
    "\239\184\143",
    "\240\159[\128-\171][\128-\191]",
}

local function split(line)
    local ending = line:sub(-2) == "\r\n" and "\r\n" or line:sub(-1) == "\n" and "\n" or ""
    return line:sub(1, #line - #ending), ending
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

local function placeOf(subpath, found, context)
    local anchor, kind = trimmed(subpath:sub(2)), extension(found)
    local result
    if kind == "md" and found == context.from and context.ids[anchor] then
        result = "#" .. anchor
    elseif kind == "md" then
        local id = headingId(subpath, context.lower)
        result = id and "#" .. id
    elseif PAGED[kind] then
        result = anchor:match("page=(%d+)")
    elseif anchor ~= "" then
        result = "#" .. anchor
    end
    return result
end

local function address(from, found, place)
    local result = Vault.relative(from, found)
    if place then
        result = result .. "?pos=" .. place:gsub("<", "&lt;"):gsub(">", "&gt;")
    elseif result:find("#", 1, true) then
        result = result .. "?"
    end
    return result
end

local function isImage(path)
    return IMAGES[extension(path)] ~= nil
end

local function attribute(text)
    return (text:gsub("&", "&amp;"):gsub('"', "&quot;"))
end

local function picture(src, text)
    local width = text:match("^(%d+)$") or text:match("^(%d+)x%d+$")
    local result = '<span><img src="' .. attribute(src) .. '"'
    if width then
        result = result .. ' width="' .. width .. '"'
    end
    return result .. "/></span>"
end

local function resolved(context, found, name, subpath, embed, text, size)
    local place = found and placeOf(subpath, found, context)
    local result = text
    if found and embed and isImage(found) then
        result = picture(context.imagePrefix .. found, size)
    elseif found and context.inLink then
        result = text
    elseif found and name == "" and place then
        result = '<a href="' .. attribute(place) .. '">' .. text .. "</a>"
    elseif found then
        result = "[" .. text .. "](<" .. address(context.from, found, place) .. ">)"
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

local function escapeToken(line, at)
    return nil, line:find("^\\%p", at) and at + 2
end

local function codeToken(line, at)
    local _, ticks = line:find("^`+", at)
    return nil, (codeEnd(line, ticks + 1, ticks - at + 1) or ticks) + 1
end

local function wikiToken(line, at, context)
    local first = line:match("^!?%[%[()", at)
    local close = line:find("]]", first + 1, true)
    local content = close and line:sub(first, close - 1)
    local text, after
    if content and not content:find("[[", 1, true) then
        text, after = wikiLink(content, line:sub(at, at) == "!", context), close + 2
    end
    return text, after
end

local function linkToken(line, at, context)
    local open = line:match("^!?()%[", at)
    local close = bracketEnd(line, open)
    local dest, last
    if close and line:find("^%(", close + 1) then
        dest, last = destination(line, close + 1)
    end
    local text, after
    if dest then
        text = markdownLink(line:sub(open + 1, close - 1), dest, line:sub(close, last), open > at, context)
        after = last + 1
    end
    return text, after
end

local function noteReference(key, body, context)
    local notes = context.notes
    local number = key and notes.numbers[key]
    local first = not number
    if first then
        table.insert(notes.bodies, body)
        number = #notes.bodies
    end
    if key then
        notes.numbers[key] = number
    end
    local id = first and ' id="fnref:' .. number .. '"' or ""
    return '<sup><a href="#fn:' .. number .. '" role="doc-noteref"' .. id .. ">" .. number .. "</a></sup>"
end

local function bracketToken(line, at, context)
    local label, labelEnd = line:match("^%[%^([^%s%]]+)%]()", at)
    local key = label and context.lower(label)
    local text, after
    if key and context.notes.definitions[key] and not context.inLink and not context.html then
        text, after = noteReference(key, context.notes.definitions[key], context), labelEnd
    elseif line:find("^!?%[%[", at) then
        text, after = wikiToken(line, at, context)
    elseif line:find("^!?%[", at) then
        text, after = linkToken(line, at, context)
    end
    return text, after
end

local function markToken(line, at, context, scan)
    local text, after
    if scan.mark and line:find("^==", at) and not line:find("^%s", at - 1) then
        text, after = "</mark>", at + 2
        scan.mark = nil
    elseif not scan.mark and not context.html and line:find("^==[^%s=]", at) then
        local color = line:match(RED_OR_BLUE, at + 2) or line:match(OTHER_COLOURS, at + 2)
        text, after = "<mark>", color or at + 2
        scan.mark, scan.opener = #scan.parts + 2, line:sub(at, after - 1)
    end
    return text, after
end

local function imageFound(tag, context)
    local source = tag.attributes.src and tag.attributes.src.value or ""
    local name = source:match(LOCAL)
    local found = context.vault:link(context.from, name)
    return found and isImage(found) and found
end

local function imageTag(line, at, tag, context)
    local found, src = imageFound(tag, context), tag.attributes.src
    local result = Html.escaped(tag.attributes.alt and tag.attributes.alt.value or "")
    if found then
        result = line:sub(at, src.from - 1) .. '"' .. attribute(context.imagePrefix .. found) .. '"'
        result = result .. line:sub(src.to + 1, tag.to - 1) .. (tag.closed and ">" or " />")
    end
    return result
end

local function angleToken(line, at, context)
    local tag, autolink = Html.tag(line, at), Html.autolinkEnd(line, at)
    local text, after
    if autolink then
        after = autolink
    elseif line:find("^<!%-%-", at) then
        local close = line:find("-->", at + 4, true)
        after = close and close + 3 or #line + 1
        context.comment = not close and (line:sub(1, at - 1):find("^ ? ? ?$") and "block" or "inline")
    elseif tag and not Html.ELEMENTS[tag.name] then
        text, after = "&lt;", at + 1
    elseif tag and tag.name == "img" and not tag.closing then
        text, after = imageTag(line, at, tag, context), tag.to + 1
    elseif tag and Html.VOID[tag.name] and not tag.closing and not tag.closed then
        text, after = line:sub(at, tag.to - 1) .. " />", tag.to + 1
    elseif tag then
        after = tag.to + 1
    end
    return text, after
end

local function ampersandToken(line, at, context)
    return context.html and not Html.isEntity(line, at) and "&amp;" or nil, at + 1
end

local function longestTicks(text)
    local result = 0
    for run in text:gmatch("`+") do
        result = math.max(result, #run)
    end
    return result
end

local function formulaEnd(line, at)
    local double = line:find("^%$%$", at) ~= nil
    local position = at + (double and 2 or 1)
    local result
    if double or not line:find("^[ \t]", position) then
        position = line:find("[\\`$]", position)
        while position and not result do
            local after = position + 1
            if line:find("^\\", position) then
                after = position + 2
            elseif line:find("^`", position) then
                after = select(2, codeToken(line, position))
            elseif double and line:find("^%$%$", position) then
                result = position + 1
            elseif not double and not line:find("^[ \t]", position - 1) then
                result = not line:find("^%d", position + 1) and position or nil
            end
            position = line:find("[\\`$]", after)
        end
    end
    return result
end

local function dollarToken(line, at, context)
    local finish = not context.html and formulaEnd(line, at)
    local text, after = nil, at + 1
    if finish then
        local fence = ("`"):rep(longestTicks(line:sub(at, finish)) + 1)
        text, after = fence .. line:sub(at, finish) .. fence, finish + 1
    elseif not context.html then
        text = "\\$"
    end
    return text, after
end

local function inlineNoteToken(line, at, context)
    local close = line:find("^%^%[", at) and bracketEnd(line, at + 1)
    local text, after
    if close and close > at + 2 and not context.inLink and not context.html then
        text, after = noteReference(nil, { line:sub(at + 2, close - 1) }, context), close + 1
    end
    return text, after
end

local TOKENS = {
    ["\\"] = escapeToken,
    ["`"] = codeToken,
    ["["] = bracketToken,
    ["!"] = bracketToken,
    ["="] = markToken,
    ["<"] = angleToken,
    ["&"] = ampersandToken,
    ["$"] = dollarToken,
    ["^"] = inlineNoteToken,
}

local function scanned(line, start, pattern, tokens, context)
    local scan, position = { parts = {} }, 1
    local at = line:find(pattern, start)
    while at do
        local text, after = tokens[line:sub(at, at)](line, at, context, scan)
        if text then
            table.insert(scan.parts, line:sub(position, at - 1))
            table.insert(scan.parts, text)
            position = after
        end
        at = line:find(pattern, after or at + 1)
    end
    table.insert(scan.parts, line:sub(position))
    return scan
end

function inline(line, context)
    local start = 1
    if context.comment then
        local close = line:find("-->", 1, true)
        start = close and close + 3 or #line + 1
        context.comment = not close and context.comment
    end
    local scan = scanned(line, start, SPECIAL, TOKENS, context)
    if scan.mark then
        scan.parts[scan.mark] = scan.opener
    end
    return table.concat(scan.parts)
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
        local place = found and placeOf(unescaped(subpath), found, context)
        result = found and head .. "<" .. address(context.from, found, place) .. ">" .. tail or line
    end
    return result or inline(line, context)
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

local function calloutName(kind, lower)
    local name = lower((trimmed(kind:match("^[^|]*")):gsub("%s+", "-"):gsub("-", " ")))
    return (name:gsub("^%l", string.upper))
end

local function calloutTitle(line, depthAbove, context)
    local content, depth = Blocks.unquoted(line, math.huge)
    local kind, after = content:match("^%[!([^%]]+)%][+-]?()")
    local result
    if kind and depth > depthAbove and not content:find("^%S", after) then
        local body, ending = split(content)
        local title = trimmed(body:sub(after))
        title = title == "" and calloutName(kind, context.lower) or inline(title, context)
        result = line:sub(1, #line - #content) .. "<strong>" .. title .. "</strong>" .. ending
    end
    return result
end

local function tasked(line)
    local result = line
    for _, task in ipairs(TASKS) do
        result = result:gsub(task, function(marker, mark, space)
            return marker .. BOXES[mark] .. space
        end)
    end
    return result
end

local function commentToken(line, at)
    local close = line:find("^%%%%", at) and line:find("%%", at + 2, true)
    return close and "", close and close + 2
end

local function formulaToken(line, at)
    local finish = formulaEnd(line, at)
    return nil, finish and finish + 1
end

local COMMENT_TOKENS = {
    ["\\"] = escapeToken,
    ["`"] = codeToken,
    ["%"] = commentToken,
    ["$"] = formulaToken,
}

local function commentFree(line)
    local result = line
    if line:find("%%", 1, true) then
        result = table.concat(scanned(line, 1, "[\\`%%$]", COMMENT_TOKENS).parts)
    end
    return result
end

local function withoutBlockId(line)
    local body, ending = split(line)
    local at = body:find("^", 1, true) and body:match("()%^[A-Za-z0-9%-]+[ \t]*$")
    local before = at and body:sub(1, at - 1) or ""
    local result = line
    if at and not before:find("%S") then
        result = nil
    elseif before:find("[ \t]$") then
        result = before:match("^(.*%S)") .. ending
    end
    return result
end

local function broken(line)
    local body, ending = split(line)
    local result = line
    if ending ~= "" and body:find("%S") and body:sub(-1) ~= "\\" and body:sub(-2) ~= "  " then
        result = body .. "  " .. ending
    end
    return result
end

local function frontMatter(lines, front, context)
    local ending = lines[1]:match("\r?\n$") or "\n"
    local parts = {}
    local function link(content, embed)
        return wikiLink(content, embed, context)
    end
    for _, property in ipairs(FrontMatter.lines(lines, front, link)) do
        table.insert(parts, broken(property .. ending))
    end
    if #parts > 0 then
        table.insert(parts, ending)
    end
    return table.concat(parts)
end

local function isUnderlined(lines, index, opens)
    local line, below = lines[index], lines[index + 1] or ""
    local paragraph = opens
        and line:find("%S")
        and not line:find("^ ? ? ?>")
        and not line:find("^ ? ? ?<")
        and not line:find("^ ? ? ?%[[^%]]+%]:")
        and not Blocks.isListItem(line)
    local underline = below:find("^ ? ? ?=+%s*$") or below:find("^ ? ? ?%-+%s*$")
    return paragraph and underline
end

local function isIndented(line)
    return line:find("%S") and (line:find("^    ") or line:find("^ ? ? ?\t")) ~= nil
end

local function isBreak(line)
    local result = false
    for _, pattern in ipairs(BREAKS) do
        result = result or line:find(pattern) ~= nil
    end
    return result
end

local function htmlBlock(line, opens, context)
    local start, slash, name, after = line:match("^ ? ? ?()<(/?)([A-Za-z][A-Za-z0-9%-]*)()")
    local lowered = name and name:lower()
    local bounded = name and (line:find("^[%s>]", after) or line:find("^/>", after) or after > #line)
    local tag = name and opens and Html.tag(line, start)
    local result
    if bounded and Html.RAW[lowered] and slash == "" then
        result = "</" .. lowered .. ">"
    elseif bounded and Html.BLOCKS[lowered] then
        result = "blank"
    elseif tag and Html.ELEMENTS[tag.name] and not Html.RAW[tag.name] and line:find("^%s*$", tag.to + 1) then
        result = (tag.name ~= "img" or imageFound(tag, context)) and "blank"
    end
    return result
end

local function isLazy(line, code)
    return line:find("%S")
        and not isBreak(line)
        and not code
        and not line:find(FOOTNOTE)
        and not heading(line)
        and not line:find("^ ? ? ?[>|]")
        and not line:find("^ ? ? ?<[!?]")
        and not htmlBlock(line, false)
        and not line:find("^[ \t>]*%$%$")
        and not Blocks.isListItem(line)
end

local function noteLine(line)
    return (line:gsub("^    ", ""):gsub("^ ? ? ?\t", ""):gsub("\r?\n$", ""))
end

local function footnoteBody(lines, codes, index)
    local body, last = { noteLine(lines[index]:match("^ ? ? ?%[%^[^%s%]]+%]:[ \t]*(.*)$")) }, index
    while isLazy(lines[last + 1] or "", codes[last + 1]) do
        last = last + 1
        table.insert(body, trimmed(lines[last]))
    end
    local next = last + 1
    while lines[next] and (isIndented(lines[next]) or not lines[next]:find("%S")) do
        if isIndented(lines[next]) then
            for line = last + 1, next do
                table.insert(body, noteLine(lines[line]))
            end
            last = next
        end
        next = next + 1
    end
    return body, last
end

local function unfinishedAngle(line, at, _, scan)
    local after
    if line:find("^<!%-%-", at) then
        local close = line:find("-->", at + 4, true)
        scan.comment = not close
        after = close and close + 3 or #line + 1
    else
        local tag, isOpen = Html.tag(line, at)
        scan.tag = isOpen and at or nil
        after = isOpen and #line + 1 or tag and tag.to + 1
    end
    return nil, after
end

local function unfinishedCode(line, at, _, scan)
    local _, ticks = line:find("^`+", at)
    local length = ticks - at + 1
    local close = codeEnd(line, ticks + 1, length)
    scan.ticks = scan.ticks or not close and length or nil
    return nil, (close or ticks) + 1
end

local UNFINISHED_TOKENS = {
    ["\\"] = escapeToken,
    ["`"] = unfinishedCode,
    ["<"] = unfinishedAngle,
    ["$"] = formulaToken,
}

local function unfinished(line)
    local result = {}
    if line:find("[<`]") then
        result = scanned(line, 1, "[\\`<$]", UNFINISHED_TOKENS)
    end
    return result
end

local function endsInComment(line, isComment)
    local start = not isComment and 1 or line:match("%-%->()")
    return not start or line:find("<!--", start, true) and unfinished(line:sub(start)).comment
end

local function footnotes(lines, codes, front, context)
    local definitions, removed, comment = {}, {}, false
    local index = front + 1
    while index <= #lines do
        local line, last = lines[index], index
        local label = not codes[index] and not comment and line:match(FOOTNOTE)
        if comment or not codes[index] then
            comment = endsInComment(line, comment)
        end
        if label then
            local body
            body, last = footnoteBody(lines, codes, index)
            definitions[context.lower(label)] = definitions[context.lower(label)] or body
            for taken = index, last do
                removed[taken] = true
            end
        end
        index = last + 1
    end
    return { definitions = definitions, numbers = {}, bodies = {} }, removed
end

local function footnoteList(context, ending)
    local parts = { ending, broken("---" .. ending), ending }
    context.html, context.comment = nil, nil
    for number, body in ipairs(context.notes.bodies) do
        for index, text in ipairs(body) do
            local line = inline(text, context)
            if index == 1 then
                line = number .. '. <a id="fn:' .. number .. '"></a>' .. line
            elseif line ~= "" then
                line = "    " .. line
            end
            if index == #body then
                line = line .. ' <a href="#fnref:' .. number .. '">\226\134\169</a>'
            end
            table.insert(parts, broken(line .. ending))
        end
    end
    return #context.notes.bodies > 0 and table.concat(parts) or ""
end

local function outerIds(lines, codes, lower)
    local ids = {}
    for index, line in ipairs(lines) do
        local start, title = heading(line)
        if not codes[index] and start then
            ids[slug(lower, title)] = true
        elseif not codes[index] and isUnderlined(lines, index, not (lines[index - 1] or ""):find("%S")) then
            ids[slug(lower, trimmed(line))] = true
        end
    end
    return ids
end

local function innerHeading(line, lines, context)
    local text = Blocks.opened(line, {})
    local head = line:sub(1, #line - #text)
    local start, title = heading(text)
    local result
    if head ~= "" and start and not head:find("     $") and not head:find("\t\t$") then
        context.outer = context.outer or outerIds(lines, context.codes, context.lower)
        if not context.outer[slug(context.lower, title)] then
            result = anchored(line, #head + start, title, context)
        end
    end
    return result
end

local function markdown(line, index, lines, opens, context)
    local start, title = heading(line)
    local _, depthAbove = Blocks.unquoted(lines[index - 1] or "", math.huge)
    local result = calloutTitle(line, depthAbove, context)
    if result == nil and start then
        result = anchored(line, start, title, context)
    elseif result == nil and isUnderlined(lines, index, opens) then
        result = anchored(line, line:find("%S"), trimmed(line), context)
    elseif result == nil then
        result = innerHeading(line, lines, context) or definition(line, context)
    end
    return result
end

local function mathEnd(content, lines, codes, index)
    local rest = content:match("^[ \t>]*%$%$(.*)$")
    local result
    if rest and rest:find("$$", 1, true) then
        result = rest:find("%$%$%s*$") and index
    elseif rest then
        local next = index + 1
        while not result and not codes[next] and (lines[next] or ""):find("%S") do
            result = lines[next]:find("$$", 1, true) and next
            next = next + 1
        end
    end
    return result
end

local function isCommentStart(content)
    return content:find("^ *%%%%[^%%\n]*\n?$") ~= nil
end

local function isCommentLazy(content, lines, codes, index, containers)
    local above = Blocks.inside(lines[index - 1], containers)
    return above:find("%S") and isLazy(content, codes[index])
end

local function isLeft(line, containers)
    local _, count = Blocks.inside(line or "", containers)
    return count < #containers
end

local function withoutText(head, isItem, isComment, line)
    local _, ending = split(line)
    local result
    if isItem then
        result = head .. "&nbsp;" .. ending
    elseif head:find("%S") then
        result = head:match("^(.*%S)") .. ending
    elseif not isComment then
        result = ending
    end
    return result
end

local function afterFormula(line)
    local close = line:find("$$", 1, true)
    return line:sub(1, close - 1) .. withoutBlockId(commentFree(line:sub(close)))
end

local function afterComment(line, content, close, state)
    local rest = content:sub(close + 2)
    state.comment = isCommentStart(rest)
    local text = not state.comment and commentFree(rest) or ""
    return text:find("%S") and withoutBlockId(line:sub(1, #line - #content) .. text)
end

local function commented(lines, index, content, state)
    local line, close = lines[index], content:find("%%", 1, true)
    local result
    if close then
        result = afterComment(line, content, close, state)
    elseif not content:find("%S") then
        result = isLeft(lines[index + 1], state.containers) and line
    end
    return result
end

local function shown(lines, codes, index, content, count, state)
    local line = lines[index]
    local containers = { unpack(state.containers, 1, count) }
    local rest = Blocks.opened(content, containers)
    local isItem = #containers > count and Blocks.isItem(containers[#containers])
    rest = rest:sub(isItem and rest:match("^%[[ xX]%][ \t]+()") or 1)
    local head = line:sub(1, #line - #rest)
    state.containers = containers
    state.formula = mathEnd(rest, lines, codes, index) or index
    state.comment = isCommentStart(rest)
    local result, text = line, commentFree(rest)
    if state.comment or rest:find("%S") and not text:find("%S") then
        result = withoutText(head, isItem, state.comment, line)
    elseif state.formula == index then
        result = withoutBlockId(head .. text)
    end
    return result
end

local function visible(lines, codes, index, state)
    local line = lines[index]
    local content, count = Blocks.inside(line, state.containers)
    if state.comment and count < #state.containers then
        state.comment = isCommentLazy(content, lines, codes, index, { unpack(state.containers, 1, count) })
    end
    local result
    if state.comment then
        result = commented(lines, index, content, state)
    elseif index == state.formula then
        result = afterFormula(line)
    elseif codes[index] or index < state.formula then
        result = line
    else
        result = shown(lines, codes, index, content, count, state)
    end
    return result
end

local function cleaned(lines, codes, front)
    local kept, keptCodes, state = {}, {}, { containers = {}, formula = 0 }
    for index, line in ipairs(lines) do
        local result = line
        if index > front then
            result = visible(lines, codes, index, state)
        end
        if result then
            table.insert(kept, result)
            table.insert(keptCodes, codes[index])
        end
    end
    return kept, keptCodes
end

local function mathBlock(lines, index, last)
    local body = table.concat(lines, "", index, last)
    local ending, closing = lines[index]:match("\r?\n$") or "\n", body:match("\r?\n$")
    local fence = lines[index]:match("^[ \t>]*") .. ("`"):rep(math.max(3, longestTicks(body) + 1))
    return fence .. ending .. body .. (closing and "" or ending) .. fence .. (closing or "")
end

local function formatted(line, index, lines, front, context)
    local opens = index == front + 1 or not (lines[index - 1] or ""):find("%S")
    context.html = context.html or not context.comment and htmlBlock(line, opens, context)
    local result
    if context.html or context.comment then
        result = inline(line, context)
    else
        result = markdown(tasked(line), index, lines, opens, context)
    end
    if context.html and context.html ~= "blank" and line:lower():find(context.html, 1, true) then
        context.html = nil
    end
    return context.comment and result or broken(result)
end

local function withTag(line, lines, codes, removed, last, start)
    local joined, next, tag, isOpen = line, last, nil, true
    while isOpen and (lines[next + 1] or ""):find("%S") and not codes[next + 1] and not removed[next + 1] do
        next = next + 1
        joined = joined .. lines[next]
        tag, isOpen = Html.tag(joined, start)
    end
    if tag and Html.ELEMENTS[tag.name] then
        line, last = joined, next
    end
    return line, last
end

local function continues(content, code)
    local text = content:match("^[ \t]*(.*)$")
    return isLazy(text, code) and not text:find("^=+%s*$")
end

local function withCode(line, lines, codes, last, ticks)
    local _, depth = Blocks.unquoted(line, math.huge)
    local text = Blocks.opened(line, {})
    local next, close = last, nil
    local follows = continues(text, false) and not text:find("^%[![^%[]")
    while follows and not close do
        next = next + 1
        local content = Blocks.unquoted(lines[next] or "", depth)
        follows = continues(content, codes[next])
        close = follows and codeEnd(content, 1, ticks)
    end
    if close then
        line, last = line .. table.concat(lines, "", last + 1, next), next
    end
    return line, last
end

local function whole(lines, codes, removed, index, context)
    local line, last, previous = lines[index], index, nil
    while not context.comment and last ~= previous do
        previous = last
        local scan = unfinished(line)
        if scan.ticks and not context.html then
            line, last = withCode(line, lines, codes, last, scan.ticks)
        end
        if scan.tag and last == previous then
            line, last = withTag(line, lines, codes, removed, last, scan.tag)
        end
    end
    return line, last
end

local function addId(ids, found)
    local id = found and found.value or ""
    if id ~= "" then
        ids[id] = true
    end
end

local function idToken(line, at, ids)
    local tag, after = Html.tag(line, at), nil
    if line:find("^<!%-%-", at) then
        after = line:match("%-%->()", at + 4) or #line + 1
    elseif tag and Html.ELEMENTS[tag.name] then
        addId(ids, tag.attributes.id)
        addId(ids, tag.name == "a" and tag.attributes.name)
        after = tag.to + 1
    end
    return nil, after
end

local ID_TOKENS = { ["\\"] = escapeToken, ["`"] = codeToken, ["<"] = idToken, ["$"] = formulaToken }

local function writtenIds(lines, codes)
    local ids, comment = {}, false
    for index, line in ipairs(lines) do
        if (comment or not codes[index]) and line:find("[<>]") then
            local start = not comment and 1 or line:match("%-%->()")
            if start then
                scanned(line, start, "[\\`<$]", ID_TOKENS, ids)
            end
            comment = endsInComment(line, comment)
        end
    end
    return ids
end

function Prepare.note(text, from, vault, imagePrefix, lower)
    local context = { from = from, vault = vault, imagePrefix = imagePrefix, lower = lower, seen = {} }
    local lines, codes = Blocks.lines(text)
    local front = FrontMatter.last(lines)
    lines, codes = cleaned(lines, codes, front)
    context.codes, context.ids = codes, writtenIds(lines, codes)
    local removed
    context.notes, removed = footnotes(lines, codes, front, context)
    local parts = { front > 0 and frontMatter(lines, front, context) or "" }
    local index = front + 1
    while index <= #lines do
        local line, last = lines[index], index
        if not line:find("%S") then
            context.html = context.html ~= "blank" and context.html or nil
            context.comment = context.comment ~= "inline" and context.comment or nil
        end
        local closing = not codes[index]
            and not context.html
            and not context.comment
            and mathEnd(line, lines, codes, index)
        if removed[index] then
            line = ""
        elseif closing then
            last = closing
            line = mathBlock(lines, index, last)
        elseif not codes[index] then
            line, last = whole(lines, codes, removed, index, context)
            line = formatted(line, index, lines, front, context)
        end
        table.insert(parts, line)
        index = last + 1
    end
    local result = table.concat(parts)
    local ending = text:match("\r?\n") or "\n"
    local list = footnoteList(context, ending)
    if list ~= "" and result:sub(-1) ~= "\n" then
        result = result .. ending
    end
    return result .. list
end

return Prepare
