local MODULES = { "ffi/util", "libs/libkoreader-lfs", "ffi/sha2", "ffi/utf8proc", "util", "ffi/posix_h" }

describe("system fs", function()
    local fs

    before_each(function()
        for _, name in ipairs(MODULES) do
            package.loaded[name] = {}
        end
        package.loaded["ffi/util"].fsyncOpenedFile = function(file)
            file:flush()
            return true
        end
        package.loaded["gitnotes/system"] = nil
        fs = require("gitnotes/system").fs
    end)

    after_each(function()
        for _, name in ipairs(MODULES) do
            package.loaded[name] = nil
        end
        package.loaded["gitnotes/system"] = nil
    end)

    it("reports a write that failed only when the buffer went to the disk", function()
        local open = stub(io, "open")
        open.returns({
            write = function(file)
                return file
            end,
            flush = function()
                return nil, "No space left on device"
            end,
            close = function()
                return true
            end,
        })

        local ok, err = fs.writeFile("/notes/A.md", "text")
        open:revert()

        assert.are.same({ nil, "No space left on device" }, { ok, err })
    end)

    it("reads a file as bytes and hands over the text or the error", function()
        local asked = {}
        package.loaded["util"].readFromFile = function(path, mode)
            table.insert(asked, { path, mode })
            local text, err = nil, "No such file or directory"
            if path == "/notes/A.md" then
                text, err = "text", nil
            end
            return text, err
        end

        assert.are.same({ "text" }, { fs.readFile("/notes/A.md") })
        assert.are.same({ nil, "No such file or directory" }, { fs.readFile("/notes/B.md") })
        assert.are.same({ { "/notes/A.md", "rb" }, { "/notes/B.md", "rb" } }, asked)
    end)

    it("writes the whole text", function()
        local path = os.tmpname()
        local ok, err = fs.writeFile(path, "text")
        local file = io.open(path, "rb")
        local text = file:read("*a")
        file:close()
        os.remove(path)

        assert.are.same({ true }, { ok, err })
        assert.are.equal("text", text)
    end)
end)

describe("system metadata", function()
    local STUBS = { "ui/widget/booklist", "docsettings", "readhistory", "readcollection" }

    after_each(function()
        for _, names in ipairs({ MODULES, STUBS, { "gitnotes/system" } }) do
            for _, name in ipairs(names) do
                package.loaded[name] = nil
            end
        end
    end)

    it("forgets a deleted note everywhere KOReader remembers it", function()
        local forgotten = {}
        local function forget(place)
            return function(...)
                forgotten[place] = select(select("#", ...), ...)
            end
        end
        for _, name in ipairs(MODULES) do
            package.loaded[name] = {}
        end
        package.loaded["gitnotes/system"] = nil
        package.loaded["ui/widget/booklist"] = { resetBookInfoCache = forget("list") }
        package.loaded["docsettings"] = { updateLocation = forget("sidecar") }
        package.loaded["readhistory"] = { fileDeleted = forget("history") }
        package.loaded["readcollection"] = { removeItem = forget("collections") }

        require("gitnotes/system").metadata.deleted("/notes/A.md")

        assert.are.same({
            list = "/notes/A.md",
            sidecar = "/notes/A.md",
            history = "/notes/A.md",
            collections = "/notes/A.md",
        }, forgotten)
    end)

    it("carries what KOReader remembers about a note over to its new name", function()
        local carried = {}
        local function carry(place)
            return function(...)
                carried[place] = { select(select("#", ...) > 2 and 2 or 1, ...) }
            end
        end
        for _, name in ipairs(MODULES) do
            package.loaded[name] = {}
        end
        package.loaded["gitnotes/system"] = nil
        package.loaded["ui/widget/booklist"] = { resetBookInfoCache = carry("list") }
        package.loaded["docsettings"] = { updateLocation = carry("sidecar") }
        package.loaded["readhistory"] = { updateItem = carry("history") }
        package.loaded["readcollection"] = { updateItem = carry("collections") }

        require("gitnotes/system").metadata.moved("/notes/A.md", "/notes/B.md")

        assert.are.same({
            list = { "/notes/A.md" },
            sidecar = { "/notes/A.md", "/notes/B.md" },
            history = { "/notes/A.md", "/notes/B.md" },
            collections = { "/notes/A.md", "/notes/B.md" },
        }, carried)
    end)
end)
