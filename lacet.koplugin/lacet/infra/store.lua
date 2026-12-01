-- JSON files under one root directory. A write never leaves a half-written file: it goes to
-- "<name>.tmp.<random>" first and is renamed over the old one, so a power cut keeps the old
-- version. The random part keeps two writers (the app and a job, a copy of it) apart.
local Err = require("lacet.core.err")
local Random = require("lacet.infra.random")

local Store = {}
Store.__index = Store

function Store.new(opts)
    return setmetatable({ root = opts.root, fs = opts.fs, json = opts.json }, Store)
end

local function safe(rel)
    if type(rel) ~= "string" or rel == "" or rel:sub(1, 1) == "/" then
        return false
    end
    for part in rel:gmatch("[^/]+") do
        if part == ".." then
            return false
        end
    end
    return true
end

function Store:path(rel)
    return self.root .. "/" .. rel
end

function Store:exists(rel)
    return safe(rel) and self.fs:exists(self:path(rel)) == true
end

function Store:read(rel)
    if not safe(rel) then
        return nil, Err.new("invalid", "path " .. tostring(rel))
    end
    local path = self:path(rel)
    if not self.fs:exists(path) then
        return nil, Err.new("not_found", rel)
    end
    local data, err = self.fs:read(path)
    if not data then
        return nil, Err.new("io", err)
    end
    return self.json:decode(data)
end

function Store:write(rel, value)
    if not safe(rel) then
        return nil, Err.new("invalid", "path " .. tostring(rel))
    end
    local data, jerr = self.json:encode(value)
    if not data then
        return nil, jerr
    end
    local path = self:path(rel)
    local dir = path:match("^(.*)/[^/]+$")
    local ok, err = self.fs:mkdir_p(dir)
    if not ok then
        return nil, Err.new("io", err or ("cannot create " .. dir))
    end
    local tmp = path
        .. ".tmp."
        .. Random.bytes(4):gsub(".", function(c)
            return string.format("%02x", c:byte())
        end)
    ok, err = self.fs:write(tmp, data)
    if ok then
        ok, err = self.fs:rename(tmp, path)
    end
    if not ok then
        self.fs:remove(tmp)
        return nil, Err.new("io", err)
    end
    return true
end

function Store:remove(rel)
    if not safe(rel) then
        return nil, Err.new("invalid", "path " .. tostring(rel))
    end
    local ok, err = self.fs:remove(self:path(rel))
    if not ok then
        return nil, Err.new("io", err)
    end
    return true
end

return Store
