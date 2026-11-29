-- Temporary directories and a file system for tests, over plain io/os.
local Fs = require("pereplet.infra.fs")

local M = {}

function M.dir()
    local path = os.tmpname()
    os.remove(path)
    assert(os.execute("mkdir -p '" .. path .. "'") == 0)
    return path
end

function M.fs()
    return Fs.new({
        mkdir = function(path)
            return os.execute("mkdir -p '" .. path .. "' 2>/dev/null") == 0
        end,
    })
end

function M.read(path)
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local s = f:read("*a")
    f:close()
    return s
end

function M.write(path, data)
    local f = assert(io.open(path, "wb"))
    f:write(data)
    f:close()
end

return M
