local Manifest = { BACKUP = ".bak", JOURNAL = ".new" }

local VERSION = "gitnotes manifest 1"
local HEADER = { "repo", "branch", "notes" }
local RECORD = "^(" .. ("[0-9a-f]"):rep(40) .. ")\t([^\t]+)(.*)$"
local LFS = "\tlfs"

local function lines(text)
    local result = {}
    for line in text:gmatch("([^\n]*)\n") do
        table.insert(result, line)
    end
    return result, text:sub(-1) == "\n"
end

local function header(manifest, list)
    local valid = list[1] == VERSION
    for index, name in ipairs(HEADER) do
        local value = valid and list[index + 1] and list[index + 1]:match("^" .. name .. " (.+)$")
        manifest[name] = value or nil
        valid = valid and value ~= nil
    end
    return valid
end

local function record(manifest, line)
    local sha, path, mark = line:match(RECORD)
    local valid = sha ~= nil and (mark == "" or mark == LFS) and manifest.files[path] == nil
    if valid then
        manifest.files[path] = sha
        manifest.lfs[path] = mark == LFS or nil
    end
    return valid
end

function Manifest.parse(text)
    local result
    if text then
        local list, complete = lines(text)
        local manifest = { files = {}, lfs = {} }
        local valid = complete and header(manifest, list)
        local count = #list - #HEADER - 2
        local last = list[#list] or ""
        valid = valid and count >= 0 and last == "end " .. count
        for index = #HEADER + 2, #list - 1 do
            valid = valid and record(manifest, list[index])
        end
        result = valid and manifest or nil
    end
    return result
end

function Manifest.read(fs, path)
    local text = fs.readFile(path)
    local manifest = Manifest.parse(text)
    local isBackup = false
    if not manifest then
        text = fs.readFile(path .. Manifest.BACKUP)
        manifest = Manifest.parse(text)
        isBackup = manifest ~= nil
    end
    return manifest, text, isBackup
end

function Manifest.serialize(manifest)
    local paths = {}
    for path in pairs(manifest.files) do
        table.insert(paths, path)
    end
    table.sort(paths)
    local result = { VERSION }
    for _, name in ipairs(HEADER) do
        table.insert(result, name .. " " .. manifest[name])
    end
    for _, path in ipairs(paths) do
        local line = manifest.files[path] .. "\t" .. path
        if manifest.lfs[path] then
            line = line .. LFS
        end
        table.insert(result, line)
    end
    table.insert(result, "end " .. #paths)
    return table.concat(result, "\n") .. "\n"
end

return Manifest
