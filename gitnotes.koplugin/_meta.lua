local _ = require("gitnotes/i18n").translator(require("gettext").current_lang)

return {
    fullname = _("Git Notes"),
    description = _("Read and edit notes from GitHub repositories."),
    version = "0.2.1",
}
