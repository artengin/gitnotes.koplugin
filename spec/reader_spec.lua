local Reader = require("gitnotes/reader")

local function hash(text)
    local value = 5381
    for index = 1, #text do
        value = (value * 33 + text:byte(index)) % 4294967296
    end
    return string.format("%08x", value)
end

local function newFs()
    local fs = { files = {}, dirs = {}, links = {}, aliases = {}, failures = {}, reversed = false, warnings = {} }

    local function isDir(path)
        local found = fs.dirs[path] or false
        for name in pairs(fs.files) do
            found = found or name:sub(1, #path + 1) == path .. "/"
        end
        for name in pairs(fs.dirs) do
            found = found or name:sub(1, #path + 1) == path .. "/"
        end
        return found
    end

    function fs.realpath(path)
        local result = fs.aliases[path]
        if not result and (fs.files[path] or isDir(path)) then
            result = path
        end
        return result
    end

    function fs.mode(path)
        local result
        if fs.links[path] then
            result = "link"
        elseif fs.files[path] then
            result = "file"
        elseif isDir(path) then
            result = "directory"
        end
        return result
    end

    function fs.dir(link)
        local path = type(fs.links[link]) == "string" and fs.links[link] or link
        local seen, names = {}, { ".", ".." }
        local function collect(name)
            local child = name:sub(1, #path + 1) == path .. "/" and name:sub(#path + 2):match("^[^/]+")
            if child and not seen[child] then
                seen[child] = true
                table.insert(names, child)
            end
        end
        for name in pairs(fs.files) do
            collect(name)
        end
        for name in pairs(fs.dirs) do
            collect(name)
        end
        for name in pairs(fs.links) do
            collect(name)
        end
        table.sort(names, function(a, b)
            local result = a < b
            if fs.reversed then
                result = a > b
            end
            return result
        end)
        local index = 0
        return function()
            index = index + 1
            return names[index]
        end
    end

    function fs.open(path, mode)
        local handle, err
        if mode:find("w") then
            if fs.failures.open then
                err = path .. ": Read-only file system"
            else
                fs.files[path] = ""
                fs.writes = (fs.writes or 0) + 1
                handle = {
                    write = function(self, data)
                        local result, message = self, nil
                        if fs.failures.write then
                            result, message = nil, "No space left on device"
                        else
                            fs.files[path] = fs.files[path] .. data
                        end
                        return result, message
                    end,
                    close = function()
                        local result, message = true, nil
                        if fs.failures.close then
                            fs.files[path] = fs.files[path]:sub(1, 5)
                            result, message = nil, "No space left on device"
                        end
                        return result, message
                    end,
                }
            end
        elseif fs.files[path] then
            local content, at = fs.files[path], 1
            handle = {
                read = function(_, format)
                    local result
                    if format == "*a" then
                        result = content:sub(at)
                        at = #content + 1
                    elseif at <= #content then
                        local line, finish = content:match("^([^\n]*)\n?()", at)
                        result, at = line, finish
                    end
                    return result
                end,
                close = function()
                    return true
                end,
            }
        else
            err = path .. ": No such file or directory"
        end
        return handle, err
    end

    function fs.rename(from, to)
        local result, err = true, nil
        if fs.failures.rename then
            result, err = nil, "Permission denied"
        else
            fs.files[to] = fs.files[from]
            fs.files[from] = nil
        end
        return result, err
    end

    function fs.remove(path)
        fs.files[path] = nil
        return true
    end

    function fs.makePath(path)
        fs.dirs[path] = true
        return true
    end

    fs.notes = "/notes"
    fs.files["/plugin/gitnotes/prepare.lua"] = "return {}"
    fs.files["/plugin/gitnotes/vault.lua"] = "return {}"
    return fs
end

local function newReader(fs, options)
    local settings = {
        fs = {
            realpath = fs.realpath,
            dir = fs.dir,
            mode = fs.mode,
            open = fs.open,
            rename = fs.rename,
            remove = fs.remove,
            makePath = fs.makePath,
        },
        sha1 = hash,
        lower = string.lower,
        pid = function()
            return 42
        end,
        warn = function(...)
            table.insert(fs.warnings, table.concat({ ... }, " "))
        end,
        notesDir = function()
            return fs.notes
        end,
        cacheDir = "/data/cache/gitnotes",
        modules = "/plugin/gitnotes",
    }
    for key, value in pairs(options or {}) do
        settings[key] = value
    end
    return Reader.new(settings)
end

local function cacheFiles(fs)
    local list = {}
    for name in pairs(fs.files) do
        if name:find("^/data/cache/gitnotes/") then
            table.insert(list, name)
        end
    end
    table.sort(list)
    return list
end

describe("reader:locate", function()
    it("takes a markdown file in the notes folder in any letter case and gives its path from the folder", function()
        local fs = newFs()
        fs.files["/notes/Work/Plan.md"] = "# Plan"
        fs.files["/notes/README.MD"] = "# Readme"
        local reader = newReader(fs)

        assert.are.same(
            { file = "/notes/Work/Plan.md", notes = "/notes", relative = "Work/Plan.md" },
            reader:locate("/notes/Work/Plan.md")
        )
        assert.are.equal("README.MD", reader:locate("/notes/README.MD").relative)
    end)

    it("compares folders by their real paths", function()
        local fs = newFs()
        fs.files["/mnt/sd/notes/Plan.md"] = "# Plan"
        fs.aliases["/sdcard/notes"] = "/mnt/sd/notes"
        fs.aliases["/sdcard/notes/Plan.md"] = "/mnt/sd/notes/Plan.md"
        fs.notes = "/sdcard/notes"

        assert.are.same(
            { file = "/mnt/sd/notes/Plan.md", notes = "/mnt/sd/notes", relative = "Plan.md" },
            newReader(fs):locate("/sdcard/notes/Plan.md")
        )
    end)

    it("skips a folder that only starts with the name of the notes folder", function()
        local fs = newFs()
        fs.files["/notes/Plan.md"] = "# Plan"
        fs.files["/notes-old/x.md"] = "# Old"

        assert.is_nil(newReader(fs):locate("/notes-old/x.md"))
    end)

    it("skips other file types in the folder and markdown outside it", function()
        local fs = newFs()
        fs.files["/notes/Report.pdf"] = "%PDF"
        fs.files["/books/Plan.md"] = "# Plan"
        local reader = newReader(fs)

        assert.is_nil(reader:locate("/notes/Report.pdf"))
        assert.is_nil(reader:locate("/books/Plan.md"))
    end)

    it("takes nothing when the notes folder is missing or not set", function()
        local fs = newFs()
        fs.files["/books/Plan.md"] = "# Plan"
        fs.notes = "/missing"
        local reader = newReader(fs)

        assert.is_nil(reader:locate("/books/Plan.md"))
        fs.notes = nil
        assert.is_nil(reader:locate("/books/Plan.md"))
    end)

    it("skips the prepared copies even when the cache lies inside the notes folder", function()
        local fs = newFs()
        fs.notes = "/data"
        fs.files["/data/cache/gitnotes/Plan.md"] = "# Plan"
        fs.files["/data/Plan.md"] = "# Plan"
        local reader = newReader(fs)

        assert.is_nil(reader:locate("/data/cache/gitnotes/Plan.md"))
        assert.are.equal("Plan.md", reader:locate("/data/Plan.md").relative)
    end)

    it("reads the notes folder from the settings on every call", function()
        local fs = newFs()
        fs.files["/notes/Plan.md"] = "# Plan"
        fs.files["/other/Plan.md"] = "# Plan"
        local reader = newReader(fs)

        assert.is_nil(reader:locate("/other/Plan.md"))
        fs.notes = "/other"
        assert.are.equal("/other", reader:locate("/other/Plan.md").notes)
        assert.is_nil(reader:locate("/notes/Plan.md"))
    end)
end)

describe("reader.imagePrefix", function()
    it("leads from the folder of the copy to the notes folder", function()
        assert.are.equal(
            "../../../../../gitnotes/",
            Reader.imagePrefix("/mnt/ext1/applications/koreader/cache/gitnotes/Work/Plan.md", "/mnt/ext1/gitnotes")
        )
        assert.are.equal(
            "../../../../notes/",
            Reader.imagePrefix("/home/user/.config/koreader/cache/gitnotes/Plan.md", "/home/user/notes")
        )
    end)
end)

describe("reader:files", function()
    it("lists the downloaded file types sorted byte by byte for any order of the folder", function()
        local fs = newFs()
        fs.files["/notes/Work/Plan.md"] = ""
        fs.files["/notes/img/diagram.PNG"] = ""
        fs.files["/notes/Index.md"] = ""
        fs.files["/notes/Report.pdf"] = ""
        fs.files["/notes/script.py"] = ""
        fs.files["/notes/Thumbs.db"] = ""
        fs.files["/notes/Café.md"] = ""
        local expected = { "Café.md", "Index.md", "Report.pdf", "Work/Plan.md", "img/diagram.PNG" }

        assert.are.same(expected, newReader(fs):files("/notes"))
        fs.reversed = true
        assert.are.same(expected, newReader(fs):files("/notes"))
    end)

    it("skips KOReader sidecar folders, hidden entries and symbolic links", function()
        local fs = newFs()
        fs.files["/notes/Plan.md"] = ""
        fs.files["/notes/Plan.sdr/metadata.md.lua"] = ""
        fs.files["/notes/Plan.sdr/notes.md"] = ""
        fs.files["/notes/.obsidian/workspace.md"] = ""
        fs.files["/notes/.hidden.md"] = ""
        fs.links["/notes/loop"] = "/notes"
        fs.links["/notes/Alias.md"] = true

        assert.are.same({ "Alias.md", "Plan.md" }, newReader(fs):files("/notes"))
    end)

    it("skips names that are not UTF-8", function()
        local fs = newFs()
        fs.files["/notes/Plan.md"] = ""
        fs.files["/notes/\207\128.md"] = ""
        fs.files["/notes/caf\233.md"] = ""
        fs.files["/notes/\192\175.md"] = ""
        fs.files["/notes/\237\160\128.md"] = ""
        fs.files["/notes/\207/Plan.md"] = ""

        assert.are.same({ "Plan.md", "\207\128.md" }, newReader(fs):files("/notes"))
    end)
end)

local function vault()
    local fs = newFs()
    fs.files["/notes/Work/Plan.md"] = "# Plan\n\nSee [[Idea]].\n\n![[diagram.png]]\n"
    fs.files["/notes/Idea.md"] = "# Idea\n"
    fs.files["/notes/img/diagram.png"] = "PNG"
    return fs
end

local function firstLine(text)
    return text:match("^[^\n]*")
end

describe("reader:open", function()
    it("gives the prepared copy under the cache folder with the same path, name and extension", function()
        local fs = vault()

        assert.are.equal("/data/cache/gitnotes/Work/Plan.md", newReader(fs):open("/notes/Work/Plan.md"))
        local copy = fs.files["/data/cache/gitnotes/Work/Plan.md"]
        assert.matches("^<!%-%- gitnotes %x+ %-%->\n", copy)
        assert.truthy(copy:find("[Idea](<../Idea.md>)", 1, true))
        assert.truthy(copy:find('<img src="../../../../notes/img/diagram.png"/>', 1, true))
        assert.are.equal("PNG", fs.files["/notes/img/diagram.png"])
        assert.are.equal("# Plan\n\nSee [[Idea]].\n\n![[diagram.png]]\n", fs.files["/notes/Work/Plan.md"])
    end)

    it("gives any other file back untouched and writes nothing", function()
        local fs = vault()
        fs.files["/books/Plan.md"] = "# Plan"

        assert.are.equal("/books/Plan.md", newReader(fs):open("/books/Plan.md"))
        assert.are.same({}, cacheFiles(fs))
    end)
end)

describe("reader stamp", function()
    local function stampOf(fs, options)
        newReader(fs, options):open(fs.note or "/notes/Work/Plan.md")
        return firstLine(fs.files["/data/cache/gitnotes/Work/Plan.md"])
    end

    it("changes with the plugin modules", function()
        local before = stampOf(vault())
        local fs = vault()
        fs.files["/plugin/gitnotes/prepare.lua"] = "return { fixed = true }"

        assert.are_not.equal(before, stampOf(fs))
    end)

    it("keeps the modules it started with when their files change later", function()
        local fs = vault()
        local reader = newReader(fs)
        fs.files["/plugin/gitnotes/prepare.lua"] = "return { fixed = true }"
        reader:open("/notes/Work/Plan.md")

        assert.are.equal(stampOf(vault()), firstLine(fs.files["/data/cache/gitnotes/Work/Plan.md"]))
    end)

    it("changes with the bytes of the note", function()
        local before = stampOf(vault())
        local fs = vault()
        fs.files["/notes/Work/Plan.md"] = fs.files["/notes/Work/Plan.md"] .. " "

        assert.are_not.equal(before, stampOf(fs))
    end)

    it("changes with the list of files", function()
        local before = stampOf(vault())
        local fs = vault()
        fs.files["/notes/Other.pdf"] = "%PDF"

        assert.are_not.equal(before, stampOf(fs))
    end)

    it("changes with the address of the images when the notes folder moves", function()
        local before = stampOf(vault())
        local fs = newFs()
        for path, content in pairs(vault().files) do
            fs.files[path:gsub("^/notes/", "/sd/gitnotes/")] = content
        end
        fs.notes = "/sd/gitnotes"
        fs.note = "/sd/gitnotes/Work/Plan.md"

        assert.are_not.equal(before, stampOf(fs))
    end)

    it("keeps a copy with the same stamp and rebuilds an empty or foreign one", function()
        local fs = vault()
        local reader = newReader(fs)
        reader:open("/notes/Work/Plan.md")
        local stamp = firstLine(fs.files["/data/cache/gitnotes/Work/Plan.md"])
        fs.files["/data/cache/gitnotes/Work/Plan.md"] = stamp .. "\nkept\n"

        reader:open("/notes/Work/Plan.md")
        assert.are.equal(stamp .. "\nkept\n", fs.files["/data/cache/gitnotes/Work/Plan.md"])

        fs.files["/data/cache/gitnotes/Work/Plan.md"] = ""
        reader:open("/notes/Work/Plan.md")
        assert.are.equal(stamp, firstLine(fs.files["/data/cache/gitnotes/Work/Plan.md"]))

        fs.files["/data/cache/gitnotes/Work/Plan.md"] = "# Plan\nkept\n"
        reader:open("/notes/Work/Plan.md")
        assert.are.equal(stamp, firstLine(fs.files["/data/cache/gitnotes/Work/Plan.md"]))
    end)
end)

describe("reader copy", function()
    it("drops the UTF-8 byte order mark so the front matter is found", function()
        local plain, marked = vault(), vault()
        plain.files["/notes/Work/Plan.md"] = "---\ntags: [work]\n---\n# Plan\n"
        marked.files["/notes/Work/Plan.md"] = "\239\187\191---\ntags: [work]\n---\n# Plan\n"
        newReader(plain):open("/notes/Work/Plan.md")
        newReader(marked):open("/notes/Work/Plan.md")

        local function body(fs)
            return fs.files["/data/cache/gitnotes/Work/Plan.md"]:match("^[^\n]*\n(.*)$")
        end
        assert.are.equal(body(plain), body(marked))
        assert.falsy(body(marked):find("---", 1, true))
    end)

    it("has the same bytes for any order of the folder listing", function()
        local first, second = vault(), vault()
        first.files["/notes/Archive/Idea.md"] = "# Old idea\n"
        second.files["/notes/Archive/Idea.md"] = "# Old idea\n"
        second.reversed = true
        newReader(first):open("/notes/Work/Plan.md")
        newReader(second):open("/notes/Work/Plan.md")

        assert.are.equal(
            first.files["/data/cache/gitnotes/Work/Plan.md"],
            second.files["/data/cache/gitnotes/Work/Plan.md"]
        )
    end)
end)

describe("reader write", function()
    it("writes through a temporary file of its own in the cache folder and leaves none behind", function()
        local fs = vault()
        local renames = {}
        local rename = fs.rename
        fs.rename = function(from, to)
            table.insert(renames, { from, to })
            return rename(from, to)
        end

        newReader(fs):open("/notes/Work/Plan.md")
        assert.are.same({ { "/data/cache/gitnotes/42.tmp", "/data/cache/gitnotes/Work/Plan.md" } }, renames)
        assert.are.same({ "/data/cache/gitnotes/Work/Plan.md" }, cacheFiles(fs))
    end)

    for _, failure in ipairs({ "open", "write", "close", "rename" }) do
        it("opens the note itself, keeps the old copy and no temporary file when " .. failure .. " fails", function()
            local fs = vault()
            fs.files["/data/cache/gitnotes/Work/Plan.md"] = "old copy\n"
            fs.failures[failure] = true

            assert.are.equal("/notes/Work/Plan.md", newReader(fs):open("/notes/Work/Plan.md"))
            assert.are.same({ "/data/cache/gitnotes/Work/Plan.md" }, cacheFiles(fs))
            assert.are.equal("old copy\n", fs.files["/data/cache/gitnotes/Work/Plan.md"])
            assert.are.equal(1, #fs.warnings)
        end)
    end

    it("opens the note itself with nothing written when there was no copy and close fails", function()
        local fs = vault()
        fs.failures.close = true

        assert.are.equal("/notes/Work/Plan.md", newReader(fs):open("/notes/Work/Plan.md"))
        assert.are.same({}, cacheFiles(fs))
    end)

    it("opens the note itself when the notes folder cannot be listed", function()
        local fs = vault()
        local dir = fs.dir
        fs.dir = function(path)
            assert(path ~= "/notes", "cannot open " .. path)
            return dir(path)
        end

        assert.are.equal("/notes/Work/Plan.md", newReader(fs):open("/notes/Work/Plan.md"))
        assert.are.equal(1, #fs.warnings)
    end)

    it("opens the file itself when the notes folder setting is broken", function()
        local fs = vault()
        fs.notes = {}

        assert.are.equal("/notes/Work/Plan.md", newReader(fs):open("/notes/Work/Plan.md"))
        assert.are.equal(1, #fs.warnings)
    end)

    it("opens the note itself when the plugin modules cannot be read", function()
        local fs = vault()
        local dir = fs.dir
        fs.dir = function(path)
            assert(path ~= "/plugin/gitnotes", "cannot open " .. path)
            return dir(path)
        end
        local reader = newReader(fs)

        assert.are.equal("/notes/Work/Plan.md", reader:open("/notes/Work/Plan.md"))
        assert.are.same({}, cacheFiles(fs))
        assert.are.equal(1, #fs.warnings)
        assert.truthy(fs.warnings[1]:find("cannot open /plugin/gitnotes", 1, true))
    end)

    it("opens the note itself when preparing it fails", function()
        local fs = vault()
        local reader = newReader(fs, { lower = error })

        assert.are.equal("/notes/Work/Plan.md", reader:open("/notes/Work/Plan.md"))
        assert.are.same({}, cacheFiles(fs))
        assert.are.equal(1, #fs.warnings)
    end)
end)

describe("reader.wrapLoad", function()
    local calls, chosen, failing

    local function load(document, full)
        table.insert(calls, { file = document.file, full = full })
        if failing then
            error("engine failed", 0)
        end
        return true
    end

    local function choose(file)
        table.insert(chosen, file)
        local copies = { ["/notes/Plan.md"] = "/data/cache/gitnotes/Plan.md" }
        return copies[file] or file
    end

    before_each(function()
        calls, chosen, failing = {}, {}, false
    end)

    it("loads the note itself for metadata and never prepares a copy on that document later", function()
        local document = { file = "/notes/Plan.md", loadDocument = Reader.wrapLoad(load, choose) }

        assert.is_true(document:loadDocument(false))
        assert.is_true(document:loadDocument())
        assert.are.same({ { file = "/notes/Plan.md", full = false }, { file = "/notes/Plan.md" } }, calls)
        assert.are.same({}, chosen)
    end)

    it("loads the copy on the first full load and gives the original path back", function()
        local document = { file = "/notes/Plan.md", loadDocument = Reader.wrapLoad(load, choose) }

        assert.is_true(document:loadDocument(true))
        assert.are.equal("/notes/Plan.md", document.file)
        assert.is_true(document:loadDocument())
        assert.are.same({ { file = "/data/cache/gitnotes/Plan.md", full = true }, { file = "/notes/Plan.md" } }, calls)
        assert.are.same({ "/notes/Plan.md" }, chosen)
    end)

    it("gives the original path back when the engine fails", function()
        local document = { file = "/notes/Plan.md", loadDocument = Reader.wrapLoad(load, choose) }
        failing = true

        assert.has_error(function()
            document:loadDocument()
        end, "engine failed")
        assert.are.equal("/notes/Plan.md", document.file)
    end)

    it("passes any other document to the original loader with the same argument", function()
        local first = { file = "/books/Book.epub", loadDocument = Reader.wrapLoad(load, choose) }
        local second = { file = "/books/Book.epub", loadDocument = first.loadDocument }

        first:loadDocument(true)
        second:loadDocument()
        assert.are.same({ { file = "/books/Book.epub", full = true }, { file = "/books/Book.epub" } }, calls)
    end)
end)

describe("reader:styleNotes", function()
    local function tweak(css)
        return {
            getCssText = function()
                return css
            end,
        }
    end

    it("adds the notes style to the style tweaks of a note", function()
        local fs = vault()
        local styletweak = tweak("p { color: black; }")
        newReader(fs):styleNotes(styletweak, "/notes/Work/Plan.md", "td { border: 1px solid black; }")

        assert.are.equal("p { color: black; }\ntd { border: 1px solid black; }", styletweak:getCssText())
    end)

    it("gives only the notes style when the style tweaks are turned off", function()
        local fs = vault()
        local styletweak = tweak(nil)
        newReader(fs):styleNotes(styletweak, "/notes/Work/Plan.md", "td { border: 1px solid black; }")

        assert.are.equal("td { border: 1px solid black; }", styletweak:getCssText())
    end)

    it("leaves other documents and a missing style tweak module alone", function()
        local fs = vault()
        fs.files["/notes/Book.epub"] = "PK"
        local styletweak = tweak("p { color: black; }")
        local reader = newReader(fs)
        reader:styleNotes(styletweak, "/notes/Book.epub", "td { border: 1px solid black; }")
        reader:styleNotes(nil, "/notes/Work/Plan.md", "td { border: 1px solid black; }")

        assert.are.equal("p { color: black; }", styletweak:getCssText())
    end)

    it("leaves the style alone and logs the error when the notes folder setting is broken", function()
        local fs = vault()
        fs.notes = {}
        local styletweak = tweak("p { color: black; }")
        newReader(fs):styleNotes(styletweak, "/notes/Work/Plan.md", "td { border: 1px solid black; }")

        assert.are.equal("p { color: black; }", styletweak:getCssText())
        assert.are.equal(1, #fs.warnings)
    end)
end)
