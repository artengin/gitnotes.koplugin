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

return Blob
