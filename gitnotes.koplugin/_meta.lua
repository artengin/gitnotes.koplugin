local _ = require("gitnotes/i18n").translator(require("gettext").current_lang)

return {
    fullname = _("Git Notes"),
    description = _("Read notes from a GitHub repository."),
    version = "0.2.1",
}
