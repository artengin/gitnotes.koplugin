local CreDocument = require("document/credocument")
local DataStorage = require("datastorage")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ffiUtil = require("ffi/util")
local logger = require("logger")
local T = ffiUtil.template
local Config = require("gitnotes/config")
local Reader = require("gitnotes/reader")
local System = require("gitnotes/system")
local _ = require("gitnotes/i18n").translator(require("gettext").current_lang)

local TOKEN_STATES = {
    found = _("Token: found"),
    missing = _("Token: file not found"),
    empty = _("Token: file is empty"),
    invalid = _("Token: invalid characters"),
}

local settings_dir = DataStorage:getSettingsDir()
local default_notes_dir = DataStorage:getDataDir() .. "/gitnotes/notes"
if Device:isPocketBook() then
    default_notes_dir = "/mnt/ext1/gitnotes"
end
local config = Config.new({
    settings = LuaSettings:open(settings_dir .. "/gitnotes.lua"),
    settings_dir = settings_dir,
    default_notes_dir = default_notes_dir,
})

local reader = Reader.new({
    fs = System.fs,
    sha1 = System.sha1,
    lower = System.lower,
    pid = System.pid,
    warn = logger.warn,
    notesDir = function()
        return config:notesDir()
    end,
    cacheDir = ffiUtil.realpath(DataStorage:getDataDir()) .. "/cache/gitnotes",
    modules = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") .. "/gitnotes",
})

CreDocument.loadDocument = Reader.wrapLoad(CreDocument.loadDocument, function(file)
    return reader:open(file)
end)

local function readFile(path)
    local content
    local file = io.open(path, "rb")
    if file then
        content = file:read("*a")
        file:close()
    end
    return content
end

local GitNotes = WidgetContainer:extend({
    name = "gitnotes",
    is_doc_only = false,
})

function GitNotes:init()
    self.config = config
    local document = self.ui.document
    local css = document and self.ui.styletweak and readFile(self.path .. "/notes.css")
    if css then
        reader:styleNotes(self.ui.styletweak, document.file, css)
    end
    self.ui.menu:registerToMainMenu(self)
end

function GitNotes:addToMainMenu(menu_items)
    menu_items.gitnotes = {
        text = _("Git Notes"),
        sorting_hint = "tools",
        callback = function()
            self:showStatus()
        end,
    }
end

function GitNotes:showStatus()
    local reason = select(2, self.config:token())
    UIManager:show(InfoMessage:new({
        text = table.concat({
            T(_("Repository: %1"), self.config:repository() or _("not set")),
            T(_("Branch: %1"), self.config:branch()),
            T(_("Notes folder: %1"), self.config:notesDir()),
            T(_("Token file: %1"), self.config:tokenPath()),
            TOKEN_STATES[reason or "found"],
        }, "\n"),
    }))
end

return GitNotes
