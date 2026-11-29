-- luajit seed.lua NEW OLD CURRENT
-- Carries the changes between two versions of our KOReader settings seed (OLD -> NEW) into
-- the user's settings (CURRENT). A key the seed did not change keeps the user's value; a key
-- the seed dropped goes only if the user had not changed it. Unreadable CURRENT is left as it
-- is (exit 2): better our defaults missing than the user's settings lost.
local new_path, old_path, current_path = arg[1], arg[2], arg[3]

local function load(path)
    local f = io.open(path, "r")
    if not f then
        return nil, "missing"
    end
    f:close()
    local ok, t = pcall(dofile, path)
    if not ok or type(t) ~= "table" then
        return nil, "unreadable"
    end
    return t
end

local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then
        return a == b
    end
    for k, v in pairs(a) do
        if not same(v, b[k]) then
            return false
        end
    end
    for k in pairs(b) do
        if a[k] == nil then
            return false
        end
    end
    return true
end

local function copy(v)
    if type(v) ~= "table" then
        return v
    end
    local t = {}
    for k, x in pairs(v) do
        t[k] = copy(x)
    end
    return t
end

local function merge(new, old, cur)
    for k, v in pairs(new) do
        local o, c = old[k], cur[k]
        if not same(v, o) then
            if type(v) == "table" and type(o) == "table" and type(c) == "table" then
                merge(v, o, c)
            else
                cur[k] = copy(v)
            end
        end
    end
    for k, o in pairs(old) do
        if new[k] == nil and same(cur[k], o) then
            cur[k] = nil
        end
    end
end

local function serialize(v, indent, out)
    if type(v) == "table" then
        local keys = {}
        for k in pairs(v) do
            keys[#keys + 1] = k
        end
        table.sort(keys, function(a, b)
            return tostring(a) < tostring(b)
        end)
        out[#out + 1] = "{\n"
        for _, k in ipairs(keys) do
            local key = type(k) == "number" and ("[" .. k .. "]") or string.format("[%q]", k)
            out[#out + 1] = indent .. "    " .. key .. " = "
            serialize(v[k], indent .. "    ", out)
            out[#out + 1] = ",\n"
        end
        out[#out + 1] = indent .. "}"
    elseif type(v) == "string" then
        out[#out + 1] = string.format("%q", v)
    else
        out[#out + 1] = tostring(v)
    end
end

local new = load(new_path)
if not new then
    io.stderr:write("seed: cannot read " .. tostring(new_path) .. "\n")
    os.exit(1)
end
local old = load(old_path) or {}
local current, why = load(current_path)
if not current then
    if why == "unreadable" then
        io.stderr:write("seed: " .. current_path .. " is unreadable, left as it is\n")
        os.exit(2)
    end
    current = {}
end

merge(new, old, current)

local out = { "-- KOReader settings; seeded by «Переплёт».\nreturn " }
serialize(current, "", out)
out[#out + 1] = "\n"
local tmp = current_path .. ".new"
local f = assert(io.open(tmp, "w"))
f:write(table.concat(out))
f:close()
assert(os.rename(tmp, current_path))
