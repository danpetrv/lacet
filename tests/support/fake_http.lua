-- An Http stand-in: answers by "METHOD url" (or by url alone) from a table and records the
-- requests. A route is { status, body, headers }, a list of those (one per call, the last
-- repeats), or a function(req) -> res | nil, Err.
local Err = require("pereplet.core.err")

local FakeHttp = {}
FakeHttp.__index = FakeHttp

function FakeHttp.new(routes)
    return setmetatable({ routes = routes or {}, calls = {}, hits = {} }, FakeHttp)
end

local function lower_keys(t)
    local out = {}
    for k, v in pairs(t or {}) do
        out[k:lower()] = v
    end
    return out
end

function FakeHttp:request(req)
    req.method = req.method or "GET"
    req.headers = lower_keys(req.headers)
    self.calls[#self.calls + 1] = req
    local key = req.method .. " " .. req.url
    local r = self.routes[key]
    if r == nil then
        key = req.url
        r = self.routes[key]
    end
    if r == nil then
        return nil, Err.new("network", "no route " .. req.method .. " " .. req.url)
    end
    if type(r) == "function" then
        return r(req)
    end
    if type(r[1]) == "table" then
        local n = (self.hits[key] or 0) + 1
        self.hits[key] = n
        r = r[math.min(n, #r)]
    end
    return { status = r[1], body = r[2] or "", headers = r[3] or {} }
end

function FakeHttp:last()
    return self.calls[#self.calls]
end

-- The form fields of a request body, decoded: { name = value }.
function FakeHttp.fields(body)
    local out = {}
    for pair in (body or ""):gmatch("[^&]+") do
        local k, v = pair:match("^([^=]*)=(.*)$")
        local dec = function(s)
            return (
                s:gsub("%%(%x%x)", function(h)
                    return string.char(tonumber(h, 16))
                end)
            )
        end
        out[dec(k)] = dec(v)
    end
    return out
end

return FakeHttp
