local GitHub = require("gitnotes/github")
local Paths = require("gitnotes/paths")

local NO_SUCH_FILE = 2
local DEFAULT_BRANCH = "main"
local DEFAULT_FOLDER = "notes"
local MAX_FOLDER = 255 - #"gitnotes." - #".manifest.bak"

local Config = {}
Config.__index = Config

local function saved(config, name, value)
    config.settings:saveSetting(name, value)
    config.settings:flush()
end

local function gone(operation, ...)
    local ok, err, code = operation(...)
    if code == NO_SUCH_FILE then
        ok, err = true, nil
    end
    return ok, err
end

local function takenNames(config)
    local taken = {}
    for _, entry in ipairs(config:entries()) do
        taken[config.lower(entry.folder)] = true
    end
    local dir = config.fs.realpath(config:notesDir())
    if dir and config.fs.mode(dir) == "directory" then
        for name in config.fs.dir(dir) do
            taken[config.lower(name)] = true
        end
    end
    return taken
end

function Config.new(options)
    return setmetatable({
        settings = options.settings,
        fs = options.fs,
        lower = options.lower,
        settings_dir = options.settings_dir,
        cache_dir = options.cache_dir,
        default_notes_dir = options.default_notes_dir,
    }, Config)
end

function Config.checkToken(text)
    local token, reason
    local trimmed = text:match("^%s*(.-)%s*$")
    if trimmed == "" then
        reason = "empty"
    elseif trimmed:match("^[A-Za-z0-9_]+$") then
        token = trimmed
    else
        reason = "invalid"
    end
    return token, reason
end

function Config.wholeToken(token)
    return #token == 93 and token:match("^github_pat_") ~= nil
        or #token == 40 and token:match("^ghp_") ~= nil
        or token:match("^" .. ("%x"):rep(40) .. "$") ~= nil
end

function Config.readToken(path)
    local token, reason
    local file = io.open(path, "rb")
    if file then
        local content = file:read("*a")
        file:close()
        token, reason = Config.checkToken(content)
    else
        reason = "missing"
    end
    return token, reason
end

function Config:notesDir()
    return self.settings:readSetting("notes_dir", self.default_notes_dir)
end

function Config:setNotesDir(dir)
    saved(self, "notes_dir", dir)
end

function Config:entries()
    return self.settings:readSetting("repositories") or {}
end

function Config:folders()
    local folders = {}
    for _, entry in ipairs(self:entries()) do
        table.insert(folders, entry.folder)
    end
    return folders
end

function Config:entry(folder)
    local found
    for _, entry in ipairs(self:entries()) do
        if entry.folder == folder then
            found = entry
        end
    end
    return found
end

function Config:checkRepository(text, folder)
    local name = GitHub.repositoryName(text)
    local reason
    if not name then
        reason = "invalid"
    else
        for _, entry in ipairs(self:entries()) do
            if entry.folder ~= folder and self.lower(entry.repository) == self.lower(name) then
                reason = "duplicate"
            end
        end
    end
    return not reason and name or nil, reason
end

function Config:suggestFolder(repository)
    local name = GitHub.repositoryName(repository)
    local base = name and name:match("/%.*(.-)%.*$") or ""
    if base == "" then
        base = DEFAULT_FOLDER
    end
    local taken = takenNames(self)
    local folder, number = base, 1
    while taken[self.lower(folder)] do
        number = number + 1
        folder = base .. "-" .. number
    end
    return folder
end

function Config:add(repository, folder)
    local name, reason = self:checkRepository(repository)
    local entry
    if reason then
        entry = nil
    elseif Paths.unsafeName(folder) or #folder > MAX_FOLDER then
        reason = "unsafe"
    elseif takenNames(self)[self.lower(folder)] then
        reason = "taken"
    else
        entry = { repository = name, branch = DEFAULT_BRANCH, folder = folder }
        local entries = self:entries()
        table.insert(entries, entry)
        saved(self, "repositories", entries)
    end
    return entry, reason
end

function Config:setRepository(folder, text)
    local entry = self:entry(folder)
    local name, reason
    if not entry then
        reason = "entry"
    else
        name, reason = self:checkRepository(text, folder)
    end
    if name then
        entry.repository = name
        saved(self, "repositories", self:entries())
    end
    return name ~= nil or nil, reason
end

function Config:setBranch(folder, branch)
    local entry = self:entry(folder)
    local reason
    if entry then
        entry.branch = branch
        saved(self, "repositories", self:entries())
    else
        reason = "entry"
    end
    return entry ~= nil or nil, reason
end

function Config:notesPath(folder)
    return self:notesDir() .. "/" .. folder
end

function Config:tokenPath(folder)
    return self.settings_dir .. "/gitnotes." .. folder .. ".token"
end

function Config:manifestPath(folder)
    return self.settings_dir .. "/gitnotes." .. folder .. ".manifest"
end

function Config:cachePath(folder)
    return self.cache_dir .. "/" .. folder
end

function Config:token(folder)
    return Config.readToken(self:tokenPath(folder))
end

function Config:setToken(folder, text)
    local fs = self.fs
    local token, reason = Config.checkToken(text)
    local ok, detail = token ~= nil, nil
    if not self:entry(folder) then
        ok, reason = false, "entry"
    elseif ok then
        local path = self:tokenPath(folder)
        local temporary = path .. ".tmp"
        ok, detail = fs.writeFile(temporary, token)
        if ok then
            ok, detail = fs.rename(temporary, path)
        end
        if not ok then
            fs.remove(temporary)
            reason = "file"
        end
    end
    return ok or nil, reason, detail
end

function Config:removeToken(folder)
    local ok, err = nil, "entry"
    if self:entry(folder) then
        ok, err = gone(self.fs.remove, self:tokenPath(folder))
    end
    return ok, err
end

function Config:remove(folder)
    local entry = self:entry(folder)
    local ok, err = self:removeToken(folder)
    if ok then
        ok, err = gone(self.fs.remove, self:manifestPath(folder) .. ".bak")
    end
    if ok then
        ok, err = gone(self.fs.remove, self:manifestPath(folder))
    end
    if ok then
        self.fs.purgeDir(self:cachePath(folder))
        local entries = self:entries()
        for index = #entries, 1, -1 do
            if entries[index] == entry then
                table.remove(entries, index)
            end
        end
        saved(self, "repositories", entries)
    end
    return ok, err
end

function Config:migrate()
    local settings, fs = self.settings, self.fs
    local ok, err = true, nil
    if settings:has("repository") and not settings:has("repositories") then
        local repository = settings:readSetting("repository")
        local folder = self:suggestFolder(repository)
        ok, err = gone(fs.rename, self.settings_dir .. "/gitnotes.token", self:tokenPath(folder))
        if ok then
            ok, err = gone(fs.rename, self.settings_dir .. "/gitnotes.manifest", self:manifestPath(folder))
        end
        if ok then
            fs.purgeDir(self.cache_dir)
            settings:saveSetting("repositories", {
                {
                    repository = GitHub.repositoryName(repository) or repository,
                    branch = settings:readSetting("branch") or DEFAULT_BRANCH,
                    folder = folder,
                },
            })
            settings:delSetting("repository")
            settings:delSetting("branch")
            settings:flush()
        end
    end
    return ok, err
end

return Config
