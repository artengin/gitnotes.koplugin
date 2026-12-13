local I18n = require("gitnotes/i18n")

describe("i18n.translator", function()
    it("translates into Russian for the ru language", function()
        local _ = I18n.translator("ru")

        assert.are.equal("Ветка: %1", _("Branch: %1"))
    end)

    it("translates into Russian for a locale with a region and an encoding", function()
        local _ = I18n.translator("ru_RU.utf8")

        assert.are.equal("Ветка: %1", _("Branch: %1"))
    end)

    it("keeps English for another language", function()
        local _ = I18n.translator("de")

        assert.are.equal("Branch: %1", _("Branch: %1"))
    end)

    it("keeps English for the C locale that KOReader uses for English", function()
        local _ = I18n.translator("C")

        assert.are.equal("Branch: %1", _("Branch: %1"))
    end)

    it("keeps English for a string without a Russian translation", function()
        local _ = I18n.translator("ru")

        assert.are.equal("Git Notes", _("Git Notes"))
    end)
end)
