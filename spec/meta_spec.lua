describe("the plugin metadata", function()
    it("has a version that plugin stores can compare with a release tag", function()
        package.loaded["gettext"] = { current_lang = "C" }

        local version = dofile("gitnotes.koplugin/_meta.lua").version

        assert.is_truthy(version:gsub("%-rc%.%d+$", ""):match("^%d+%.%d+%.%d+$"), version)
    end)
end)
