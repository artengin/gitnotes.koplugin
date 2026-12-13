local catalogs = {
    ru = require("gitnotes/ru"),
}

local I18n = {}

function I18n.translator(lang)
    local catalog = catalogs[lang:match("^%a+")] or {}
    return function(msgid)
        return catalog[msgid] or msgid
    end
end

return I18n
