local Changes = require("gitnotes/changes")

local BASE, MINE, THEIRS = "base", "mine", "theirs"

local function check(kind, cases)
    for index, case in ipairs(cases) do
        local change = { kind = kind, sent = case.sent }
        assert.are.equal(case.action, (Changes.decide(change, case)), kind .. " " .. index)
    end
end

describe("changes of a note", function()
    it("remember the commit the note was synchronized with", function()
        assert.are.same({ kind = "edited", commit = "c1" }, Changes.edited(nil, "c1"))
        assert.are.same({ kind = "deleted", commit = "c1" }, Changes.deleted(nil, BASE, "c1"))
    end)

    it("keep the first commit and the text sent when the note is edited again", function()
        local change = { kind = "edited", commit = "c1", sent = "s1" }

        assert.are.same({ kind = "edited", commit = "c1", sent = "s1" }, Changes.edited(change, "c2"))
    end)

    it("turn a deleted or restored note into an edited one from the same commit", function()
        for _, kind in ipairs({ "deleted", "restore" }) do
            assert.are.same(
                { kind = "edited", commit = "c1", sent = "s1" },
                Changes.edited({ kind = kind, commit = "c1", sent = "s1" }, "c2")
            )
        end
    end)

    it("turn an edited note into a deleted one from the same commit", function()
        assert.are.same(
            { kind = "deleted", commit = "c1", sent = "s1" },
            Changes.deleted({ kind = "edited", commit = "c1", sent = "s1" }, BASE, "c2")
        )
    end)

    it("never take a newer commit for a note marked without one", function()
        assert.are.same({ kind = "edited" }, Changes.edited({ kind = "edited" }, "c2"))
        assert.are.same({ kind = "deleted" }, Changes.deleted({ kind = "edited" }, BASE, "c2"))
    end)

    it("vanish when a note GitHub never had is deleted", function()
        assert.is_nil(Changes.deleted({ kind = "edited", commit = "c1" }, nil, "c1"))
        assert.is_nil(Changes.deleted(nil, nil, "c1"))
    end)

    it("stay when a new note that may have reached GitHub is deleted", function()
        assert.are.same(
            { kind = "deleted", commit = "c1", sent = "s1" },
            Changes.deleted({ kind = "edited", commit = "c1", sent = "s1" }, nil, "c1")
        )
    end)

    it("leave the given change as it was", function()
        local change = { kind = "edited", commit = "c1" }

        Changes.deleted(change, BASE, "c2")

        assert.are.same({ kind = "edited", commit = "c1" }, change)
    end)

    it("remember the version of GitHub the text of the reader was kept over", function()
        local change = { kind = "edited", commit = "c1", sent = "s1" }

        assert.are.same({ kind = "edited", commit = "c1", sent = "s1", seen = THEIRS }, Changes.kept(change, THEIRS))
        assert.are.same({ kind = "edited", commit = "c1", sent = "s1" }, change)
    end)

    it("keep the remembered version of GitHub when the note is edited again", function()
        local change = { kind = "edited", commit = "c1", seen = THEIRS }

        assert.are.same({ kind = "edited", commit = "c1", seen = THEIRS }, Changes.edited(change, "c2"))
    end)
end)

describe("changes.path", function()
    it("gives the spelling of the manifest, then of a change, then the given one", function()
        local files, changes = { ["Work/Plan.md"] = BASE }, { ["New.md"] = { kind = "edited" } }

        assert.are.equal("Work/Plan.md", Changes.path("work/plan.md", files, changes, string.lower))
        assert.are.equal("New.md", Changes.path("NEW.md", files, changes, string.lower))
        assert.are.equal("Other.md", Changes.path("Other.md", files, changes, string.lower))
    end)

    it("prefers the exact spelling", function()
        local files = { ["a.md"] = BASE, ["A.md"] = BASE }

        assert.are.equal("a.md", Changes.path("a.md", files, {}, string.lower))
        assert.are.equal("A.md", Changes.path("A.md", files, {}, string.lower))
    end)
end)

describe("changes.decide for an edited note", function()
    it("sends the text over the version it was made from", function()
        check("edited", { { base = BASE, file = MINE, remote = BASE, action = "send" } })
    end)

    it("sends the text as a new note when GitHub has none", function()
        check("edited", {
            { file = MINE, action = "send" },
            { base = BASE, file = MINE, action = "send" },
        })
    end)

    it("leaves the note to the reader when GitHub has another text", function()
        check("edited", {
            { base = BASE, file = MINE, remote = THEIRS, action = "conflict" },
            { file = MINE, remote = THEIRS, action = "conflict" },
        })
    end)

    it("leaves the note to the reader when GitHub has its name in another letter case", function()
        check("edited", {
            { file = MINE, twin = true, action = "conflict" },
            { base = BASE, file = MINE, twin = true, action = "conflict" },
        })
    end)

    it("accepts the text GitHub already has", function()
        check("edited", {
            { base = BASE, file = MINE, remote = MINE, action = "accept" },
            { file = MINE, remote = MINE, action = "accept" },
            { base = BASE, file = BASE, remote = BASE, action = "accept" },
        })
    end)

    it("has nothing to send without a new text", function()
        check("edited", {
            { base = BASE, remote = BASE, action = "release" },
            { base = BASE, file = "none", empty = true, remote = BASE, action = "release" },
            { file = "none", empty = true, action = "release" },
            { base = BASE, file = BASE, remote = THEIRS, action = "release" },
            { base = BASE, file = BASE, action = "release" },
        })
    end)

    it("takes the text sent before for the base when GitHub has it", function()
        check("edited", {
            { base = BASE, sent = "sent", file = MINE, remote = "sent", action = "send" },
            { sent = "sent", file = MINE, remote = "sent", action = "send" },
            { base = BASE, sent = "sent", file = BASE, remote = "sent", action = "send" },
            { base = BASE, sent = "sent", file = MINE, remote = THEIRS, action = "conflict" },
            { base = BASE, sent = "sent", file = MINE, remote = BASE, action = "send" },
        })
    end)
end)

describe("changes.decide for a deleted note", function()
    it("deletes the version it was made from", function()
        check("deleted", {
            { base = BASE, remote = BASE, action = "delete" },
            { sent = "sent", remote = "sent", action = "delete" },
        })
    end)

    it("keeps the version changed on GitHub", function()
        check("deleted", {
            { base = BASE, remote = THEIRS, action = "keep" },
            { remote = THEIRS, action = "keep" },
            { base = BASE, twin = true, action = "keep" },
            { twin = true, action = "keep" },
        })
    end)

    it("has nothing to delete when GitHub has the note no more", function()
        check("deleted", { { base = BASE, action = "release" }, { sent = "sent", action = "release" } })
    end)

    it("deletes nothing while the note is on the reader", function()
        check("deleted", {
            { base = BASE, file = BASE, remote = BASE, action = "release" },
            { base = BASE, file = MINE, action = "release" },
        })
    end)
end)

describe("changes.decide for a restored note", function()
    it("takes the version of GitHub", function()
        check("restore", {
            { base = BASE, file = MINE, remote = BASE, action = "replace" },
            { base = BASE, file = MINE, remote = THEIRS, action = "replace" },
            { base = BASE, remote = BASE, action = "replace" },
        })
    end)

    it("accepts the text GitHub already has", function()
        check("restore", { { base = BASE, file = THEIRS, remote = THEIRS, action = "accept" } })
    end)

    it("removes the note GitHub has no more", function()
        check("restore", {
            { base = BASE, file = MINE, action = "remove" },
            { base = BASE, action = "remove" },
            { base = BASE, file = MINE, twin = true, action = "remove" },
        })
    end)
end)

describe("changes of a renamed note", function()
    local RENAMED = { kind = "edited", commit = "c1", sent = "s1", seen = "s2", from = "A.md" }

    it("remember the old name through an edit, a cancelled edit and a kept version", function()
        assert.are.same(RENAMED, Changes.edited(RENAMED, "c2"))
        assert.are.equal("A.md", Changes.restored(RENAMED).from)
        assert.are.equal("A.md", Changes.kept(RENAMED, "s3").from)
    end)

    it("forget the old name when the note is deleted or is no longer renamed", function()
        local plain = { kind = "edited", commit = "c1", sent = "s1", seen = "s2" }

        assert.are.same(
            { kind = "deleted", commit = "c1", sent = "s1", seen = "s2" },
            Changes.deleted(RENAMED, BASE, "c2")
        )
        assert.are.same(plain, Changes.plain(RENAMED))
        assert.are.equal("A.md", RENAMED.from)
    end)

    it("mark a new name with the old one and keep what the note already carried", function()
        assert.are.same({ kind = "edited", commit = "c1", from = "A.md" }, Changes.named(nil, "A.md", "c1"))
        assert.are.same(
            RENAMED,
            Changes.named({ kind = "edited", commit = "c1", sent = "s1", seen = "s2" }, "A.md", "c2")
        )
        assert.are.same(
            { kind = "restore", commit = "c1" },
            Changes.named({ kind = "restore", commit = "c1" }, nil, "c2")
        )
        assert.are.equal("edited", Changes.named({ kind = "deleted", commit = "c1" }, "A.md", "c2").kind)
    end)

    local function decide(cases)
        for index, case in ipairs(cases) do
            local change = { kind = case.kind or "edited", sent = case.sent, from = "A.md" }
            assert.are.same({ case.action, case.nameOnly }, { Changes.renamed(change, case) }, "case " .. index)
        end
    end

    it("send the name alone, with the text or after the text, as GitHub has the old name", function()
        decide({
            { base = BASE, file = BASE, remote = BASE, action = "move", nameOnly = true },
            { base = BASE, file = BASE, remote = THEIRS, action = "move", nameOnly = true },
            { base = BASE, file = "", empty = true, remote = BASE, action = "move", nameOnly = true },
            { base = BASE, file = MINE, kind = "restore", remote = THEIRS, action = "move", nameOnly = true },
            { base = BASE, file = MINE, remote = BASE, action = "move", nameOnly = false },
            { base = BASE, file = MINE, remote = MINE, action = "move", nameOnly = true },
            { base = BASE, file = MINE, remote = MINE, sent = MINE, action = "move", nameOnly = true },
            { base = BASE, file = "newer", remote = MINE, sent = MINE, action = "move", nameOnly = false },
            { base = BASE, file = MINE, remote = THEIRS, action = "conflict", nameOnly = false },
            { base = BASE, file = MINE, remote = THEIRS, sent = "lost", action = "conflict", nameOnly = false },
        })
    end)

    it("do not send a name GitHub has for another note", function()
        decide({
            {
                base = BASE,
                file = BASE,
                remote = BASE,
                target = THEIRS,
                busy = true,
                action = "occupied",
                nameOnly = true,
            },
            { base = BASE, file = MINE, remote = BASE, busy = true, action = "occupied", nameOnly = false },
        })
    end)

    it("follow GitHub when it has the old name no more", function()
        decide({
            { base = BASE, file = BASE, action = "revert", nameOnly = true },
            { base = BASE, file = MINE, kind = "restore", action = "revert", nameOnly = true },
            { base = BASE, file = MINE, action = "detach", nameOnly = false },
            { base = BASE, file = BASE, target = BASE, action = "adopt", nameOnly = true },
            { base = BASE, file = BASE, target = THEIRS, busy = true, action = "adopt", nameOnly = true },
            { base = BASE, file = MINE, target = MINE, action = "detach", nameOnly = false },
            { base = BASE, file = MINE, target = THEIRS, action = "detach", nameOnly = false },
        })
    end)

    it("go away when the renamed file is not there", function()
        decide({
            { base = BASE, remote = BASE, action = "release", nameOnly = false },
            { base = BASE, remote = THEIRS, kind = "restore", action = "release", nameOnly = true },
        })
    end)

    it("are listed as renamed while the file is there or out of sight", function()
        assert.are.equal("renamed", Changes.state(RENAMED, { base = BASE, file = BASE }))
        assert.are.equal("renamed", Changes.state(RENAMED, { base = BASE, file = MINE }))
        assert.are.equal("renamed", Changes.state(RENAMED, { base = BASE, file = "", empty = true }))
        assert.are.equal("renamed", Changes.state(RENAMED, { hidden = true }))
        assert.are.equal("renamed", Changes.state({ kind = "restore", from = "A.md" }, { base = BASE, file = MINE }))
        assert.is_nil(Changes.state(RENAMED, { base = BASE }))
    end)
end)

describe("changes.state", function()
    it("names an edited, a new and a deleted note", function()
        assert.are.equal("edited", Changes.state({ kind = "edited" }, { base = BASE, file = MINE }))
        assert.are.equal("new", Changes.state({ kind = "edited" }, { file = MINE }))
        assert.are.equal("deleted", Changes.state({ kind = "deleted" }, { base = BASE }))
    end)

    it("names a cancelled change that waits for the synchronization", function()
        assert.are.equal("restore", Changes.state({ kind = "restore" }, { base = BASE, file = MINE }))
        assert.are.equal("restore", Changes.state({ kind = "restore" }, { base = BASE }))
    end)

    it("is nothing when the note has no new text", function()
        assert.is_nil(Changes.state({ kind = "edited" }, { base = BASE, file = BASE }))
        assert.is_nil(Changes.state({ kind = "edited" }, { base = BASE }))
        assert.is_nil(Changes.state({ kind = "edited" }, { base = BASE, file = MINE, empty = true }))
    end)

    it("is nothing when a deleted note is on the reader again", function()
        assert.is_nil(Changes.state({ kind = "deleted" }, { base = BASE, file = BASE }))
    end)

    it("names every change while the notes are out of sight", function()
        assert.are.equal("edited", Changes.state({ kind = "edited" }, { base = BASE, hidden = true }))
        assert.are.equal("new", Changes.state({ kind = "edited" }, { hidden = true }))
        assert.are.equal("deleted", Changes.state({ kind = "deleted" }, { base = BASE, hidden = true }))
        assert.are.equal("restore", Changes.state({ kind = "restore" }, { base = BASE, hidden = true }))
    end)

    it("counts the text of the base as a change when another text may have reached GitHub", function()
        assert.are.equal("edited", Changes.state({ kind = "edited", sent = MINE }, { base = BASE, file = BASE }))
    end)
end)
