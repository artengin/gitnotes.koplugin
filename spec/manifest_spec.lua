local Manifest = require("gitnotes/manifest")

local NOTE = "ce013625030ba8dba906f756967f9e9ca394464a"
local PICTURE = "be3f7b28a1e1b4c7d8e9f0a1b2c3d4e5f6a7b8c9"
local POINTER = "0123456789abcdef0123456789abcdef01234567"

local TEXT = table.concat({
    "gitnotes manifest 1",
    "repo artengin/notes",
    "branch feature/é",
    "notes /mnt/ext1/my notes",
    NOTE .. "\tWork/Plan.md",
    POINTER .. "\tWork/video.md\tlfs",
    PICTURE .. "\timg/diagram.png",
    "end 3",
    "",
}, "\n")

local function sample()
    return {
        repo = "artengin/notes",
        branch = "feature/é",
        notes = "/mnt/ext1/my notes",
        files = { ["Work/Plan.md"] = NOTE, ["img/diagram.png"] = PICTURE, ["Work/video.md"] = POINTER },
        lfs = { ["Work/video.md"] = true },
    }
end

local function replaced(line, by)
    local text = TEXT:gsub(line:gsub("%p", "%%%0"), (by:gsub("%%", "%%%%")), 1)
    return text
end

describe("manifest.serialize", function()
    it("writes the header, one line per file in path order and the closing count", function()
        assert.are.equal(TEXT, Manifest.serialize(sample()))
    end)

    it("writes an empty list with a zero count", function()
        assert.are.equal(
            "gitnotes manifest 1\nrepo artengin/notes\nbranch main\nnotes /notes\nend 0\n",
            Manifest.serialize({ repo = "artengin/notes", branch = "main", notes = "/notes", files = {}, lfs = {} })
        )
    end)
end)

describe("manifest.parse", function()
    it("reads what serialize wrote", function()
        assert.are.same(sample(), Manifest.parse(TEXT))
    end)

    it("reads an empty list", function()
        assert.are.same(
            { repo = "artengin/notes", branch = "main", notes = "/notes", files = {}, lfs = {} },
            Manifest.parse("gitnotes manifest 1\nrepo artengin/notes\nbranch main\nnotes /notes\nend 0\n")
        )
    end)

    it("treats a missing file as no manifest", function()
        assert.is_nil(Manifest.parse(nil))
    end)

    it("rejects an empty file", function()
        assert.is_nil(Manifest.parse(""))
    end)

    it("rejects an unknown format version", function()
        assert.is_nil(Manifest.parse(replaced("gitnotes manifest 1", "gitnotes manifest 2")))
    end)

    it("rejects a file cut at a line boundary", function()
        assert.is_nil(Manifest.parse(TEXT:match("^(.*\tWork/Plan%.md\n)")))
    end)

    it("rejects a file cut inside a line", function()
        assert.is_nil(Manifest.parse(TEXT:sub(1, #TEXT - 3)))
    end)

    it("rejects a closing count that does not match the lines", function()
        assert.is_nil(Manifest.parse(replaced("end 3", "end 2")))
    end)

    it("rejects a closing line that is not a count", function()
        assert.is_nil(Manifest.parse(replaced("end 3", "end three")))
    end)

    it("rejects lines after the closing count", function()
        assert.is_nil(Manifest.parse(TEXT .. NOTE .. "\tExtra.md\n"))
    end)

    it("rejects a piece of a line after the closing count", function()
        assert.is_nil(Manifest.parse(TEXT .. NOTE))
    end)

    it("rejects a file without the last line break", function()
        assert.is_nil(Manifest.parse(TEXT:sub(1, #TEXT - 1)))
    end)

    it("rejects each header line that is missing or misnamed", function()
        for _, case in ipairs({
            { "repo artengin/notes", "owner artengin/notes" },
            { "repo artengin/notes", "repo " },
            { "branch feature/é", "ref feature/é" },
            { "branch feature/é", "branch " },
            { "notes /mnt/ext1/my notes", "folder /mnt/ext1/my notes" },
            { "notes /mnt/ext1/my notes", "notes " },
        }) do
            assert.is_nil(Manifest.parse(replaced(case[1], case[2])), case[2])
        end
    end)

    it("rejects a broken file line", function()
        for _, line in ipairs({
            NOTE .. " Work/Plan.md",
            NOTE .. "\t",
            NOTE:sub(2) .. "\tWork/Plan.md",
            NOTE .. "0\tWork/Plan.md",
            ("g"):rep(40) .. "\tWork/Plan.md",
            NOTE .. "\tWork/Plan.md\tbig",
            NOTE .. "\tWork/Plan.md\t",
            NOTE .. "\tWork/Plan.md\tlfs\tlfs",
            "",
        }) do
            assert.is_nil(Manifest.parse(replaced(NOTE .. "\tWork/Plan.md", line)), line)
        end
    end)

    it("rejects the same path listed twice", function()
        assert.is_nil(Manifest.parse(replaced(PICTURE .. "\timg/diagram.png", NOTE .. "\tWork/Plan.md")))
    end)
end)
