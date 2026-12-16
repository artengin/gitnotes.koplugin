local ffi = require("ffi")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local sha2 = require("ffi/sha2")
local Utf8Proc = require("ffi/utf8proc")
local util = require("util")
require("ffi/posix_h")

return {
    fs = {
        realpath = ffiUtil.realpath,
        dir = lfs.dir,
        mode = function(path)
            return lfs.symlinkattributes(path, "mode")
        end,
        open = io.open,
        rename = os.rename,
        remove = os.remove,
        makePath = util.makePath,
    },
    sha1 = sha2.sha1,
    lower = Utf8Proc.lowercase_dumb,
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
