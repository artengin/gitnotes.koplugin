local Text = {}

function Text.startsWith(text, prefix)
    return text:sub(1, #prefix) == prefix
end

function Text.withSlash(dir)
    local result = dir
    if dir:sub(-1) ~= "/" then
        result = dir .. "/"
    end
    return result
end

function Text.dirname(path)
    return path:match("^(.*)/")
end

function Text.extension(path)
    return (path:match("%.([^./]+)$") or ""):lower()
end

function Text.trimmed(text)
    return text:match("^%s*(.*%S)") or ""
end

function Text.segments(path)
    local result = {}
    for segment in (path .. "/"):gmatch("([^/]*)/") do
        table.insert(result, segment)
    end
    return result
end

function Text.firstMatch(patterns, text, at)
    local result
    for _, pattern in ipairs(patterns) do
        result = result or text:match(pattern, at)
    end
    return result
end

function Text.byPath(a, b)
    return a.path < b.path
end

return Text
