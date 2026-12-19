local lfs = require("lfs")
local I18n = require("gitnotes/i18n")
local catalog = require("gitnotes/ru")

local PLUGIN = "gitnotes.koplugin"

local function luaFiles(dir, files)
    for name in lfs.dir(dir) do
        local path = dir .. "/" .. name
        if name ~= "." and name ~= ".." then
            if lfs.attributes(path, "mode") == "directory" then
                luaFiles(path, files)
            elseif name:match("%.lua$") then
                table.insert(files, path)
            end
        end
    end
    return files
end

local function scanPlugin()
    local scan = { msgids = {}, calls = {} }
    local files = luaFiles(PLUGIN, {})
    table.sort(files)
    for _, path in ipairs(files) do
        local number = 0
        for line in io.lines(path) do
            number = number + 1
            for start in line:gmatch("()%f[%w_]_%(") do
                local msgid = line:match('^_%("([^"\\]*)"%)', start)
                if msgid then
                    scan.msgids[msgid] = true
                else
                    table.insert(scan.calls, path .. ":" .. number .. ": " .. line:match("^%s*(.-)%s*$"))
                end
            end
        end
    end
    return scan
end

local function sortedKeys(set)
    local keys = {}
    for key in pairs(set) do
        table.insert(keys, key)
    end
    table.sort(keys)
    return keys
end

local function placeholders(text)
    local found = {}
    for placeholder in text:gmatch("%%%d+") do
        found[placeholder] = true
    end
    return table.concat(sortedKeys(found), " ")
end

describe("i18n.translator", function()
    it("translates into Russian for the ru language", function()
        local _ = I18n.translator("ru")

        assert.are.equal("Ветка: %1", _("Branch: %1"))
    end)

    it("translates into Russian for a locale with a region and an encoding", function()
        local _ = I18n.translator("ru_RU.utf8")

        assert.are.equal("Ветка: %1", _("Branch: %1"))
    end)

    it("keeps English for the C locale that KOReader uses for English", function()
        local _ = I18n.translator("C")

        assert.are.equal("Branch: %1", _("Branch: %1"))
    end)

    it("keeps English for a string without a Russian translation", function()
        local _ = I18n.translator("ru")

        assert.are.equal("A string the plugin never shows", _("A string the plugin never shows"))
    end)
end)

describe("the Russian catalog", function()
    local scan = scanPlugin()

    it("translates every string of the plugin", function()
        local missing = {}
        for _, msgid in ipairs(sortedKeys(scan.msgids)) do
            if not catalog[msgid] then
                table.insert(missing, msgid)
            end
        end

        assert.are.same({}, missing, "Strings without a Russian translation")
    end)

    it("finds every string of the plugin as a literal in double quotes", function()
        assert.are.same({}, scan.calls, "Calls of _() without a literal in double quotes")
    end)

    it("has no translation for a string the plugin does not use", function()
        local unused = {}
        for _, msgid in ipairs(sortedKeys(catalog)) do
            if not scan.msgids[msgid] then
                table.insert(unused, msgid)
            end
        end

        assert.are.same({}, unused, "Translations of strings the plugin does not use")
    end)

    it("keeps the placeholders of every string", function()
        local broken = {}
        for _, msgid in ipairs(sortedKeys(catalog)) do
            if placeholders(msgid) ~= placeholders(catalog[msgid]) then
                table.insert(broken, msgid .. " => " .. catalog[msgid])
            end
        end

        assert.are.same({}, broken, "Translations with other placeholders than the original")
    end)
end)
