-- The recorded-style answers of the services, shared with the mock server.
local Tmp = require("support.tmp")

local M = {}

function M.read(name)
    return assert(Tmp.read("tests/mock/fixtures/" .. name), "no fixture " .. name)
end

return M
