-- The book services the app knows, in the order they were registered. Only the signed-in
-- ones take part in the library, search and showcases.
local Provider = require("pereplet.core.provider")

local Providers = {}
Providers.__index = Providers

function Providers.new()
    return setmetatable({ list = {}, by_id = {} }, Providers)
end

function Providers:register(p)
    local ok, missing = Provider.check(p)
    if not ok then
        error("provider " .. tostring(p and p.id) .. " lacks " .. table.concat(missing, ", "), 2)
    end
    if self.by_id[p.id] then
        error("provider " .. p.id .. " is already registered", 2)
    end
    self.list[#self.list + 1] = p
    self.by_id[p.id] = p
end

function Providers:get(id)
    return self.by_id[id]
end

function Providers:all()
    local out = {}
    for i, p in ipairs(self.list) do
        out[i] = p
    end
    return out
end

function Providers:connected()
    local out = {}
    for _, p in ipairs(self.list) do
        if p.account():state() == "signed_in" then
            out[#out + 1] = p
        end
    end
    return out
end

return Providers
