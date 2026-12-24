local Blob = {}

local CHUNK = 65536

function Blob.file(tools, path)
    local size = tools.fs.size(path)
    local file = size and tools.fs.open(path, "rb")
    local result
    if file then
        local append = tools.sha1()
        append("blob " .. size .. "\0")
        local chunk = file:read(CHUNK)
        while chunk do
            append(chunk)
            chunk = file:read(CHUNK)
        end
        file:close()
        result = append()
    end
    return result
end

function Blob.text(tools, text)
    local append = tools.sha1()
    append("blob " .. #text .. "\0")
    append(text)
    return append()
end

function Blob.known(tools, root, path, base)
    local fs, file = tools.fs, root .. "/" .. path
    local isPresent = fs.mode(file) == "file"
    return {
        base = base,
        file = isPresent and (Blob.file(tools, file) or "") or nil,
        empty = isPresent and fs.size(file) == 0,
        hidden = fs.realpath(root) == nil,
    }
end

return Blob
