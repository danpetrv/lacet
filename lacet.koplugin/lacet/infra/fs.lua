-- The few file operations the app needs, over io/os. Directory creation comes from
-- KOReader's lfs on the device; tests pass their own.
local Fs = {}
Fs.__index = Fs

local function lfs_mkdir()
    local lfs = require("libs/libkoreader-lfs")
    return function(path)
        -- Create each missing level; lfs.mkdir makes one at a time.
        local acc = path:sub(1, 1) == "/" and "" or "."
        for part in path:gmatch("[^/]+") do
            acc = acc .. "/" .. part
            if lfs.attributes(acc, "mode") ~= "directory" then
                local ok, err = lfs.mkdir(acc)
                if not ok and lfs.attributes(acc, "mode") ~= "directory" then
                    return nil, err
                end
            end
        end
        return true
    end
end

function Fs.new(opts)
    opts = opts or {}
    return setmetatable({ mkdir = opts.mkdir or lfs_mkdir() }, Fs)
end

function Fs:read(path)
    local f, err = io.open(path, "rb")
    if not f then
        return nil, err
    end
    local data = f:read("*a")
    f:close()
    return data
end

function Fs:write(path, data)
    local f, err = io.open(path, "wb")
    if not f then
        return nil, err
    end
    local ok, werr = f:write(data)
    local cok, cerr = f:close()
    if not ok or not cok then
        return nil, werr or cerr
    end
    return true
end

-- A file handle for writing as it goes (a big file never held in memory whole).
function Fs:open(path, mode)
    return io.open(path, mode)
end

function Fs:exists(path)
    local f = io.open(path, "rb")
    if f then
        f:close()
        return true
    end
    return false
end

function Fs:rename(from, to)
    local ok, err = os.rename(from, to)
    if not ok then
        return nil, err
    end
    return true
end

function Fs:remove(path)
    if not self:exists(path) then
        return true
    end
    local ok, err = os.remove(path)
    if not ok then
        return nil, err
    end
    return true
end

function Fs:mkdir_p(path)
    return self.mkdir(path)
end

return Fs
