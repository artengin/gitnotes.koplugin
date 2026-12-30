local dirname = require("gitnotes/text").dirname

local Files = {}

function Files.extension(path)
    return path:match("(%.[^./]*)$") or ""
end

function Files.move(tools, from, to, tag)
    local fs = tools.fs
    local hops = { from, to }
    if tools.lower(from) == tools.lower(to) then
        hops = { from, dirname(from) .. "/.gitnotes-" .. tag .. Files.extension(to), to }
    end
    local ok = fs.makePath(dirname(to))
    local at = 1
    while ok and at < #hops do
        ok = fs.rename(hops[at], hops[at + 1])
        if ok then
            tools.metadata.moved(hops[at], hops[at + 1])
            at = at + 1
        end
    end
    if at > 1 and not ok and fs.rename(hops[at], from) then
        tools.metadata.moved(hops[at], from)
    end
    return ok
end

return Files
