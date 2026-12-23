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
