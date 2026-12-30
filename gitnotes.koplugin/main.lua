local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local CreDocument = require("document/credocument")
local DataStorage = require("datastorage")
local Device = require("device")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local PathChooser = require("ui/widget/pathchooser")
local PluginShare = require("pluginshare")
local TextViewer = require("ui/widget/textviewer")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ffiUtil = require("ffi/util")
local logger = require("logger")
local util = require("util")
local T = ffiUtil.template
local Config = require("gitnotes/config")
local GitHub = require("gitnotes/github")
local Notes = require("gitnotes/notes")
local Reader = require("gitnotes/reader")
local Summary = require("gitnotes/summary")
local Sync = require("gitnotes/sync")
local System = require("gitnotes/system")
local Text = require("gitnotes/text")
local lang = require("gettext").current_lang
local _ = require("gitnotes/i18n").translator(lang)
local texts = Summary.new(lang)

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
local REMOVE_QUESTION =
    _("Remove %1 from the list? Its notes stay in %2. Delete that folder in the file manager if not needed.")
local REFUSALS = {
    invalid = _("Enter the repository as owner/name, for example artengin/notes."),
    duplicate = _("This repository is already in the list."),
    entry = _("This repository is no longer in the list."),
    taken = _("A folder with this name already exists. Choose another name."),
    unsafe = _("This name cannot be used for a folder. Choose another name."),
    unsent = _("There are unsent changes. Synchronize to send them, or cancel them in Unsent changes and synchronize."),
}
local REMOVE_WARNING = _("The repository has changes that were not synchronized: they will not reach GitHub.")
local UNSENT_STATES = {
    edited = {
        label = _("Edited: %1"),
        question = _("Discard the changes in %1? The next synchronization will replace it with the GitHub version."),
        confirm = _("Discard"),
    },
    new = {
        label = _("Created: %1"),
        question = _("Discard the new note %1? It is only on the reader: the next synchronization will delete it."),
        confirm = _("Discard"),
    },
    deleted = {
        label = _("Deleted: %1"),
        question = _("Bring %1 back? The next synchronization will download it from GitHub."),
        confirm = _("Bring back"),
    },
    renamed = {
        label = _("Renamed: %1"),
        question = _("Rename %1 back to %2?"),
        confirm = _("Rename back"),
    },
    restore = { label = _("To be undone: %1") },
}
local EDIT_REFUSALS = {
    source = _("Synchronize the repository first."),
    name = _("This note cannot be edited: files with such a name are not synchronized."),
}
local DELETE_REFUSALS = {
    source = EDIT_REFUSALS.source,
    name = _("This note is not synchronized because of its name. Delete it in the file manager."),
}
local CREATE_REFUSALS = {
    source = EDIT_REFUSALS.source,
    name = _("This name cannot be used for a note. Choose another name."),
    symbols = _("A note name cannot have the signs # ^ [ ]. Choose another name."),
    taken = _("A note with this name already exists. Choose another name."),
}
local RENAME_REFUSALS = {
    name = CREATE_REFUSALS.name,
    symbols = CREATE_REFUSALS.symbols,
    taken = _("This name is taken by another note or by a change that is not sent yet. Choose another name."),
    source = EDIT_REFUSALS.source,
    file = _("Cannot rename the note."),
}
local DELETE_QUESTION =
    _("Delete %1 with its bookmarks and highlights? If it is on GitHub, the next synchronization will delete it there.")
local CONFLICT_QUESTION = _("%1 is different on the reader and on GitHub. Which version should stay?")
local MERGE_HINT = _("With a token that has write access the plugin will try to merge both versions.")
local REPLACE_QUESTION = _("Replace %1 with the version from GitHub? The changes made on the reader will be lost.")
local WITHOUT_SIZE_QUESTION = true
local ADD_REPOSITORY = _("Add a repository first.")
local EMPTY_NOTE = _("An empty note is not sent. If it is on GitHub, the next synchronization will bring it back.")
local DISCARDED_NOTE = _("The note has no text and was not created.")
local TOKEN_REFUSALS = {
    empty = _("Enter the token."),
    invalid = TOKEN_INVALID,
    entry = REFUSALS.entry,
}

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
    cache_dir = cache_dir,
    default_notes_dir = default_notes_dir,
    fs = System.fs,
    lower = System.lower,
})

local called, migrated, migration_error = pcall(config.migrate, config)
if not (called and migrated) then
    logger.warn("gitnotes: cannot migrate the settings", tostring(called and migration_error or migrated))
end

local reader = Reader.new({
    fs = System.fs,
    sha1 = System.sha1,
    lower = System.lower,
    pid = System.pid,
    warn = logger.warn,
    notesDir = function()
        return config:notesDir()
    end,
    folders = function()
        return config:folders()
    end,
    cacheDir = cache_dir,
    modules = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") .. "/gitnotes",
})

local notes = Notes.new({
    config = config,
    fs = System.fs,
    metadata = System.metadata,
    sha1 = System.sha1,
    lower = System.lower,
})

CreDocument.loadDocument = Reader.wrapLoad(CreDocument.loadDocument, function(file)
    return reader:open(file)
end)

local function showText(text)
    UIManager:show(InfoMessage:new({ text = text }))
end

local function showQuestion(text, action, callback)
    UIManager:show(ConfirmBox:new({
        text = text,
        cancel_text = _("Cancel"),
        ok_text = action,
        ok_callback = callback,
    }))
end

local function sourceName(source)
    return T(_("%1, branch %2"), source.repo, source.branch)
end

local function fileManager()
    return require("apps/filemanager/filemanager").instance
end

local function refreshFiles()
    local manager = fileManager()
    local shown = manager and manager.file_chooser.path
    local dir = shown
    while dir and not System.fs.realpath(dir) do
        dir = Text.dirname(dir)
    end
    if dir and dir ~= shown then
        manager.file_chooser:changeToPath(dir)
    elseif manager then
        manager:onRefresh()
    end
end

local function noteOf(file)
    local located, note = pcall(reader.locate, reader, file)
    return located and note or nil
end

local function placeOf(dir)
    local located, place = pcall(reader.place, reader, dir)
    return located and place or nil
end

local function entryOf(folder)
    return config:entry(folder) or { repository = folder, branch = "", folder = folder }
end

local function repositoryOf(entry)
    local folder = entry.folder
    return {
        repository = entry.repository,
        branch = entry.branch,
        notesDir = config:notesPath(folder),
        manifestPath = config:manifestPath(folder),
        cacheDir = config:cachePath(folder),
        tokenPath = config:tokenPath(folder),
        token = function()
            return config:token(folder)
        end,
        renamed = function(name)
            return config:adoptName(folder, name)
        end,
        changes = function()
            return config:changes(folder)
        end,
        mark = function(path, change)
            config:mark(folder, path, change)
        end,
        synchronized = function(commit)
            config:setCommit(folder, commit)
        end,
    }
end

local function askVersion(question, sendable)
    local routine = coroutine.running()
    local dialog
    local function answering(answer)
        return function()
            UIManager:close(dialog)
            coroutine.resume(routine, answer)
        end
    end
    local mine = { text = _("Mine"), callback = answering("mine") }
    if not sendable then
        mine = { text = _("Keep mine"), callback = answering("keep") }
    end
    dialog = ButtonDialog:new({
        title = question,
        buttons = {
            {
                mine,
                { text = _("From GitHub"), callback = answering("theirs") },
            },
            {
                { text = _("Keep both"), callback = answering("both") },
                { text = _("Later"), callback = answering() },
            },
        },
        tap_close_callback = answering(),
    })
    Trapper:clear()
    UIManager:show(dialog)
    Device.input:inhibitInputUntil(true)
    return coroutine.yield()
end

local function chooseVersion(repository, path, sendable)
    local question = repository .. "\n" .. T(CONFLICT_QUESTION, path)
    if not sendable then
        question = question .. "\n\n" .. MERGE_HINT
    end
    local warning = repository .. "\n" .. T(REPLACE_QUESTION, path)
    local answer
    repeat
        answer = askVersion(question, sendable)
    until answer ~= "theirs" or Trapper:confirm(warning, _("Cancel"), _("Replace"))
    return answer
end

local function synchronize(entries)
    Trapper:setPausedText(_("Stop synchronization?"), _("Stop"), _("Continue"))
    Trapper:info(_("Synchronizing…"))
    local repositories = {}
    for _, entry in ipairs(entries) do
        table.insert(repositories, repositoryOf(entry))
    end
    local current = ""
    local paused = PluginShare.pause_auto_suspend
    PluginShare.pause_auto_suspend = true
    local ok, result = pcall(Sync.runAll, {
        fs = System.fs,
        sha1 = System.sha1,
        lower = System.lower,
        clock = System.clock,
        github = GitHub.new(System.github),
        unpacker = System.unpacker,
        metadata = System.metadata,
        online = System.online,
        notesDir = config:notesDir(),
        dataDir = data_dir,
        repositories = repositories,
        starting = function(index, count, repository)
            current = repository.repository
            return Trapper:info(T(_("Repository %1 of %2: %3"), index, count, current))
        end,
        progress = function(n, m)
            return Trapper:info(current .. "\n" .. T(_("Synchronizing: %1 of %2"), n, m))
        end,
        sending = function(n, m)
            return Trapper:info(current .. "\n" .. T(_("Sending changes: %1 of %2"), n, m))
        end,
        choose = function(path, sendable)
            PluginShare.pause_auto_suspend = paused
            local answer = chooseVersion(current, path, sendable)
            PluginShare.pause_auto_suspend = true
            Trapper:info(current .. "\n" .. _("Synchronizing…"))
            return answer
        end,
        today = System.today,
        downloading = function(megabytes)
            Trapper:info(current .. "\n" .. T(_("Downloading the archive: %1 MB"), megabytes), true, true)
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
    PluginShare.pause_auto_suspend = paused
    Trapper:reset()
    local text
    if ok then
        text = texts.run(result)
    else
        logger.warn("gitnotes: synchronization failed", result)
        text = T(_("Synchronization failed: %1"), tostring(result))
    end
    local viewer
    viewer = TextViewer:new({
        title = _("Git Notes"),
        text = text,
        buttons_table = {
            {
                {
                    text = _("Close"),
                    callback = function()
                        viewer:onClose()
                    end,
                },
            },
        },
    })
    UIManager:show(viewer)
    refreshFiles()
end

local function showInput(options)
    local dialog
    table.insert(options.buttons[#options.buttons], 1, {
        text = _("Cancel"),
        id = "close",
        callback = function()
            UIManager:close(dialog)
        end,
    })
    dialog = InputDialog:new(options)
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return dialog
end

local function editText(title, value, hint, accept, touchmenu)
    local dialog
    dialog = showInput({
        title = title,
        input = value or "",
        input_hint = hint,
        buttons = {
            {
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local message = accept(Text.trimmed(dialog:getInputText()))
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
end

local function editRepository(folder, touchmenu)
    editText(_("Repository"), entryOf(folder).repository, "owner/name", function(text)
        return REFUSALS[select(2, config:setRepository(folder, text))]
    end, touchmenu)
end

local function editBranch(folder, touchmenu)
    editText(_("Branch"), entryOf(folder).branch, "main", function(text)
        local message
        if text ~= "" then
            message = REFUSALS[select(2, config:setBranch(folder, text))]
        else
            message = _("Enter the branch name.")
        end
        return message
    end, touchmenu)
end

local function editToken(folder, touchmenu)
    local dialog
    local function save(text)
        local ok, reason, detail = config:setToken(folder, text)
        if ok then
            UIManager:close(dialog)
            touchmenu:updateItems()
        elseif reason == "file" then
            showText(T(_("Cannot save the token: %1"), tostring(detail)))
        else
            showText(TOKEN_REFUSALS[reason])
        end
    end
    local row = {}
    if select(2, config:token(folder)) ~= "missing" then
        table.insert(row, {
            text = _("Remove"),
            callback = function()
                local ok, err = config:removeToken(folder)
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
                showQuestion(TOKEN_QUESTION, _("Save"), function()
                    save(token)
                end)
            else
                save(text)
            end
        end,
    })
    dialog = showInput({
        title = _("Token"),
        input = "",
        use_available_height = true,
        buttons = { row },
    })
end

local function chooseNotesDir(touchmenu)
    UIManager:show(PathChooser:new({
        select_file = false,
        path = ffiUtil.realpath(config:notesDir()) or ffiUtil.realpath(data_dir),
        onConfirm = function(path)
            local real, err = Sync.notesFolder(System.fs, path, data_dir)
            local ok, reason
            if real then
                ok, reason = config:setNotesDir(path)
            end
            if ok then
                touchmenu:updateItems()
            elseif real then
                showText(REFUSALS[reason])
            else
                showText(texts.stop(err, {}))
            end
        end,
    }))
end

local function tokenState(folder)
    return TOKEN_STATES[select(2, config:token(folder)) or "found"]
end

local function showStatus(folder, version)
    local entry = entryOf(folder)
    showText(table.concat({
        T(_("Repository: %1"), entry.repository),
        T(_("Branch: %1"), entry.branch),
        T(_("Notes folder: %1"), config:notesPath(folder)),
        T(_("Token file: %1"), config:tokenPath(folder)),
        tokenState(folder),
        T(_("Plugin version: %1"), version),
    }, "\n"))
end

local function replaceRenaming(manager)
    local renameFile = manager.renameFile
    manager.renameFile = function(ui, file, basename, is_file)
        local note = is_file and noteOf(file)
        local name = Text.trimmed(basename)
        local reason = "unknown"
        if note then
            reason = notes:refusal(note, name)
        end
        if reason == "unknown" then
            renameFile(ui, file, basename, is_file)
        elseif not reason then
            local renamed = notes:rename(note, name)
            refreshFiles()
            if not renamed then
                showText(RENAME_REFUSALS.file)
            end
        elseif reason ~= "same" then
            showText(RENAME_REFUSALS[reason])
        end
    end
end

local GitNotes = WidgetContainer:extend({
    name = "gitnotes",
    is_doc_only = false,
})

function GitNotes:init()
    local document = self.ui.document
    local css = document and self.ui.styletweak and System.fs.readFile(self.path .. "/notes.css")
    if css then
        reader:styleNotes(self.ui.styletweak, document.file, css)
    end
    if document then
        self:replaceDeletion(self.ui.status)
    elseif self.ui.renameFile then
        replaceRenaming(self.ui)
    end
    self.ui.menu:registerToMainMenu(self)
    if self.ui.addFileDialogButtons then
        self.ui:addFileDialogButtons("gitnotes", function(file, is_file)
            return fileManager().gitnotes:fileDialogRow(file, is_file) or nil
        end)
    end
end

function GitNotes:replaceDeletion(status)
    local deleteFile = status.deleteFile
    status.deleteFile = function(...)
        local note = noteOf(status.document.file)
        if note then
            self:deleteNote(note)
        else
            deleteFile(...)
        end
    end
end

function GitNotes:addToMainMenu(menu_items)
    menu_items.gitnotes = {
        text = _("Git Notes"),
        sorting_hint = "tools",
        sub_item_table_func = function()
            return self:menuItems()
        end,
    }
end

function GitNotes:fileDialogRow(path, is_file)
    local place = is_file and noteOf(path) or not is_file and placeOf(path)
    local function button(text, enabled, act)
        return {
            text = text,
            enabled = enabled,
            callback = function()
                UIManager:close(self.ui.file_chooser.file_dialog)
                act(self, place)
            end,
        }
    end
    local canEdit = self.ui.texteditor ~= nil
    local row
    if is_file then
        row = {
            button(_("Edit note"), canEdit, self.editNote),
            button(_("Delete note"), true, self.deleteNote),
        }
    else
        row = { button(_("New note"), canEdit, self.newNote) }
    end
    return place and row
end

function GitNotes:currentPlace()
    local document = self.ui.document
    local dir = document and util.splitFilePathName(document.file) or self.ui.file_chooser.path
    local first = config:entries()[1]
    return placeOf(dir) or first and { file = config:notesPath(first.folder), relative = "", folder = first.folder }
end

function GitNotes:menuItems()
    local items = {}
    local note = self.ui.document and noteOf(self.ui.document.file)
    if note then
        items = {
            {
                text = _("Edit note"),
                enabled = self.ui.texteditor ~= nil,
                callback = function()
                    self:editNote(note)
                end,
            },
            {
                text = _("Delete note"),
                callback = function()
                    self:deleteNote(note)
                end,
            },
        }
    end
    util.arrayAppend(items, {
        {
            text = _("New note"),
            enabled = self.ui.texteditor ~= nil,
            callback = function()
                local place = self:currentPlace()
                if place then
                    self:newNote(place)
                else
                    showText(ADD_REPOSITORY)
                end
            end,
            separator = true,
        },
        {
            text = _("Synchronize all"),
            callback = function()
                self:synchronize(config:entries())
            end,
        },
        {
            text = _("Open notes folder"),
            callback = function()
                self:openNotes(config:notesDir())
            end,
            separator = true,
        },
    })
    for _, entry in ipairs(config:entries()) do
        local folder = entry.folder
        table.insert(items, {
            text_func = function()
                return entryOf(folder).repository
            end,
            sub_item_table = self:repositoryItems(folder),
        })
    end
    table.insert(items, {
        text = _("Add repository"),
        keep_menu_open = true,
        callback = function(touchmenu)
            self:addRepository(touchmenu)
        end,
        separator = true,
    })
    table.insert(items, {
        text_func = function()
            return T(_("Notes folder: %1"), config:notesDir())
        end,
        keep_menu_open = true,
        callback = chooseNotesDir,
    })
    return items
end

function GitNotes:repositoryItems(folder)
    return {
        {
            text = _("Synchronize"),
            callback = function()
                self:synchronize({ entryOf(folder) })
            end,
        },
        {
            text = _("Open notes folder"),
            callback = function()
                self:openNotes(config:notesPath(folder))
            end,
        },
        {
            text = _("Unsent changes"),
            sub_item_table_func = function()
                return self:unsentItems(folder)
            end,
            separator = true,
        },
        {
            text_func = function()
                return T(_("Repository: %1"), entryOf(folder).repository)
            end,
            keep_menu_open = true,
            callback = function(touchmenu)
                editRepository(folder, touchmenu)
            end,
        },
        {
            text_func = function()
                return T(_("Branch: %1"), entryOf(folder).branch)
            end,
            keep_menu_open = true,
            callback = function(touchmenu)
                editBranch(folder, touchmenu)
            end,
        },
        {
            text_func = function()
                return tokenState(folder)
            end,
            keep_menu_open = true,
            callback = function(touchmenu)
                editToken(folder, touchmenu)
            end,
            separator = true,
        },
        {
            text = _("Status"),
            keep_menu_open = true,
            callback = function()
                showStatus(folder, self.version)
            end,
        },
        {
            text = _("Remove"),
            keep_menu_open = true,
            callback = function(touchmenu)
                self:removeRepository(folder, touchmenu)
            end,
        },
    }
end

function GitNotes:addRepository(touchmenu)
    editText(_("Repository"), "", "owner/name", function(text)
        local name, reason = config:checkRepository(text)
        if name then
            UIManager:nextTick(function()
                self:chooseFolder(name, touchmenu)
            end)
        end
        return REFUSALS[reason]
    end, touchmenu)
end

function GitNotes:chooseFolder(name, touchmenu)
    editText(_("Folder"), config:suggestFolder(name), nil, function(text)
        local entry, reason = config:add(name, text)
        if entry then
            touchmenu.item_table = self:menuItems()
        end
        return REFUSALS[reason]
    end, touchmenu)
end

function GitNotes:unsentItem(folder, change)
    local state = UNSENT_STATES[change.state]
    local path, from = change.path, change.from
    local name = from and from .. " → " .. path:match("[^/]+$") or path
    return {
        text = T(state.label, name),
        help_text = name,
        enabled = state.question ~= nil,
        keep_menu_open = true,
        callback = function(touchmenu)
            showQuestion(T(state.question, path, from), state.confirm, function()
                local open = self.ui.document and noteOf(self.ui.document.file)
                local isOpen = from and open and open.folder == folder and open.relative == path
                if isOpen then
                    self.ui:handleEvent(Event:new("CloseReaderMenu"))
                    self:leaveDocument()
                end
                local cancelled, reason = notes:cancel(folder, path)
                if not cancelled then
                    showText(RENAME_REFUSALS[reason])
                end
                if from then
                    refreshFiles()
                end
                if not isOpen then
                    touchmenu.item_table = self:unsentItems(folder)
                    touchmenu:updateItems()
                end
            end)
        end,
    }
end

function GitNotes:unsentItems(folder)
    local items = {}
    for _, change in ipairs(notes:unsent(folder)) do
        table.insert(items, self:unsentItem(folder, change))
    end
    if #items == 0 then
        items = { { text = _("No unsent changes"), enabled = false } }
    end
    return items
end

function GitNotes:removeRepository(folder, touchmenu)
    local question = T(REMOVE_QUESTION, entryOf(folder).repository, config:notesPath(folder))
    if #notes:unsent(folder) > 0 then
        question = question .. "\n" .. REMOVE_WARNING
    end
    showQuestion(question, _("Remove"), function()
        local ok, err = config:remove(folder)
        if ok then
            touchmenu.item_table = self:menuItems()
            touchmenu:updateItems()
            table.remove(touchmenu.item_table_stack)
        else
            showText(T(_("Cannot remove the repository: %1"), tostring(err)))
        end
    end)
end

function GitNotes:newNote(place, typed)
    local dialog
    dialog = showInput({
        title = _("New note"),
        description = T(_("Folder: %1"), Text.withSlash(place.folder) .. place.relative),
        input = typed or "",
        input_hint = _("Note name"),
        buttons = {
            {
                {
                    text = _("Choose folder"),
                    callback = function()
                        local name = dialog:getInputText()
                        UIManager:close(dialog)
                        self:choosePlace(place, name)
                    end,
                },
            },
            {
                {
                    text = _("Create"),
                    is_enter_default = true,
                    callback = function()
                        local session, reason, detail = notes:create(place, Text.trimmed(dialog:getInputText()))
                        if session then
                            UIManager:close(dialog)
                            self:openEditor(session)
                        else
                            showText(CREATE_REFUSALS[reason] or T(_("Cannot create the note: %1"), tostring(detail)))
                        end
                    end,
                },
            },
        },
    })
end

function GitNotes:choosePlace(place, typed)
    UIManager:show(PathChooser:new({
        select_file = false,
        show_files = false,
        path = ffiUtil.realpath(place.file) or ffiUtil.realpath(data_dir),
        onConfirm = function(path)
            local chosen = placeOf(path)
            self:newNote(chosen or place, typed)
            if not chosen then
                showText(_("Choose a folder inside a repository."))
            end
        end,
        close_callback = function()
            self:newNote(place, typed)
        end,
    }))
end

function GitNotes:editNote(note)
    local session, reason = notes:edit(note)
    if session then
        self:openEditor(session)
    else
        showText(EDIT_REFUSALS[reason])
    end
end

function GitNotes:deleteNote(note)
    local path, refusal = notes:check(note)
    if path then
        showQuestion(T(DELETE_QUESTION, note.relative), _("Delete"), function()
            self:leaveDocument()
            local deleted, reason, detail = notes:delete(note)
            refreshFiles()
            if not deleted then
                showText(DELETE_REFUSALS[reason] or T(_("Cannot delete the note: %1"), tostring(detail)))
            end
        end)
    else
        showText(DELETE_REFUSALS[refusal])
    end
end

function GitNotes:openEditor(session)
    self.ui.texteditor:quickEditFile(session.file, function()
        UIManager:nextTick(function()
            self:finishEditing(session)
        end)
    end, WITHOUT_SIZE_QUESTION)
end

function GitNotes:finishEditing(session)
    local result = notes:finish(session)
    local document = self.ui.document
    if result == "changed" and document and noteOf(document.file) then
        self.ui:reloadDocument()
    elseif result == "discarded" then
        refreshFiles()
        showText(DISCARDED_NOTE)
    elseif result == "empty" then
        self:leaveDocument()
        refreshFiles()
        showText(EMPTY_NOTE)
    end
end

function GitNotes:leaveDocument()
    local file = self.ui.document and self.ui.document.file
    if file then
        self.ui:onClose()
        require("apps/filemanager/filemanager"):showFiles(util.splitFilePathName(file))
    end
end

function GitNotes:synchronize(entries)
    if #entries == 0 then
        showText(ADD_REPOSITORY)
    else
        self:leaveDocument()
        UIManager:nextTick(function()
            Trapper:wrap(function()
                synchronize(entries)
            end)
        end)
    end
end

function GitNotes:openNotes(dir)
    local real, err = Sync.notesFolder(System.fs, dir, data_dir)
    if real then
        local FileManager = require("apps/filemanager/filemanager")
        if self.ui.document then
            self.ui:onClose()
            FileManager:showFiles(real)
        elseif FileManager.instance then
            FileManager.instance.file_chooser:changeToPath(real)
        end
    else
        showText(texts.stop(err, {}))
    end
end

return GitNotes
