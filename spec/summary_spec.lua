local Summary = require("gitnotes/summary")

local texts = Summary.new("C")

local function repository(name, folder, branch)
    return {
        repository = name,
        branch = branch or "main",
        tokenPath = "/data/settings/gitnotes." .. folder .. ".token",
    }
end

local WORK = repository("artengin/work", "work", "draft")
local OBSIDIAN = repository("artengin/obsidian", "obsidian")

local function changes(fields)
    local result = { downloaded = 0, moved = 0, deleted = 0, skipped = {}, modified = {}, failed = {}, undeleted = {} }
    for name, value in pairs(fields or {}) do
        result[name] = value
    end
    return result
end

describe("summary stops", function()
    it("name the token file of their own repository", function()
        assert.are.equal(
            "The token file is empty: /data/settings/gitnotes.obsidian.token",
            texts.stop({ kind = "token", reason = "empty" }, {}, OBSIDIAN)
        )
        assert.are.equal(
            "The token file has characters a GitHub token never has: /data/settings/gitnotes.work.token",
            texts.stop({ kind = "token", reason = "invalid" }, {}, WORK)
        )
    end)

    it("name the repository and the branch of their own repository when GitHub does not find them", function()
        assert.are.equal(
            "Repository artengin/work or its branch draft was not found on GitHub.",
            texts.stop({ kind = "not_found" }, {}, WORK)
        )
        assert.are.equal(
            "Repository artengin/obsidian or its branch main was not found on GitHub.\n"
                .. "A private repository needs a token.",
            texts.stop({ kind = "not_found", repository = "artengin/obsidian", branch = "main" }, { anonymous = true })
        )
    end)

    it("name the folder they were given", function()
        assert.are.equal(
            "Cannot create the notes folder: /notes/work",
            texts.stop({ kind = "notes", reason = "create", dir = "/notes/work" }, {})
        )
        assert.are.equal(
            "The notes folder cannot hold the KOReader data folder: /mnt/ext1",
            texts.stop({ kind = "notes", reason = "data", dir = "/mnt/ext1" }, {})
        )
    end)

    it("fill the details of the stop into the text and name an unknown stop by its kind", function()
        assert.are.equal(
            "GitHub answered with code 502. Try again later.",
            texts.stop({ kind = "http", status = 502 }, {}, WORK)
        )
        assert.are.equal(
            "GitHub answered with code 403. Try again later.",
            texts.stop({ kind = "http", status = 403 }, { anonymous = true }, WORK)
        )
        assert.are.equal(
            "GitHub answered with code 403. Try again later.\n"
                .. "If this repeats, check the token: it needs the Contents: Read-only permission.",
            texts.stop({ kind = "http", status = 403 }, { anonymous = false }, WORK)
        )
        assert.are.equal("No network connection. Turn on Wi-Fi and try again.", texts.stop({ kind = "offline" }, {}))
        assert.are.equal("Synchronization stopped: strange", texts.stop({ kind = "strange" }, {}, WORK))
    end)
end)

describe("summary of a run", function()
    it("gives a block under the name of every repository and one line to a repository without changes", function()
        local text = texts.run({
            results = {
                {
                    repository = WORK,
                    summary = changes({
                        downloaded = 2,
                        deleted = 1,
                        skipped = {
                            { path = "a.py", reason = "extension" },
                            { path = ".obsidian/x", reason = "hidden" },
                        },
                    }),
                },
                { repository = OBSIDIAN, summary = changes({ skipped = { { path = "b.py", reason = "extension" } } }) },
            },
            left = {},
        })

        assert.are.equal(
            table.concat({
                "artengin/work",
                "Downloaded: 2",
                "Moved: 0",
                "Deleted: 1",
                "Skipped: 2 (file type: 1, hidden: 1)",
                "",
                "artengin/obsidian: no changes",
            }, "\n"),
            text
        )
    end)

    it("names the new name of a renamed repository even without changes", function()
        local text = texts.run({
            results = { { repository = WORK, summary = changes({ renamed = "team/ideas" }) } },
            left = {},
        })

        assert.are.equal(
            table.concat({
                "artengin/work",
                "The repository has a new name on GitHub: team/ideas",
                "Downloaded: 0",
                "Moved: 0",
                "Deleted: 0",
            }, "\n"),
            text
        )
    end)

    it("puts the stop of a repository into its own block", function()
        local text = texts.run({
            results = {
                { repository = WORK, summary = { stop = { kind = "not_found" }, anonymous = false } },
                { repository = OBSIDIAN, summary = changes({ stop = { kind = "token", reason = "empty" } }) },
            },
            left = {},
        })

        assert.are.equal(
            table.concat({
                "artengin/work",
                "Repository artengin/work or its branch draft was not found on GitHub.",
                "",
                "artengin/obsidian",
                "The token file is empty: /data/settings/gitnotes.obsidian.token",
                "Downloaded: 0",
                "Moved: 0",
                "Deleted: 0",
            }, "\n"),
            text
        )
    end)

    it("gives the exception of a repository in its block", function()
        local text = texts.run({ results = { { repository = WORK, error = "tree exploded" } }, left = {} })

        assert.are.equal("artengin/work\nSynchronization failed: tree exploded", text)
    end)

    it("shows the lists of a repository cut at five paths and the folder it left behind", function()
        local text = texts.run({
            results = {
                {
                    repository = WORK,
                    summary = changes({
                        modified = { "1.md", "2.md", "3.md", "4.md", "5.md", "6.md" },
                        failed = { "a.png" },
                        undeleted = { "b.md" },
                        previous = "/notes",
                    }),
                },
            },
            left = {},
        })

        assert.are.equal(
            table.concat({
                "artengin/work",
                "Downloaded: 0",
                "Moved: 0",
                "Deleted: 0",
                "Changed on the reader, left as is: 6",
                "1.md",
                "2.md",
                "3.md",
                "4.md",
                "5.md",
                "…",
                "Not downloaded: 1",
                "a.png",
                "Not deleted: 1",
                "b.md",
                "The previous notes folder was left as is: /notes",
            }, "\n"),
            text
        )
    end)

    it("gives a whole block to a repository with only a list or only the folder it left behind", function()
        local text = texts.run({
            results = {
                { repository = WORK, summary = changes({ previous = "/notes" }) },
                { repository = OBSIDIAN, summary = changes({ failed = { "a.png" } }) },
            },
            left = {},
        })

        assert.are.equal(
            table.concat({
                "artengin/work",
                "Downloaded: 0",
                "Moved: 0",
                "Deleted: 0",
                "The previous notes folder was left as is: /notes",
                "",
                "artengin/obsidian",
                "Downloaded: 0",
                "Moved: 0",
                "Deleted: 0",
                "Not downloaded: 1",
                "a.png",
            }, "\n"),
            text
        )
    end)

    it("names the repositories that did not run after the stop of the run", function()
        local text = texts.run({
            stop = { kind = "cancelled" },
            results = { { repository = WORK, summary = changes() } },
            left = { OBSIDIAN, repository("artengin/notes", "notes") },
        })

        assert.are.equal(
            table.concat({
                "artengin/work: no changes",
                "",
                "Synchronization was stopped.",
                "Not synchronized: artengin/obsidian, artengin/notes",
            }, "\n"),
            text
        )
    end)

    it("names every repository as not synchronized when the run stops before the first", function()
        local text = texts.run({ stop = { kind = "offline" }, results = {}, left = { WORK, OBSIDIAN } })

        assert.are.equal(
            "No network connection. Turn on Wi-Fi and try again.\nNot synchronized: artengin/work, artengin/obsidian",
            text
        )
    end)

    it("names the repositories left after a stop inside a repository without a stop of the run", function()
        local text = texts.run({
            results = { { repository = WORK, summary = changes({ stop = { kind = "offline" } }) } },
            left = { OBSIDIAN },
        })

        assert.are.equal(
            table.concat({
                "artengin/work",
                "No network connection. Turn on Wi-Fi and try again.",
                "Downloaded: 0",
                "Moved: 0",
                "Deleted: 0",
                "",
                "Not synchronized: artengin/obsidian",
            }, "\n"),
            text
        )
    end)

    it("counts what was sent to GitHub even when nothing was downloaded", function()
        local text = texts.run({
            results = { { repository = WORK, summary = changes({ sent = 2, unsent = {}, kept = {} }) } },
            left = {},
        })

        assert.are.equal(
            table.concat({ "artengin/work", "Sent to GitHub: 2", "Downloaded: 0", "Moved: 0", "Deleted: 0" }, "\n"),
            text
        )
    end)

    it("keeps one line for a repository whose changes led to nothing", function()
        local text = texts.run({
            results = { { repository = WORK, summary = changes({ sent = 0, unsent = {}, kept = {} }) } },
            left = {},
        })

        assert.are.equal("artengin/work: no changes", text)
    end)

    it("does not call a run that only took a name back a run without changes", function()
        local text = texts.run({
            results = {
                { repository = WORK, summary = changes({ sent = 0, unsent = {}, kept = {}, lost = { "B.md" } }) },
            },
            left = {},
        })

        assert.is_truthy(text:find("the name given on the reader is gone: 1\nB.md", 1, true))
    end)

    it("groups the notes that were not sent by the reason", function()
        local text = texts.run({
            results = {
                {
                    repository = WORK,
                    summary = changes({
                        sent = 0,
                        unsent = {
                            { path = "1.md", reason = "conflict" },
                            { path = "2.md", reason = "refused", detail = "2.md does not match" },
                            { path = "3.md", reason = "conflict" },
                            { path = "4.md", reason = "denied", detail = "No access" },
                            { path = "5.md", reason = "denied", detail = "No access" },
                            { path = "8.md", reason = "kept" },
                            { path = "10.md", reason = "occupied" },
                        },
                        kept = { "6.md" },
                        lost = { "11.md" },
                    }),
                },
                {
                    repository = OBSIDIAN,
                    summary = changes({
                        sent = 0,
                        unsent = { { path = "7.md", reason = "token" }, { path = "9.md", reason = "kept" } },
                        kept = {},
                    }),
                },
            },
            left = {},
        })

        assert.are.equal(
            table.concat({
                "artengin/work",
                "Downloaded: 0",
                "Moved: 0",
                "Deleted: 0",
                "Changed both here and on GitHub, not sent: 2",
                "1.md",
                "3.md",
                "Changed on GitHub too, your version is kept: 1",
                "8.md",
                "Not sent, GitHub has another note with this name, rename the note again: 1",
                "10.md",
                "Not sent, the token needs the Contents: Read and write permission: 2",
                "4.md",
                "5.md",
                "GitHub answered: No access",
                "Not sent, will be sent next time: 1",
                "2.md",
                "GitHub answered: 2.md does not match",
                "Changed on GitHub, coming back to the reader: 1",
                "6.md",
                "Deleted or renamed on GitHub, the name given on the reader is gone: 1",
                "11.md",
                "",
                "artengin/obsidian",
                "Downloaded: 0",
                "Moved: 0",
                "Deleted: 0",
                "Changed on GitHub too, your version is kept: 1",
                "9.md",
                "Not sent, sending needs a token with the Contents: Read and write permission: 1",
                "7.md",
            }, "\n"),
            text
        )
    end)

    it("shows every answer of GitHub once and on one line", function()
        local text = texts.run({
            results = {
                {
                    repository = WORK,
                    summary = changes({
                        unsent = {
                            { path = "1.md", reason = "refused", detail = "Rule violations found\n\n- Use a request" },
                            { path = "2.md", reason = "refused", detail = "HTTP 502" },
                            { path = "3.md", reason = "refused", detail = "HTTP 502" },
                            { path = "4.md", reason = "refused" },
                        },
                    }),
                },
            },
            left = {},
        })

        assert.are.equal(
            table.concat({
                "artengin/work",
                "Downloaded: 0",
                "Moved: 0",
                "Deleted: 0",
                "Not sent, will be sent next time: 4",
                "1.md",
                "2.md",
                "3.md",
                "4.md",
                "GitHub answered: Rule violations found - Use a request",
                "GitHub answered: HTTP 502",
            }, "\n"),
            text
        )
    end)

    it("tells how to start with a repository without files to download", function()
        assert.are.equal(
            "The repository has no files to download.\n"
                .. "Add a note to it on GitHub, then you can create notes on the reader.",
            texts.stop({ kind = "nothing" }, {}, WORK)
        )
    end)

    it("names the changes left on the reader after a stop", function()
        local left = { { path = "New.md", reason = "stopped" } }
        local text = texts.run({
            results = {
                { repository = WORK, summary = { anonymous = false, stop = { kind = "empty" }, unsent = left } },
                { repository = OBSIDIAN, summary = { anonymous = false, stop = { kind = "empty" } } },
            },
            left = {},
        })

        assert.are.equal(
            table.concat({
                "artengin/work",
                "The repository is empty.",
                "Add a note to it on GitHub, then you can create notes on the reader.",
                "Changes not synchronized yet: 1",
                "New.md",
                "",
                "artengin/obsidian",
                "The repository is empty.",
                "Add a note to it on GitHub, then you can create notes on the reader.",
            }, "\n"),
            text
        )
    end)
end)
