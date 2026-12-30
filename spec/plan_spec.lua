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

local function expected(fields)
    local result = { deletes = {}, moves = {}, downloads = {}, confirm = false }
    for name, value in pairs(fields) do
        result[name] = value
    end
    result.total = #result.deletes + 2 * #result.moves + #result.downloads
    return result
end

local function free()
    return false
end

local function build(entries, current, source, exists, held)
    return Plan.build(entries, current, source, exists, held or free)
end

describe("plan.build", function()
    it("downloads everything on the first sync without asking", function()
        local note, picture = entry("Note.md", "aaaa"), entry("img/diagram.png", "bbbb")

        assert.are.same(expected({ downloads = { note, picture } }), build({ note, picture }, nil, SOURCE, present))
    end)

    it("neither downloads, moves nor deletes a held path", function()
        local function held(path)
            return path:lower() == "mine.md"
        end

        assert.are.same(
            expected({}),
            build({ entry("mine.md", "bbbb") }, manifest({ ["Mine.md"] = "aaaa" }), SOURCE, present, held)
        )
        assert.are.same(
            expected({ downloads = { entry("Other.md", "aaaa") } }),
            build({ entry("Other.md", "aaaa") }, manifest({ ["Mine.md"] = "aaaa" }), SOURCE, present, held)
        )
        assert.are.same(
            expected({ deletes = { "Other.md" } }),
            build({ entry("Mine.md", "aaaa") }, manifest({ ["Other.md"] = "aaaa" }), SOURCE, present, held)
        )
    end)

    it("does nothing when every file has the same SHA and is on the disk", function()
        assert.are.same(
            expected({}),
            build(
                { entry("Note.md", "aaaa"), entry("img/diagram.png", "bbbb") },
                manifest({ ["Note.md"] = "aaaa", ["img/diagram.png"] = "bbbb" }),
                SOURCE,
                present
            )
        )
    end)

    it("downloads a new file and hands over the same entry", function()
        local note, added = entry("Note.md", "aaaa"), entry("New.md", "cccc")

        local plan = build({ note, added }, manifest({ ["Note.md"] = "aaaa" }), SOURCE, present)

        assert.are.same(expected({ downloads = { added } }), plan)
        assert.are.equal(added, plan.downloads[1])
    end)

    it("downloads a file whose SHA has changed", function()
        local note = entry("Note.md", "dddd")

        assert.are.same(
            expected({ downloads = { note } }),
            build({ note }, manifest({ ["Note.md"] = "aaaa" }), SOURCE, present)
        )
    end)

    it("downloads a file again when its local copy is gone", function()
        local note, picture = entry("Note.md", "aaaa"), entry("img/diagram.png", "bbbb")
        local function onDisk(file)
            return file.path == "img/diagram.png"
        end

        assert.are.same(
            expected({ downloads = { note } }),
            build({ note, picture }, manifest({ ["Note.md"] = "aaaa", ["img/diagram.png"] = "bbbb" }), SOURCE, onDisk)
        )
    end)

    it("deletes a file that is gone from the repository", function()
        assert.are.same(
            expected({ deletes = { "Old.md" } }),
            build(
                { entry("Note.md", "aaaa") },
                manifest({ ["Note.md"] = "aaaa", ["Old.md"] = "eeee" }),
                SOURCE,
                present
            )
        )
    end)

    it("moves a file whose name differs only in case", function()
        local renamed = entry("Note.md", "aaaa")

        assert.are.same(
            expected({ moves = { { from = "note.md", entry = renamed } } }),
            build({ renamed }, manifest({ ["note.md"] = "aaaa" }), SOURCE, present)
        )
    end)

    it("pairs deletions with downloads of the same SHA in the order of their paths", function()
        local first, second, third = entry("X.md", "aaaa"), entry("Y.md", "aaaa"), entry("Z.md", "aaaa")

        assert.are.same(
            expected({
                moves = { { from = "A.md", entry = first }, { from = "B.md", entry = second } },
                downloads = { third },
            }),
            build({ third, second, first }, manifest({ ["B.md"] = "aaaa", ["A.md"] = "aaaa" }), SOURCE, present)
        )
    end)

    it("moves a file that is on the disk rather than one with the same SHA that is not", function()
        local note = entry("Z.md", "aaaa")
        local function onDisk(file)
            return file.path == "B.md" and file.size == 0
        end

        assert.are.same(
            expected({ deletes = { "A.md", "C.md" }, moves = { { from = "B.md", entry = note } } }),
            build({ note }, manifest({ ["A.md"] = "aaaa", ["B.md"] = "aaaa", ["C.md"] = "aaaa" }), SOURCE, onDisk)
        )
    end)

    it("never moves a file from an unsafe path", function()
        local note = entry("Note.md", "aaaa")

        assert.are.same(
            expected({ deletes = { "../Note.md" }, downloads = { note } }),
            build({ note }, manifest({ ["../Note.md"] = "aaaa" }), SOURCE, present)
        )
    end)

    it("puts every deletion first and orders each group by path byte by byte", function()
        local lower, accented, upper = entry("b.md", "1111"), entry("Étiquette.png", "2222"), entry("B.md", "3333")

        assert.are.same(
            expected({
                deletes = {
                    "A/x.md",
                    "Note.md",
                    "Old.md",
                    "Work/Plan.md",
                    "Z.md",
                    "a.md",
                    "b/c.png",
                    "img/diagram.png",
                    "z.md",
                    "Étiquette.md",
                    "é.md",
                    "ω.png",
                },
                downloads = { upper, lower, accented },
            }),
            build(
                { accented, lower, upper },
                manifest({
                    ["ω.png"] = "4444",
                    ["é.md"] = "5555",
                    ["Étiquette.md"] = "6666",
                    ["z.md"] = "7777",
                    ["b/c.png"] = "8888",
                    ["a.md"] = "9999",
                    ["Z.md"] = "aaaa",
                    ["A/x.md"] = "bbbb",
                    ["Old.md"] = "cccc",
                    ["img/diagram.png"] = "dddd",
                    ["Work/Plan.md"] = "eeee",
                    ["Note.md"] = "ffff",
                }),
                SOURCE,
                present
            )
        )
    end)

    it("asks first when the repository is another one and keeps the files with the same SHA", function()
        local note, added = entry("Note.md", "aaaa"), entry("New.md", "cccc")

        assert.are.same(
            expected({ deletes = { "Old.md" }, downloads = { added }, confirm = true }),
            build({ note, added }, {
                repo = "artengin/old",
                branch = "main",
                files = { ["Note.md"] = "aaaa", ["Old.md"] = "eeee" },
            }, SOURCE, present)
        )
    end)

    it("asks first when the branch is another one and downloads what differs", function()
        local note, changed = entry("Note.md", "aaaa"), entry("Plan.md", "dddd")

        assert.are.same(
            expected({ downloads = { changed }, confirm = true }),
            build(
                { note, changed },
                { repo = SOURCE.repo, branch = "draft", files = { ["Note.md"] = "aaaa", ["Plan.md"] = "bbbb" } },
                SOURCE,
                present
            )
        )
    end)

    it("asks first even when the other source has the very same files", function()
        assert.are.same(
            expected({ confirm = true }),
            build(
                { entry("Note.md", "aaaa") },
                { repo = SOURCE.repo, branch = "draft", files = { ["Note.md"] = "aaaa" } },
                SOURCE,
                present
            )
        )
    end)

    it("takes a name with the .git tail for the same repository", function()
        assert.are.same(
            expected({}),
            build(
                { entry("Note.md", "aaaa") },
                { repo = "artengin/notes.git", branch = "main", files = { ["Note.md"] = "aaaa" } },
                { repo = "Artengin/Notes", branch = "main" },
                present
            )
        )
        assert.are.same(
            expected({}),
            build({ entry("Note.md", "aaaa") }, manifest({ ["Note.md"] = "aaaa" }), {
                repo = "artengin/notes.git",
                branch = "main",
            }, present)
        )
    end)

    it("compares the repository name without case, as GitHub does", function()
        assert.are.same(
            expected({}),
            build(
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
            expected({ confirm = true }),
            build({ note }, { repo = SOURCE.repo, branch = "Main", files = { ["Note.md"] = "aaaa" } }, SOURCE, present)
        )
    end)

    it("compares the repository name of the source without case too", function()
        assert.are.same(
            expected({}),
            build(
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
            expected({ confirm = true }),
            build({ note }, manifest({ ["Note.md"] = "aaaa" }), { repo = "artengin/notes", branch = "Main" }, present)
        )
    end)

    it("does not ask when the other source left no files", function()
        local note = entry("Note.md", "aaaa")

        assert.are.same(
            expected({ downloads = { note } }),
            build({ note }, { repo = "artengin/old", branch = "main", files = {} }, SOURCE, present)
        )
    end)
end)
