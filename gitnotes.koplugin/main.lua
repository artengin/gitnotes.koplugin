local ConfirmBox = require("ui/widget/confirmbox")
local CreDocument = require("document/credocument")
local DataStorage = require("datastorage")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local PathChooser = require("ui/widget/pathchooser")
local PluginShare = require("pluginshare")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ffiUtil = require("ffi/util")
local logger = require("logger")
local util = require("util")
local T = ffiUtil.template
local Config = require("gitnotes/config")
local GitHub = require("gitnotes/github")
local Reader = require("gitnotes/reader")
local Sync = require("gitnotes/sync")
local System = require("gitnotes/system")
local _ = require("gitnotes/i18n").translator(require("gettext").current_lang)

local TOKEN_STATES = {
    found = _("Token: set"),
    missing = _("Token: not set"),
    empty = _("Token: file is empty"),
    invalid = _("Token: invalid characters"),
}
local TOKEN_INVALID =
    _("The token has characters a GitHub token never has, such as a space or a line break. Copy it again as one piece.")
local TOKEN_QUESTION =
    _("This does not look like a whole GitHub token. Check that it was copied in full. Save it anyway?")
local TOKEN_REFUSALS = {
    empty = _("Enter the token."),
    invalid = TOKEN_INVALID,
}
local SKIP_REASONS = {
    { "extension", _("file type") },
    { "hidden", _("hidden") },
    { "excalidraw", _("Excalidraw drawing") },
    { "lfs", _("Git LFS") },
    { "size", _("larger than 100 MB") },
    { "conflict", _("same name in another case") },
    { "fat", _("name not allowed on the device") },
    { "long", _("name too long") },
    { "link", _("symbolic link") },
    { "unsafe", _("unsafe path") },
}
local LIST_LIMIT = 5

local data_dir = DataStorage:getDataDir()
local settings_dir = DataStorage:getSettingsDir()
local cache_dir = ffiUtil.realpath(data_dir) .. "/cache/gitnotes"
local default_notes_dir = data_dir .. "/gitnotes/notes"
if Device:isPocketBook() then
    default_notes_dir = "/mnt/ext1/gitnotes"
end
local config = Config.new({
    settings = LuaSettings:open(settings_dir .. "/gitnotes.lua"),
    settings_dir = settings_dir,
    default_notes_dir = default_notes_dir,
    fs = System.fs,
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
    cacheDir = cache_dir,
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

local STOPS = {
    repository = _("Set the repository first, as owner/name."),
    token = function(stop)
        local text = _("The token file has characters a GitHub token never has: %1")
        if stop.reason == "empty" then
            text = _("The token file is empty: %1")
        end
        return T(text, config:tokenPath())
    end,
    offline = _("No network connection. Turn on Wi-Fi and try again."),
    notes = function(stop)
        local text = _("Cannot create the notes folder: %1")
        if stop.reason == "data" then
            text = _("The notes folder cannot hold the KOReader data folder: %1")
        end
        return T(text, stop.dir or config:notesDir())
    end,
    truncated = _("The repository is too large: GitHub sent only part of its file list."),
    nothing = _("The repository has no files to download."),
    declined = _("Nothing was changed."),
    cancelled = _("Synchronization was stopped."),
    manifest = function(stop)
        return T(_("Cannot save the list of synchronized files: %1"), tostring(stop.detail))
    end,
    branch = _("Set the branch first."),
    auth = _("GitHub did not accept the token. It may have expired: set a new one."),
    rate_limit = _("GitHub request limit reached. Try again in an hour."),
    not_found = function(stop, summary)
        local text = T(
            _("Repository %1 or its branch %2 was not found on GitHub."),
            stop.repository or config:repository(),
            stop.branch or config:branch()
        )
        if summary.anonymous then
            text = text .. "\n" .. _("A private repository needs a token.")
        end
        return text
    end,
    empty = _("The repository is empty."),
    moved = _("The repository has moved or was renamed. Check its name."),
    http = function(stop)
        return T(_("GitHub answered with code %1. Try again later."), stop.status)
    end,
    proxy = _("Turn off the HTTP proxy in the KOReader network settings."),
    timeout = _("GitHub did not answer in time. Try again."),
    certificate = function(stop)
        return T(_("Cannot verify the certificate of GitHub. The device date is %1: check the clock."), stop.date)
    end,
    network = function(stop)
        return T(_("Network error: %1"), tostring(stop.detail))
    end,
    file = function(stop)
        return T(_("Cannot write a file: %1"), tostring(stop.detail))
    end,
    response = _("GitHub sent a response that cannot be read."),
}

local function stopText(stop, summary)
    local describe = STOPS[stop.kind]
    local text = T(_("Synchronization stopped: %1"), stop.kind)
    if type(describe) == "function" then
        text = describe(stop, summary)
    elseif describe then
        text = describe
    end
    return text
end

local function pathList(label, paths)
    local shown = {}
    for index = 1, math.min(#paths, LIST_LIMIT) do
        table.insert(shown, paths[index])
    end
    if #paths > LIST_LIMIT then
        table.insert(shown, "…")
    end
    return T(label, #paths) .. "\n" .. table.concat(shown, "\n")
end

local function skippedText(skipped)
    local counts = {}
    for _, item in ipairs(skipped) do
        counts[item.reason] = (counts[item.reason] or 0) + 1
    end
    local parts = {}
    for _, reason in ipairs(SKIP_REASONS) do
        if counts[reason[1]] then
            table.insert(parts, reason[2] .. ": " .. counts[reason[1]])
        end
    end
    return T(_("Skipped: %1 (%2)"), #skipped, table.concat(parts, ", "))
end

local function summaryText(summary)
    local lines = {}
    if summary.stop then
        table.insert(lines, stopText(summary.stop, summary))
    end
    if summary.downloaded then
        table.insert(lines, T(_("Downloaded: %1"), summary.downloaded))
        table.insert(lines, T(_("Moved: %1"), summary.moved))
        table.insert(lines, T(_("Deleted: %1"), summary.deleted))
    end
    if summary.skipped and #summary.skipped > 0 then
        table.insert(lines, skippedText(summary.skipped))
    end
    if summary.modified and #summary.modified > 0 then
        table.insert(lines, pathList(_("Changed on the reader, left as is: %1"), summary.modified))
    end
    if summary.failed and #summary.failed > 0 then
        table.insert(lines, pathList(_("Not downloaded: %1"), summary.failed))
    end
    if summary.undeleted and #summary.undeleted > 0 then
        table.insert(lines, pathList(_("Not deleted: %1"), summary.undeleted))
    end
    if summary.previous then
        table.insert(lines, T(_("The previous notes folder was left as is: %1"), summary.previous))
    end
    return table.concat(lines, "\n")
end

local function showText(text)
    UIManager:show(InfoMessage:new({ text = text }))
end

local function sourceName(source)
    return T(_("%1, branch %2"), source.repo, source.branch)
end

local function refreshFiles()
    local FileManager = require("apps/filemanager/filemanager")
    if FileManager.instance then
        FileManager.instance:onRefresh()
    end
end

local function synchronize()
    Trapper:setPausedText(_("Stop synchronization?"), _("Stop"), _("Continue"))
    Trapper:info(_("Synchronizing…"))
    local sync = Sync.new({
        fs = System.fs,
        sha1 = System.sha1,
        lower = System.lower,
        clock = System.clock,
        github = GitHub.new(System.github),
        unpacker = System.unpacker,
        metadata = System.metadata,
        online = System.online,
        token = function()
            return config:token()
        end,
        repository = config:repository(),
        branch = config:branch(),
        notesDir = config:notesDir(),
        dataDir = data_dir,
        cacheDir = cache_dir,
        manifestPath = config:manifestPath(),
        progress = function(n, m)
            return Trapper:info(T(_("Synchronizing: %1 of %2"), n, m))
        end,
        downloading = function(megabytes)
            Trapper:info(T(_("Downloading the archive: %1 MB"), megabytes), true, true)
        end,
        confirm = function(old, new)
            local text = table.concat({
                T(_("The notes folder holds files from %1."), sourceName(old)),
                T(_("Synchronize it with %1?"), sourceName(new)),
                _("Files that are the same in both keep their bookmarks."),
            }, "\n")
            return Trapper:confirm(text, _("Cancel"), _("Synchronize"))
        end,
    })
    local paused = PluginShare.pause_auto_suspend
    PluginShare.pause_auto_suspend = true
    local ok, result = pcall(sync.run, sync)
    PluginShare.pause_auto_suspend = paused
    Trapper:reset()
    local text
    if ok then
        text = summaryText(result)
    else
        logger.warn("gitnotes: synchronization failed", result)
        text = T(_("Synchronization failed: %1"), tostring(result))
    end
    showText(text)
    refreshFiles()
end

local function editText(title, value, hint, accept, touchmenu)
    local dialog
    dialog = InputDialog:new({
        title = title,
        input = value or "",
        input_hint = hint,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local message = accept(dialog:getInputText():match("^%s*(.-)%s*$"))
                        if message then
                            showText(message)
                        else
                            UIManager:close(dialog)
                            touchmenu:updateItems()
                        end
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function editRepository(touchmenu)
    editText(_("Repository"), config:repository(), "owner/name", function(text)
        local message
        if GitHub.repositoryName(text) then
            config:setRepository(text)
        else
            message = _("Enter the repository as owner/name, for example artengin/notes.")
        end
        return message
    end, touchmenu)
end

local function editBranch(touchmenu)
    editText(_("Branch"), config:branch(), "main", function(text)
        local message
        if text ~= "" then
            config:setBranch(text)
        else
            message = _("Enter the branch name.")
        end
        return message
    end, touchmenu)
end

local function editToken(touchmenu)
    local dialog
    local function save(text)
        local ok, reason, detail = config:setToken(text)
        if ok then
            UIManager:close(dialog)
            touchmenu:updateItems()
        elseif reason == "file" then
            showText(T(_("Cannot save the token: %1"), tostring(detail)))
        else
            showText(TOKEN_REFUSALS[reason])
        end
    end
    local row = {
        {
            text = _("Cancel"),
            id = "close",
            callback = function()
                UIManager:close(dialog)
            end,
        },
    }
    if select(2, config:token()) ~= "missing" then
        table.insert(row, {
            text = _("Remove"),
            callback = function()
                local ok, err = config:removeToken()
                if ok then
                    UIManager:close(dialog)
                    touchmenu:updateItems()
                else
                    showText(T(_("Cannot remove the token: %1"), tostring(err)))
                end
            end,
        })
    end
    table.insert(row, {
        text = _("Save"),
        is_enter_default = true,
        callback = function()
            local text = dialog:getInputText()
            local token = Config.checkToken(text)
            if token and not Config.wholeToken(token) then
                UIManager:show(ConfirmBox:new({
                    text = TOKEN_QUESTION,
                    cancel_text = _("Cancel"),
                    ok_text = _("Save"),
                    ok_callback = function()
                        save(token)
                    end,
                }))
            else
                save(text)
            end
        end,
    })
    dialog = InputDialog:new({
        title = _("Token"),
        input = "",
        use_available_height = true,
        buttons = { row },
    })
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function chooseNotesDir(touchmenu)
    UIManager:show(PathChooser:new({
        select_file = false,
        path = ffiUtil.realpath(config:notesDir()) or ffiUtil.realpath(data_dir),
        onConfirm = function(path)
            local real, err = Sync.notesFolder(System.fs, path, data_dir)
            if real then
                config:setNotesDir(path)
                touchmenu:updateItems()
            else
                err.dir = path
                showText(stopText(err, {}))
            end
        end,
    }))
end

local function tokenState()
    return TOKEN_STATES[select(2, config:token()) or "found"]
end

local function showStatus()
    showText(table.concat({
        T(_("Repository: %1"), config:repository() or _("not set")),
        T(_("Branch: %1"), config:branch()),
        T(_("Notes folder: %1"), config:notesDir()),
        T(_("Token file: %1"), config:tokenPath()),
        tokenState(),
    }, "\n"))
end

local GitNotes = WidgetContainer:extend({
    name = "gitnotes",
    is_doc_only = false,
})

function GitNotes:init()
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
        sub_item_table = {
            {
                text = _("Synchronize"),
                callback = function()
                    self:synchronize()
                end,
            },
            {
                text = _("Open notes folder"),
                callback = function()
                    self:openNotes()
                end,
                separator = true,
            },
            {
                text_func = function()
                    return T(_("Repository: %1"), config:repository() or _("not set"))
                end,
                keep_menu_open = true,
                callback = editRepository,
            },
            {
                text_func = function()
                    return T(_("Branch: %1"), config:branch())
                end,
                keep_menu_open = true,
                callback = editBranch,
            },
            {
                text_func = function()
                    return T(_("Notes folder: %1"), config:notesDir())
                end,
                keep_menu_open = true,
                callback = chooseNotesDir,
            },
            {
                text_func = tokenState,
                keep_menu_open = true,
                callback = editToken,
                separator = true,
            },
            {
                text = _("Status"),
                keep_menu_open = true,
                callback = showStatus,
            },
        },
    }
end

function GitNotes:leaveDocument()
    local file = self.ui.document and self.ui.document.file
    if file then
        self.ui:onClose()
        require("apps/filemanager/filemanager"):showFiles(util.splitFilePathName(file))
    end
end

function GitNotes:synchronize()
    self:leaveDocument()
    UIManager:nextTick(function()
        Trapper:wrap(synchronize)
    end)
end

function GitNotes:openNotes()
    local real, err = Sync.notesFolder(System.fs, config:notesDir(), data_dir)
    if real then
        local FileManager = require("apps/filemanager/filemanager")
        if self.ui.document then
            self.ui:onClose()
            FileManager:showFiles(real)
        elseif FileManager.instance then
            FileManager.instance.file_chooser:changeToPath(real)
        end
    else
        showText(stopText(err, {}))
    end
end

return GitNotes
