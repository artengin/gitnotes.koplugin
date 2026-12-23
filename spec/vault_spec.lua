local Vault = require("gitnotes/vault")

describe("vault.wiki", function()
    it("finds the only file with the name in any case from any folder", function()
        local vault = Vault.new({ "Index.md", "Work/Plan.md" }, string.lower)

        assert.are.equal("Work/Plan.md", vault:wiki("Index.md", "plan"))
        assert.are.equal("Work/Plan.md", vault:wiki("Archive/Old.md", "PLAN"))
    end)

    it("finds a note when the name has no dot and never a file of another type", function()
        local vault = Vault.new({ "Plan.md", "img/diagram.png" }, string.lower)

        assert.are.equal("Plan.md", vault:wiki("Index.md", "Plan"))
        assert.are.equal("Plan.md", vault:wiki("Index.md", "Plan.md"))
        assert.is_nil(vault:wiki("Index.md", "diagram"))
        assert.are.equal("img/diagram.png", vault:wiki("Index.md", "diagram.png"))
    end)

    it("takes a file with a dot in the name as it is and tries a note only when there is none", function()
        local vault = Vault.new({ "Report.pdf", "Report.pdf.md", "Plan v1.2.md" }, string.lower)

        assert.are.equal("Report.pdf", vault:wiki("Index.md", "Report.pdf"))
        assert.are.equal("Plan v1.2.md", vault:wiki("Index.md", "Plan v1.2"))
    end)

    it("finds a target with a folder by the end of the path compared as a string", function()
        local vault = Vault.new({ "Index.md", "Work/Plan.md" }, string.lower)

        assert.are.equal("Work/Plan.md", vault:wiki("Index.md", "work/plan"))
        assert.are.equal("Work/Plan.md", vault:wiki("Index.md", "ork/Plan"))
        assert.is_nil(vault:wiki("Index.md", "Home/Plan"))
    end)

    it("prefers the exact path from the root to a match by the end", function()
        local vault = Vault.new({ "Archive/Work/Plan.md", "Plan.md", "Work/Plan.md" }, string.lower)

        assert.are.equal("Work/Plan.md", vault:wiki("Archive/Work/Tasks.md", "Work/Plan"))
        assert.are.equal("Plan.md", vault:wiki("Work/Tasks.md", "Plan"))
    end)

    it("takes a target with a leading slash only as the exact path from the root", function()
        local vault = Vault.new({ "Archive/2024/Plan.md", "Work/Plan.md" }, string.lower)

        assert.are.equal("Work/Plan.md", vault:wiki("Index.md", "/Work/Plan"))
        assert.is_nil(vault:wiki("Index.md", "/2024/Plan"))
    end)

    it("prefers files whose path starts with the folder of the note, then the shortest path", function()
        local vault = Vault.new({ "A/Plan.md", "Work/Deep/Plan.md", "Work/Sub/Plan.md" }, string.lower)

        assert.are.equal("Work/Sub/Plan.md", vault:wiki("Work/Tasks.md", "Plan"))
        assert.are.equal("A/Plan.md", vault:wiki("Index.md", "Plan"))

        local others = Vault.new({ "Archive/Long/Plan.md", "B/Plan.md" }, string.lower)

        assert.are.equal("B/Plan.md", others:wiki("Work/Tasks.md", "Plan"))
    end)

    it("counts a folder whose name only starts with the folder of the note as its own", function()
        local vault = Vault.new({ "B/Plan.md", "Workshop/Plan.md" }, string.lower)

        assert.are.equal("Workshop/Plan.md", vault:wiki("Work/Tasks.md", "Plan"))
    end)

    it("measures the path length in UTF-16 units", function()
        local accented = Vault.new({ "ab/Plan.md", "é/Plan.md" }, string.lower)
        local emoji = Vault.new({ "😀😀/Plan.md", "abc/Plan.md" }, string.lower)
        local star = Vault.new({ "abc/Plan.md", "⭐⭐/Plan.md" }, string.lower)

        assert.are.equal("é/Plan.md", accented:wiki("Index.md", "Plan"))
        assert.are.equal("abc/Plan.md", emoji:wiki("Index.md", "Plan"))
        assert.are.equal("⭐⭐/Plan.md", star:wiki("Index.md", "Plan"))
    end)

    it("takes the first path byte by byte among paths of the same length", function()
        local sorted = Vault.new({ "a/Plan.md", "b/Plan.md" }, string.lower)
        local reversed = Vault.new({ "b/Plan.md", "a/Plan.md" }, string.lower)

        assert.are.equal("a/Plan.md", sorted:wiki("Index.md", "Plan"))
        assert.are.equal("a/Plan.md", reversed:wiki("Index.md", "Plan"))
    end)

    it("resolves ./, ../ and ./../ from the folder of the note", function()
        local vault = Vault.new({ "Archive/Plan.md", "Plan.md", "Work/Plan.md", "Work/Sub/Plan.md" }, string.lower)

        assert.are.equal("Work/Plan.md", vault:wiki("Work/Tasks.md", "./Plan"))
        assert.are.equal("Work/Plan.md", vault:wiki("Work/Sub/Tasks.md", "../Plan"))
        assert.are.equal("Archive/Plan.md", vault:wiki("Work/Sub/Tasks.md", "../../Archive/Plan"))
        assert.are.equal("Work/Plan.md", vault:wiki("Work/Sub/Tasks.md", "./../Plan"))
    end)

    it("stops ../ at the root", function()
        local vault = Vault.new({ "Plan.md", "Work/Plan.md" }, string.lower)

        assert.are.equal("Plan.md", vault:wiki("Work/Tasks.md", "../../../Plan"))
    end)

    it("searches on for a relative target that is not found exactly, with the folder ending in a slash", function()
        local vault = Vault.new({ "A/Work/Deep/Plan.md", "Workshop/Work/Deep/Plan.md" }, string.lower)

        assert.are.equal("A/Work/Deep/Plan.md", vault:wiki("Work/Tasks.md", "./Deep/Plan"))
        assert.are.equal("A/Work/Deep/Plan.md", vault:wiki("Work/Sub/Tasks.md", "../Deep/Plan"))
    end)

    it("takes an empty target as the note itself when the note is in the vault", function()
        local vault = Vault.new({ "Plan.md", "Work/Tasks.md" }, string.lower)

        assert.are.equal("Work/Tasks.md", vault:wiki("Work/Tasks.md", ""))
        assert.is_nil(vault:wiki("Work/Missing.md", ""))
    end)

    it("finds nothing for a target that starts with file:", function()
        local vault = Vault.new({ "file:Plan.md" }, string.lower)

        assert.is_nil(vault:wiki("Index.md", "file:Plan"))
    end)

    it("finds a name without case through the given lowering function", function()
        local function lower(text)
            return (string.lower(text):gsub("É", "é"))
        end
        local vault = Vault.new({ "École.md" }, lower)

        assert.are.equal("École.md", vault:wiki("Index.md", "école"))
    end)

    it("takes the final sigma for the same letter as sigma", function()
        local final = Vault.new({ "ας.md" }, string.lower)
        local medial = Vault.new({ "ασ.md" }, string.lower)
        local folder = Vault.new({ "B/Plan.md", "ας/Plan.md" }, string.lower)

        assert.are.equal("ας.md", final:wiki("Index.md", "ασ"))
        assert.are.equal("ασ.md", medial:wiki("Index.md", "ας"))
        assert.are.equal("ας/Plan.md", folder:wiki("ας/Tasks.md", "Plan"))
    end)

    it("takes percent signs in the target literally", function()
        local vault = Vault.new({ "My plan.md", "My%20plan.md" }, string.lower)

        assert.are.equal("My%20plan.md", vault:wiki("Index.md", "My%20plan"))
    end)
end)

describe("vault.link", function()
    it("decodes percent escapes, non-ASCII ones included, and then searches as a wiki link", function()
        local vault = Vault.new({ "Café.md", "My plan.md", "Plan.md", "Work/Plan.md" }, string.lower)

        assert.are.equal("My plan.md", vault:link("Index.md", "My%20plan.md"))
        assert.are.equal("My plan.md", vault:link("Index.md", "My%20plan"))
        assert.are.equal("Café.md", vault:link("Index.md", "Caf%C3%A9.md"))
        assert.are.equal("Café.md", vault:link("Index.md", "Caf%c3%a9.md"))
        assert.are.equal("Plan.md", vault:link("Work/Tasks.md", "../Plan.md"))
    end)

    it("first takes a path as written from the folder of the note, without an extension also with .md", function()
        local vault =
            Vault.new({ "Plan.md", "Work/Plan.md", "Work/Sub/Plan.md", "Work/Notes", "Notes.md" }, string.lower)

        assert.are.equal("Work/Plan.md", vault:link("Work/Tasks.md", "Plan.md"))
        assert.are.equal("Work/Plan.md", vault:link("Work/Tasks.md", "plan"))
        assert.are.equal("Work/Sub/Plan.md", vault:link("Work/Tasks.md", "Sub/Plan.md"))
        assert.are.equal("Plan.md", vault:link("Index.md", "Plan.md"))
        assert.are.equal("Plan.md", vault:link("Archive/Tasks.md", "Plan.md"))
        assert.are.equal("Plan.md", vault:link("Work/Tasks.md", "/Plan.md"))
        assert.are.equal("Plan.md", vault:link("Work/Sub/Tasks.md", "../../Plan.md"))
        assert.are.equal("Notes.md", vault:link("Work/Tasks.md", "Notes"))

        local others = Vault.new({ "Plan.md", "Archive/Work/Plan.md", "My plan.md", "Work/My plan.md" }, string.lower)

        assert.are.equal("Plan.md", others:link("Work/Tasks.md", "Plan.md"))
        assert.are.equal("Work/My plan.md", others:link("Work/Tasks.md", "My%20plan.md"))
    end)

    it("takes escapes of reserved characters as written and decodes them when no file has such a name", function()
        local vault = Vault.new({ "C#.md", "C%23.md" }, string.lower)

        assert.are.equal("C%23.md", vault:link("Index.md", "C%23.md"))

        local reserved = {
            { ";", "%3B" },
            { "/", "%2F" },
            { "?", "%3F" },
            { ":", "%3A" },
            { "@", "%40" },
            { "&", "%26" },
            { "=", "%3D" },
            { "+", "%2B" },
            { "$", "%24" },
            { ",", "%2C" },
            { "#", "%23" },
        }
        for _, pair in ipairs(reserved) do
            local char, escape = pair[1], pair[2]

            assert.are.equal(
                "a" .. char .. "b.md",
                Vault.new({ "a" .. char .. "b.md" }, string.lower):link("Index.md", "a" .. escape .. "b.md")
            )
        end
        assert.are.equal("C#.md", Vault.new({ "C#.md" }, string.lower):link("Index.md", "C%23.md"))
        assert.is_nil(Vault.new({ "C#.md" }, string.lower):link("Index.md", "C%2523.md"))
    end)

    it("folds dots anywhere in the path of a link", function()
        local vault = Vault.new({ "a.md", "dir/n.md", "dir/b.md", "sub/c.md" }, string.lower)

        assert.are.equal("a.md", vault:link("dir/n.md", "../sub/../a.md"))
        assert.are.equal("dir/b.md", vault:link("dir/n.md", "x/./../b.md"))
        assert.are.equal("sub/c.md", vault:link("dir/n.md", "../dir/../sub/c"))
        assert.are.equal("a.md", vault:link("dir/n.md", "../../../a.md"))
        assert.are.equal("a.md", vault:link("dir/n.md", "/a.md"))
        assert.are.equal("a.md", vault:link("dir/n.md", "/sub/../a.md"))
        assert.are.equal("n.md", Vault.new({ "n.md", "dir/n.md" }, string.lower):link("dir/x.md", "/../n.md"))
        assert.is_nil(vault:link("dir/n.md", "../sub/../missing.md"))
    end)

    it("finds nothing when a percent sign is not followed by two hex digits", function()
        local vault = Vault.new({ "%ZZ.md", "Plan.md", "Plan%2.md" }, string.lower)

        assert.is_nil(vault:link("Index.md", "%ZZ.md"))
        assert.is_nil(vault:link("Index.md", "Plan%2.md"))
        assert.is_nil(vault:link("Index.md", "Plan.md%"))
    end)

    it("turns no-break spaces into spaces and trims spaces at the ends", function()
        local vault = Vault.new({ "My plan.md", "Work/Tasks.md" }, string.lower)

        assert.are.equal("My plan.md", vault:link("Index.md", "My\194\160plan.md"))
        assert.are.equal("My plan.md", vault:link("Index.md", "My%C2%A0plan.md"))
        assert.are.equal("My plan.md", vault:link("Index.md", "%09My%20plan.md%0A"))
        assert.are.equal("Work/Tasks.md", vault:link("Work/Tasks.md", "%20"))
        assert.are.equal("My plan.md", vault:link("Index.md", "%20%09My%20plan.md%0A%20"))
    end)

    it("trims ASCII white space and no-break spaces at both ends and nothing else", function()
        local vault = Vault.new({ "My plan.md" }, string.lower)

        for _, space in ipairs({ "%09", "%0A", "%0B", "%0C", "%0D", "%20", "%C2%A0" }) do
            assert.are.equal("My plan.md", vault:link("Index.md", space .. "My%20plan.md" .. space), space)
        end

        assert.is_nil(vault:link("Index.md", "%E2%80%8BMy%20plan.md"))
        assert.is_nil(vault:link("Index.md", "%E3%80%80My%20plan.md"))
        assert.is_nil(vault:link("Index.md", "My%20plan.md%EF%BB%BF"))
    end)
end)

describe("vault.relative", function()
    it("writes the address of a file from another file", function()
        assert.are.equal("Plan.md", Vault.relative("Work/Tasks.md", "Work/Plan.md"))
        assert.are.equal("Done/Old.md", Vault.relative("Work/Tasks.md", "Work/Done/Old.md"))
        assert.are.equal("../Index.md", Vault.relative("Work/Tasks.md", "Index.md"))
        assert.are.equal("../Archive/Plan.md", Vault.relative("Work/Tasks.md", "Archive/Plan.md"))
        assert.are.equal("Work/Plan.md", Vault.relative("Tasks.md", "Work/Plan.md"))
    end)

    it("compares folders as whole segments", function()
        assert.are.equal("../Workshop/Plan.md", Vault.relative("Work/Tasks.md", "Workshop/Plan.md"))
    end)

    it("writes the name of the file for a link to itself", function()
        assert.are.equal("Tasks.md", Vault.relative("Work/Tasks.md", "Work/Tasks.md"))
    end)

    it("works with absolute paths", function()
        assert.are.equal(
            "../../../gitnotes/notes/img/diagram.png",
            Vault.relative("/data/cache/gitnotes/Work/Tasks.md", "/data/gitnotes/notes/img/diagram.png")
        )
    end)
end)
