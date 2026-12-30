local ffi = require("ffi")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local sha2 = require("ffi/sha2")
local Utf8Proc = require("ffi/utf8proc")
local util = require("util")
require("ffi/posix_h")

ffi.cdef("void sync(void);")

local function writeFile(path, data)
    local file, err = io.open(path, "wb")
    local ok = file ~= nil
    if file then
        ok, err = file:write(data)
        if ok then
            ok, err = file:flush()
        end
        if ok then
            ok, err = ffiUtil.fsyncOpenedFile(file)
        end
        local closed, closeError = file:close()
        ok, err = ok and closed, err or closeError
    end
    return ok or nil, err
end

local function flush(path)
    local file, err = io.open(path, "rb")
    local ok = file ~= nil
    if file then
        ok, err = ffiUtil.fsyncOpenedFile(file)
        file:close()
    end
    return ok or nil, err
end

return {
    fs = {
        realpath = ffiUtil.realpath,
        dir = lfs.dir,
        mode = function(path)
            return lfs.symlinkattributes(path, "mode")
        end,
        open = io.open,
        readFile = function(path)
            return util.readFromFile(path, "rb")
        end,
        rename = os.rename,
        remove = os.remove,
        makePath = util.makePath,
        rmdir = lfs.rmdir,
        purgeDir = ffiUtil.purgeDir,
        size = function(path)
            return lfs.attributes(path, "size")
        end,
        flush = flush,
        flushDisk = function()
            ffi.C.sync()
        end,
        writeFile = writeFile,
    },
    metadata = {
        deleted = function(path)
            require("ui/widget/booklist").resetBookInfoCache(path)
            require("docsettings").updateLocation(path)
            require("readhistory"):fileDeleted(path)
            require("readcollection"):removeItem(path)
        end,
        moved = function(from, to)
            require("ui/widget/booklist").resetBookInfoCache(from)
            require("docsettings").updateLocation(from, to)
            require("readhistory"):updateItem(from, to)
            require("readcollection"):updateItem(from, to)
        end,
    },
    online = function()
        return require("ui/network/manager"):isConnected()
    end,
    unpacker = function()
        return require("ffi/archiver").Reader:new()
    end,
    sha1 = sha2.sha1,
    lower = Utf8Proc.lowercase_dumb,
    clock = function()
        local time = require("ui/time")
        return time.to_s(time.monotonic())
    end,
    today = function()
        return os.date("%Y-%m-%d")
    end,
    pid = function()
        return tonumber(ffi.C.getpid())
    end,
    github = {
        request = function(params)
            return require("ssl.https").request(params)
        end,
        decode = function(text)
            return require("rapidjson").decode(text)
        end,
        encode = function(value)
            return require("rapidjson").encode(value)
        end,
        null = function()
            return require("rapidjson").null
        end,
        base64 = function(text)
            return (require("mime").b64(text))
        end,
        setTimeout = function(block, total)
            require("socketutil"):set_timeout(block, total)
        end,
        resetTimeout = function()
            require("socketutil"):reset_timeout()
        end,
        open = io.open,
        date = os.date,
    },
}
