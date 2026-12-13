local Config = {}
Config.__index = Config

function Config.new(options)
    return setmetatable({
        settings = options.settings,
        token_path = options.settings_dir .. "/gitnotes.token",
        default_notes_dir = options.default_notes_dir,
    }, Config)
end

function Config.readToken(path)
    local token, reason
    local file = io.open(path, "rb")
    if file then
        local content = file:read("*a")
        file:close()
        local trimmed = content:match("^%s*(.-)%s*$")
        if trimmed == "" then
            reason = "empty"
        elseif trimmed:match("^[A-Za-z0-9_]+$") then
            token = trimmed
        else
            reason = "invalid"
        end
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

function Config:tokenPath()
    return self.token_path
end

function Config:token()
    return Config.readToken(self.token_path)
end

return Config
