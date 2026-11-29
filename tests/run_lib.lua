-- A small test runner: describe / it / before_each / expect.
-- No dependencies beyond Lua 5.1, so it runs on a bare LuaJIT and in CI.
local Runner = {}
Runner.__index = Runner

function Runner.new(opts)
    opts = opts or {}
    return setmetatable(
        { quiet = opts.quiet, filter = opts.filter, passed = 0, failed = 0, stack = {}, failures = {} },
        Runner
    )
end

local function show(v)
    if type(v) == "string" then
        return string.format("%q", v)
    end
    return tostring(v)
end

-- Returns nil when equal, else the path of the first difference.
local function diff(a, b, path)
    if type(a) ~= "table" or type(b) ~= "table" then
        if a == b then
            return nil
        end
        return path ~= "" and path or "value", a, b
    end
    for k, v in pairs(a) do
        local p, x, y = diff(v, b[k], path == "" and tostring(k) or path .. "." .. tostring(k))
        if p then
            return p, x, y
        end
    end
    for k, v in pairs(b) do
        if a[k] == nil then
            return path == "" and tostring(k) or path .. "." .. tostring(k), nil, v
        end
    end
    return nil
end

local Expect = {}
Expect.__index = Expect

function Expect:to_be(x)
    if self.v ~= x then
        error(string.format("expected %s, got %s", show(x), show(self.v)), 2)
    end
end

function Expect:to_equal(x)
    local path, a, b = diff(self.v, x, "")
    if path then
        error(string.format("tables differ at %s: got %s, expected %s", path, show(a), show(b)), 2)
    end
end

function Expect:to_be_nil()
    if self.v ~= nil then
        error("expected nil, got " .. show(self.v), 2)
    end
end

function Expect:to_be_truthy()
    if not self.v then
        error("expected a truthy value, got " .. show(self.v), 2)
    end
end

function Expect:to_fail(pattern)
    local ok, err = pcall(self.v)
    if ok then
        error("expected the function to fail, but it did not fail", 2)
    end
    if pattern and not tostring(err):find(pattern) then
        error(string.format("failed with %s, which does not match %s", show(tostring(err)), show(pattern)), 2)
    end
end

function Runner.expect(v)
    return setmetatable({ v = v }, Expect)
end

function Runner:describe(name, fn)
    table.insert(self.stack, { name = name, before = {} })
    local ok, err = pcall(fn)
    if not ok then
        self:fail(name .. " (block)", err)
    end
    table.remove(self.stack)
end

function Runner:before_each(fn)
    table.insert(self.stack[#self.stack].before, fn)
end

function Runner:fullname(name)
    local parts = {}
    for _, b in ipairs(self.stack) do
        parts[#parts + 1] = b.name
    end
    parts[#parts + 1] = name
    return table.concat(parts, " › ")
end

function Runner:fail(name, err)
    self.failed = self.failed + 1
    self.failures[#self.failures + 1] = { name = name, err = err }
    if not self.quiet then
        io.write("FAIL ", name, "\n     ", tostring(err), "\n")
    end
end

function Runner:it(name, fn)
    local full = self:fullname(name)
    if self.filter and not full:find(self.filter, 1, true) then
        return
    end
    local ok, err = xpcall(function()
        for _, b in ipairs(self.stack) do
            for _, f in ipairs(b.before) do
                f()
            end
        end
        fn()
    end, debug.traceback)
    if ok then
        self.passed = self.passed + 1
        if not self.quiet then
            io.write("ok   ", full, "\n")
        end
    else
        self:fail(full, err)
    end
end

function Runner:result()
    return self.passed, self.failed
end

return Runner
