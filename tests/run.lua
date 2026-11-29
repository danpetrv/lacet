-- Runs the specs: luajit tests/run.lua [filter]
-- The filter matches file names first, then full test names.
package.path = "pereplet.koplugin/?.lua;tests/?.lua;" .. package.path

local Runner = require("run_lib")
local filter = arg[1]

local files = {}
local p = io.popen("ls tests/unit/*_spec.lua tests/contract/*_spec.lua 2>/dev/null")
for line in p:lines() do
    files[#files + 1] = line
end
p:close()

local by_file = filter and {} or files
if filter then
    for _, f in ipairs(files) do
        if f:find(filter, 1, true) then
            by_file[#by_file + 1] = f
        end
    end
end
-- No file matched: the filter is a test name, so run every file and filter tests.
local runner = Runner.new({ filter = (filter and #by_file == 0) and filter or nil })
if #by_file == 0 then
    by_file = files
end

_G.describe = function(...)
    return runner:describe(...)
end
_G.it = function(...)
    return runner:it(...)
end
_G.before_each = function(...)
    return runner:before_each(...)
end
_G.expect = Runner.expect

for _, f in ipairs(by_file) do
    local chunk, err = loadfile(f)
    if not chunk then
        runner:fail(f, err)
    else
        runner:describe(f:match("([^/]+)_spec%.lua$") or f, chunk)
    end
end

local passed, failed = runner:result()
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
