local Plan = require("gitnotes/plan")

local SOURCE = { repo = "artengin/notes", branch = "main" }

local function entry(path, sha)
    return { path = path, type = "blob", size = 1024, sha = sha }
end

local function present()
    return true
end

local function manifest(files)
    return { repo = SOURCE.repo, branch = SOURCE.branch, files = files }
end

describe("plan.build", function()
    it("downloads everything on the first sync without asking", function()
        local note, picture = entry("Note.md", "aaaa"), entry("img/схема.png", "bbbb")

        assert.are.same({
            actions = {
                { kind = "download", entry = note },
                { kind = "download", entry = picture },
            },
            confirm = false,
        }, Plan.build({ note, picture }, nil, SOURCE, present))
    end)

    it("does nothing when every file has the same SHA and is on the disk", function()
        assert.are.same(
            { actions = {}, confirm = false },
            Plan.build(
                { entry("Note.md", "aaaa"), entry("img/схема.png", "bbbb") },
                manifest({ ["Note.md"] = "aaaa", ["img/схема.png"] = "bbbb" }),
                SOURCE,
                present
            )
        )
    end)

    it("downloads a new file and hands over the same entry", function()
        local note, added = entry("Note.md", "aaaa"), entry("Новая.md", "cccc")

        local plan = Plan.build({ note, added }, manifest({ ["Note.md"] = "aaaa" }), SOURCE, present)

        assert.are.same({ actions = { { kind = "download", entry = added } }, confirm = false }, plan)
        assert.are.equal(added, plan.actions[1].entry)
    end)

    it("downloads a file whose SHA has changed", function()
        local note = entry("Note.md", "dddd")

        assert.are.same(
            { actions = { { kind = "download", entry = note } }, confirm = false },
            Plan.build({ note }, manifest({ ["Note.md"] = "aaaa" }), SOURCE, present)
        )
    end)

    it("downloads a file again when its local copy is gone", function()
        local note, picture = entry("Note.md", "aaaa"), entry("img/схема.png", "bbbb")
        local function onDisk(path)
            return path == "img/схема.png"
        end

        assert.are.same(
            { actions = { { kind = "download", entry = note } }, confirm = false },
            Plan.build(
                { note, picture },
                manifest({ ["Note.md"] = "aaaa", ["img/схема.png"] = "bbbb" }),
                SOURCE,
                onDisk
            )
        )
    end)

    it("deletes a file that is gone from the repository", function()
        assert.are.same(
            { actions = { { kind = "delete", path = "Старая.md" } }, confirm = false },
            Plan.build(
                { entry("Note.md", "aaaa") },
                manifest({ ["Note.md"] = "aaaa", ["Старая.md"] = "eeee" }),
                SOURCE,
                present
            )
        )
    end)

    it("deletes the old name and downloads the new one after a rename", function()
        local renamed = entry("Заметка.md", "aaaa")

        assert.are.same({
            actions = {
                { kind = "delete", path = "Note.md" },
                { kind = "download", entry = renamed },
            },
            confirm = false,
        }, Plan.build({ renamed }, manifest({ ["Note.md"] = "aaaa" }), SOURCE, present))
    end)

    it("deletes the old name before downloading a name that differs only in case", function()
        local renamed = entry("Note.md", "aaaa")

        assert.are.same({
            actions = {
                { kind = "delete", path = "note.md" },
                { kind = "download", entry = renamed },
            },
            confirm = false,
        }, Plan.build({ renamed }, manifest({ ["note.md"] = "aaaa" }), SOURCE, present))
    end)

    it("puts every deletion first and orders each group by path byte by byte", function()
        local lower, cyrillic, upper = entry("b.md", "1111"), entry("Ярлык.png", "2222"), entry("B.md", "3333")

        assert.are.same(
            {
                actions = {
                    { kind = "delete", path = "A/x.md" },
                    { kind = "delete", path = "Note.md" },
                    { kind = "delete", path = "Z.md" },
                    { kind = "delete", path = "a.md" },
                    { kind = "delete", path = "b/c.png" },
                    { kind = "delete", path = "img/схема.png" },
                    { kind = "delete", path = "z.md" },
                    { kind = "delete", path = "Работа/План.md" },
                    { kind = "delete", path = "Старая.md" },
                    { kind = "delete", path = "Ярлык.md" },
                    { kind = "delete", path = "я.md" },
                    { kind = "delete", path = "ёж.png" },
                    { kind = "download", entry = upper },
                    { kind = "download", entry = lower },
                    { kind = "download", entry = cyrillic },
                },
                confirm = false,
            },
            Plan.build(
                { cyrillic, lower, upper },
                manifest({
                    ["ёж.png"] = "4444",
                    ["я.md"] = "5555",
                    ["Ярлык.md"] = "6666",
                    ["z.md"] = "7777",
                    ["b/c.png"] = "8888",
                    ["a.md"] = "9999",
                    ["Z.md"] = "aaaa",
                    ["A/x.md"] = "bbbb",
                    ["Старая.md"] = "cccc",
                    ["img/схема.png"] = "dddd",
                    ["Работа/План.md"] = "eeee",
                    ["Note.md"] = "ffff",
                }),
                SOURCE,
                present
            )
        )
    end)

    it("starts from scratch and asks first when the repository is another one", function()
        local note, added = entry("Note.md", "aaaa"), entry("Новая.md", "cccc")

        assert.are.same(
            {
                actions = {
                    { kind = "delete", path = "Note.md" },
                    { kind = "delete", path = "Старая.md" },
                    { kind = "download", entry = note },
                    { kind = "download", entry = added },
                },
                confirm = true,
            },
            Plan.build({ note, added }, {
                repo = "artengin/old",
                branch = "main",
                files = { ["Note.md"] = "aaaa", ["Старая.md"] = "eeee" },
            }, SOURCE, present)
        )
    end)

    it("starts from scratch and asks first when the branch is another one", function()
        local note = entry("Note.md", "aaaa")

        assert.are.same(
            {
                actions = {
                    { kind = "delete", path = "Note.md" },
                    { kind = "download", entry = note },
                },
                confirm = true,
            },
            Plan.build(
                { note },
                { repo = SOURCE.repo, branch = "draft", files = { ["Note.md"] = "aaaa" } },
                SOURCE,
                present
            )
        )
    end)

    it("compares the repository name without case, as GitHub does", function()
        assert.are.same(
            { actions = {}, confirm = false },
            Plan.build(
                { entry("Note.md", "aaaa") },
                { repo = "Artengin/Notes", branch = "main", files = { ["Note.md"] = "aaaa" } },
                SOURCE,
                present
            )
        )
    end)

    it("compares the branch name with case", function()
        local note = entry("Note.md", "aaaa")

        assert.are.same(
            {
                actions = {
                    { kind = "delete", path = "Note.md" },
                    { kind = "download", entry = note },
                },
                confirm = true,
            },
            Plan.build(
                { note },
                { repo = SOURCE.repo, branch = "Main", files = { ["Note.md"] = "aaaa" } },
                SOURCE,
                present
            )
        )
    end)

    it("compares the repository name of the source without case too", function()
        assert.are.same(
            { actions = {}, confirm = false },
            Plan.build(
                { entry("Note.md", "aaaa") },
                manifest({ ["Note.md"] = "aaaa" }),
                { repo = "Artengin/Notes", branch = "main" },
                present
            )
        )
    end)

    it("compares the branch name of the source with case too", function()
        local note = entry("Note.md", "aaaa")

        assert.are.same(
            {
                actions = {
                    { kind = "delete", path = "Note.md" },
                    { kind = "download", entry = note },
                },
                confirm = true,
            },
            Plan.build(
                { note },
                manifest({ ["Note.md"] = "aaaa" }),
                { repo = "artengin/notes", branch = "Main" },
                present
            )
        )
    end)

    it("does not ask when the other source left no files", function()
        local note = entry("Note.md", "aaaa")

        assert.are.same(
            { actions = { { kind = "download", entry = note } }, confirm = false },
            Plan.build({ note }, { repo = "artengin/old", branch = "main", files = {} }, SOURCE, present)
        )
    end)

    it("downloads only the rest after an interrupted sync", function()
        local first, second = entry("a.md", "1111"), entry("b.md", "2222")
        local third, fourth = entry("c.md", "3333"), entry("img/d.png", "4444")

        assert.are.same(
            {
                actions = {
                    { kind = "download", entry = third },
                    { kind = "download", entry = fourth },
                },
                confirm = false,
            },
            Plan.build(
                { first, second, third, fourth },
                manifest({ ["a.md"] = "1111", ["b.md"] = "2222" }),
                SOURCE,
                present
            )
        )
    end)
end)
