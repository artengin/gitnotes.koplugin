local DataStorage = require("datastorage")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local T = require("ffi/util").template
local Config = require("gitnotes/config")
local _ = require("gitnotes/i18n").translator(require("gettext").current_lang)

local TOKEN_STATES = {
    found = _("Token: found"),
    missing = _("Token: file not found"),
    empty = _("Token: file is empty"),
    invalid = _("Token: invalid characters"),
}

local GitNotes = WidgetContainer:extend({
    name = "gitnotes",
    is_doc_only = false,
})

function GitNotes:init()
    local settings_dir = DataStorage:getSettingsDir()
    local default_notes_dir = DataStorage:getDataDir() .. "/gitnotes/notes"
    if Device:isPocketBook() then
        default_notes_dir = "/mnt/ext1/.gitnotes"
    end
    self.config = Config.new({
        settings = LuaSettings:open(settings_dir .. "/gitnotes.lua"),
        settings_dir = settings_dir,
        default_notes_dir = default_notes_dir,
    })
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
