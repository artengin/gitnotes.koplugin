local NO_SUCH_FILE = 2

local Config = {}
Config.__index = Config

local function saved(config, name, value)
    config.settings:saveSetting(name, value)
    config.settings:flush()
end

function Config.new(options)
    return setmetatable({
        settings = options.settings,
        fs = options.fs,
        token_path = options.settings_dir .. "/gitnotes.token",
        manifest_path = options.settings_dir .. "/gitnotes.manifest",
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

function Config:repository()
    return self.settings:readSetting("repository")
end

function Config:branch()
    return self.settings:readSetting("branch", "main")
end

function Config:notesDir()
    return self.settings:readSetting("notes_dir", self.default_notes_dir)
end

function Config:manifestPath()
    return self.manifest_path
end

function Config:setRepository(repository)
    saved(self, "repository", repository)
end

function Config:setBranch(branch)
    saved(self, "branch", branch)
end

function Config:setNotesDir(dir)
    saved(self, "notes_dir", dir)
end

function Config:tokenPath()
    return self.token_path
end

function Config:token()
    return Config.readToken(self.token_path)
end

function Config:setToken(text)
    local fs = self.fs
    local token, reason = Config.checkToken(text)
    local ok, detail = token ~= nil, nil
    if ok then
        local temporary = self.token_path .. ".tmp"
        ok, detail = fs.writeFile(temporary, token)
        if ok then
            ok, detail = fs.rename(temporary, self.token_path)
        end
        if not ok then
            fs.remove(temporary)
            reason = "file"
        end
    end
    return ok or nil, reason, detail
end

function Config:removeToken()
    local ok, err, code = self.fs.remove(self.token_path)
    if code == NO_SUCH_FILE then
        ok, err = true, nil
    end
    return ok, err
end

return Config
