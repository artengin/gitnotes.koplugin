local Blocks = {}

local QUOTE = 0

local function columns(text)
    local result = 0
    for char in text:gmatch(".") do
        result = char == "\t" and result + 4 - result % 4 or result + 1
    end
    return result
end

local function indentOf(content)
    return columns(content:match("^[ \t]*"))
end

local function quoted(content)
    return content:match("^ ? ? ?> ?(.*)$")
end

local function opening(content)
    local stripped = content:match("^[ \t]*(.*)$")
    return stripped:match("^(```+)[^`]*$") or stripped:match("^(~~~+)")
end

local function closes(content, fence)
    local lead, run = content:match("^([ \t]*)([`~]+)%s*$")
    local fits = run and columns(lead) <= fence.base + 3 and #run >= #fence.run
    return fits and run == fence.run:sub(1, 1):rep(#run)
end

local function itemColumn(content)
    local lead, marker, gap, rest = content:match("^([ \t]*)([-*+])([ \t]*)(.*)$")
    if not lead then
        lead, marker, gap, rest = content:match("^([ \t]*)(%d+[.)])([ \t]*)(.*)$")
    end
    local empty = rest and not rest:find("%S")
    local result
    if lead and (gap ~= "" or empty) then
        local start = columns(lead) + #marker
        local width = columns(lead .. marker .. gap) - start
        result = start + ((empty or width > 4) and 1 or width)
    end
    return result, rest
end

local function marker(content)
    local quote, column, rest
    if content:find("^[ \t]*[-*+>%d]") then
        quote = quoted(content)
        column, rest = itemColumn(content)
    end
    return quote and QUOTE or column, quote or rest
end

local function outdented(content, column)
    local rest
    if not content:find("%S") then
        rest = content
    elseif indentOf(content) >= column then
        local at = 1
        while columns(content:sub(1, at - 1)) < column do
            at = at + 1
        end
        rest = content:sub(at)
    end
    return rest
end

local function continued(content, container)
    local rest
    if container == QUOTE then
        rest = quoted(content)
    else
        rest = outdented(content, container)
    end
    return rest
end

local function closeItems(items, indent)
    while items[#items] and items[#items] > indent do
        table.remove(items)
    end
end

local function indentedCode(content, indent, state)
    local blank = not content:find("%S")
    local items = state.items
    local result = not blank and indent >= (items[#items] or 0) + 4 and (state.indented or state.blank)
    local item = not blank and not result and itemColumn(content)
    if item or (not blank and not result and (state.blank or indent == 0)) then
        closeItems(items, indent)
    end
    if item then
        table.insert(items, item)
    end
    state.indented, state.blank = result, blank
    return result
end

local function itemFence(content)
    local text, base = content, 0
    local column, rest
    if content:find("```", 1, true) or content:find("~~~", 1, true) then
        column, rest = itemColumn(text)
    end
    while column and columns(text:sub(1, #text - #rest)) == column do
        text, base = rest, base + column
        column, rest = itemColumn(text)
    end
    return base > 0 and opening(text), base
end

local function isCode(line, state)
    local code = false
    if state.fence then
        local content, depth = Blocks.unquoted(line, state.fence.depth)
        code = depth == state.fence.depth and outdented(content, state.fence.base) ~= nil
        if not code or closes(content, state.fence) then
            state.fence, state.blank = nil, true
        end
    end
    if not code then
        local content, depth = Blocks.unquoted(line, math.huge)
        if depth ~= state.depth then
            state.items, state.depth = {}, depth
        end
        local indent = indentOf(content)
        local base = state.items[#state.items] or 0
        local run = indent <= base + 3 and opening(content)
        if run then
            closeItems(state.items, indent)
            state.fence = { run = run, depth = depth, base = state.items[#state.items] or 0 }
            code = true
        else
            code = indentedCode(content, indent, state)
            local inner, column = itemFence(content)
            if inner and not code then
                state.fence = { run = inner, depth = depth, base = column }
                code = true
            end
        end
    end
    return code
end

function Blocks.unquoted(line, limit)
    local content, depth = line, 0
    local rest = quoted(content)
    while rest and depth < limit do
        content, depth = rest, depth + 1
        rest = quoted(content)
    end
    return content, depth
end

function Blocks.inside(line, containers)
    local content, count = line, 0
    local rest = containers[1] and continued(content, containers[1])
    while rest do
        content, count = rest, count + 1
        rest = containers[count + 1] and continued(content, containers[count + 1])
    end
    return content, count
end

function Blocks.opened(line, containers)
    local content = line
    local container, rest = marker(content)
    while container do
        table.insert(containers, container)
        content = rest
        container, rest = marker(content)
    end
    return content
end

function Blocks.isItem(container)
    return container ~= nil and container ~= QUOTE
end

function Blocks.isListItem(content)
    return content:find("^ ? ? ?[-*+][ \t\r\n]") ~= nil or content:find("^ ? ? ?%d+[.)][ \t\r\n]") ~= nil
end

function Blocks.lines(text)
    local state = { blank = true, items = {}, depth = 0, indented = false }
    local lines, codes = {}, {}
    for line in text:gmatch("[^\n]*\n?") do
        table.insert(lines, line)
        table.insert(codes, isCode(line, state))
    end
    return lines, codes
end

return Blocks
