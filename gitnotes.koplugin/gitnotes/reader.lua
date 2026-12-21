local Paths = require("gitnotes/paths")
local Prepare = require("gitnotes/prepare")
local Text = require("gitnotes/text")
local Vault = require("gitnotes/vault")

local withSlash, startsWith, extension, dirname = Text.withSlash, Text.startsWith, Text.extension, Text.dirname

local Reader = {}
Reader.__index = Reader

local BOM = "\239\187\191"
local UTF8 = {
    "^[\1-\127]+()",
    "^[\194-\223][\128-\191]()",
    "^\224[\160-\191][\128-\191]()",
    "^[\225-\236\238\239][\128-\191][\128-\191]()",
    "^\237[\128-\159][\128-\191]()",
    "^\240[\144-\191][\128-\191][\128-\191]()",
    "^[\241-\243][\128-\191][\128-\191][\128-\191]()",
    "^\244[\128-\143][\128-\191][\128-\191]()",
}

local function isUtf8(text)
    local at, valid = 1, true
    while valid and at <= #text do
        local after
        for _, pattern in ipairs(UTF8) do
            after = after or text:match(pattern, at)
        end
        valid = after ~= nil
        at = after or at
    end
    return valid
end

local function isListed(name)
    return name:sub(1, 1) ~= "." and isUtf8(name)
end

local function walk(reader, dir, prefix, result)
    for name in reader.fs.dir(dir) do
        local kind = isListed(name) and extension(name)
        if kind and Paths.EXTENSIONS[kind] then
            table.insert(result, prefix .. name)
        elseif kind and kind ~= "sdr" and reader.fs.mode(dir .. "/" .. name) == "directory" then
            walk(reader, dir .. "/" .. name, prefix .. name .. "/", result)
        end
    end
    return result
end

local function readAll(fs, path)
    local file = assert(fs.open(path, "rb"))
    local content = file:read("*a")
    file:close()
    return content
end

local function firstLine(fs, path)
    local line
    local file = fs.open(path, "rb")
    if file then
        line = file:read("*l")
        file:close()
    end
    return line
end

local function withoutBom(text)
    local result = text
    if startsWith(text, BOM) then
        result = text:sub(#BOM + 1)
    end
    return result
end

local function moduleHash(reader)
    local names = {}
    for name in reader.fs.dir(reader.modules) do
        if extension(name) == "lua" then
            table.insert(names, name)
        end
    end
    table.sort(names)
    local parts = {}
    for _, name in ipairs(names) do
        table.insert(parts, name .. "\0" .. readAll(reader.fs, reader.modules .. "/" .. name))
    end
    return reader.sha1(table.concat(parts, "\0"))
end

local function stamp(reader, source, files, prefix)
    local modules = assert(reader.module_hash, reader.module_error)
    local key = table.concat({ modules, reader.sha1(source), prefix, table.concat(files, "\0") }, "\0")
    return "<!-- gitnotes " .. reader.sha1(key) .. " -->"
end

local function written(reader, note, path, content)
    local fs = reader.fs
    local temporary = reader.cacheDir .. "/" .. note.folder .. "/" .. reader.pid() .. ".tmp"
    local made, err = fs.makePath(dirname(path))
    local file
    if made then
        file, err = fs.open(temporary, "wb")
    end
    local ok = false
    if file then
        local wrote, writeError = file:write(content)
        local closed, closeError = file:close()
        ok, err = wrote ~= nil and closed ~= nil, writeError or closeError
        if ok then
            ok, err = fs.rename(temporary, path)
        end
        if not ok then
            fs.remove(temporary)
        end
    end
    return ok == true, err
end

local function imagePrefix(copy, notes)
    return Vault.relative(copy, withSlash(notes))
end

local function refreshed(reader, note, list)
    local files = list or reader:files(note.notes)
    local copy = reader.cacheDir .. "/" .. note.folder .. "/" .. note.relative
    local prefix = imagePrefix(copy, note.notes)
    local source = readAll(reader.fs, note.file)
    local line = stamp(reader, source, files, prefix)
    local result = { copy = copy, rebuilt = false }
    local err
    if firstLine(reader.fs, copy) ~= line then
        local vault = Vault.new(files, reader.lower)
        local text = Prepare.note(withoutBom(source), note.relative, vault, prefix, reader.lower)
        local ok
        ok, err = written(reader, note, copy, line .. "\n" .. text)
        result.rebuilt = true
        result = ok and result
    end
    return result, err
end

function Reader.new(options)
    local reader = setmetatable(options, Reader)
    local hashed, hash = pcall(moduleHash, reader)
    reader.module_hash = hashed and hash or nil
    reader.module_error = not hashed and hash or nil
    return reader
end

local function entryFolder(reader, segment)
    local found
    for _, folder in ipairs(reader.folders()) do
        if isUtf8(segment) and reader.lower(folder) == reader.lower(segment) then
            found = folder
        end
    end
    return found
end

function Reader:locate(file)
    local note
    local setting = self.notesDir()
    local notes = setting and self.fs.realpath(setting)
    local real = notes and self.fs.realpath(file)
    local segment, relative
    if
        real
        and extension(real) == "md"
        and startsWith(real, withSlash(notes))
        and not startsWith(real, withSlash(self.cacheDir))
    then
        segment, relative = real:sub(#withSlash(notes) + 1):match("^([^/]+)/(.+)$")
    end
    local folder = segment and entryFolder(self, segment)
    if folder then
        note = { file = real, notes = withSlash(notes) .. segment, relative = relative, folder = folder }
    end
    return note
end

function Reader:files(notes)
    local result = walk(self, notes, "", {})
    table.sort(result)
    return result
end

function Reader:refresh(note, files)
    local ok, result, err = pcall(refreshed, self, note, files)
    if not ok then
        result, err = nil, result
    end
    return result or nil, err
end

function Reader:open(file)
    local result = file
    local located, note = pcall(self.locate, self, file)
    local refresh, err
    if not located then
        err = note
    elseif note then
        refresh, err = self:refresh(note)
    end
    if refresh then
        result = refresh.copy
    elseif err then
        self.warn("gitnotes: cannot prepare", file, tostring(err))
    end
    return result
end

function Reader:styleNotes(styletweak, file, css)
    local located, note = pcall(self.locate, self, file)
    if not located then
        self.warn("gitnotes: cannot style", file, tostring(note))
    elseif note then
        local getCssText = styletweak.getCssText
        styletweak.getCssText = function(tweak)
            local base = getCssText(tweak)
            return base and base .. "\n" .. css or css
        end
    end
end

function Reader.wrapLoad(load, choose)
    return function(document, full_document)
        local first = not document.gitnotes_decided
        document.gitnotes_decided = true
        local copy = first and full_document ~= false and choose(document.file)
        local result
        if copy and copy ~= document.file then
            local original = document.file
            document.file = copy
            local ok, loaded = pcall(load, document, full_document)
            document.file = original
            if not ok then
                error(loaded, 0)
            end
            result = loaded
        else
            result = load(document, full_document)
        end
        return result
    end
end

return Reader
