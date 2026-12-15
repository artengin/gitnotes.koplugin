local Html = {}

local function set(names)
    local result = {}
    for name in names:gmatch("%S+") do
        result[name] = true
    end
    return result
end

Html.ELEMENTS = set([[
    a abbr address area article aside audio b base bdi bdo blockquote body br button canvas caption cite code col
    colgroup data datalist dd del details dfn dialog div dl dt em embed fieldset figcaption figure footer form
    h1 h2 h3 h4 h5 h6 head header hgroup hr html i iframe img input ins kbd label legend li link main map mark menu
    meta meter nav noscript object ol optgroup option output p param picture pre progress q rp rt ruby s samp script
    search section select slot small source span strong style sub summary sup table tbody td template textarea
    tfoot th thead time title tr track u ul var video wbr center font big tt strike
]])
Html.VOID = set("img br hr input source wbr col area embed meta link param track")
Html.RAW = set("pre script style textarea")
Html.BLOCKS = set([[
    address article aside base basefont blockquote body caption center col colgroup dd details dialog dir div dl dt
    fieldset figcaption figure footer form frame frameset h1 h2 h3 h4 h5 h6 head header hr html iframe legend li
    link main menu menuitem nav noframes ol optgroup option p param search section summary table tbody td tfoot th
    thead title tr track ul
]])

local VALUES = { '^"[^"]*"()', "^'[^']*'()", "^[^%s\"'=<>`]+()" }
local UNFINISHED = { "^%s*$", "^%s*=%s*$", '^%s*=%s*"[^"]*$', "^%s*=%s*'[^']*$", "^%s*/$" }
local ENTITIES = { "^&%a%w*;", "^&#%d+;", "^&#[xX]%x+;" }

local function unquoted(value)
    return value:match('^"(.*)"$') or value:match("^'(.*)'$") or value
end

local function attributeValue(text, start)
    local result
    for _, value in ipairs(VALUES) do
        result = result or text:match(value, start)
    end
    return result
end

local function unfinished(text, position)
    local result = false
    for _, pattern in ipairs(UNFINISHED) do
        result = result or text:find(pattern, position) ~= nil
    end
    return result
end

local function attributes(text, position)
    local result = {}
    local start = text:match("^%s+()[A-Za-z_:]", position)
    while start do
        local stop = text:match("^[A-Za-z_:][%w_.:%-]*()", start)
        local valueStart = text:match("^%s*=%s*()", stop)
        local valueEnd = valueStart and attributeValue(text, valueStart)
        local value = valueEnd and unquoted(text:sub(valueStart, valueEnd - 1))
        result[text:sub(start, stop - 1):lower()] = { from = valueStart, to = valueEnd and valueEnd - 1, value = value }
        position = valueEnd or stop
        start = (valueEnd or not valueStart) and text:match("^%s+()[A-Za-z_:]", position)
    end
    return result, position
end

function Html.tag(text, at)
    local slash, name, position = text:match("^<(/?)([A-Za-z][A-Za-z0-9%-]*)()", at)
    local found, rest = {}, position
    if slash == "" then
        found.attributes, rest = attributes(text, position)
    end
    local closed, finish = text:match("^%s*(/?)>()", rest or at)
    local result
    if name and finish and (slash == "" or closed == "") then
        result = { name = name:lower(), closing = slash == "/", closed = closed == "/", to = finish - 1 }
        result.attributes = found.attributes or {}
    end
    return result, name ~= nil and not finish and unfinished(text, rest)
end

function Html.autolinkEnd(text, at)
    return text:match("^<%a[%w+.%-]+:[^%s<>]*>()", at)
        or text:match("^<[%w.!#$%%&'*+/=?^_`{|}~%-]+@[%w%-]+[%w.%-]*>()", at)
end

function Html.isEntity(text, at)
    local result = false
    for _, entity in ipairs(ENTITIES) do
        result = result or text:find(entity, at) ~= nil
    end
    return result
end

function Html.escaped(text)
    return (
        text:gsub("()([&<])", function(at, char)
            local result = char == "<" and "&lt;" or "&amp;"
            return Html.isEntity(text, at) and char or result
        end)
    )
end

return Html
