-- What each book service needs to stay signed in, in <data>/pereplet/accounts.json. The file
-- is read on every get: a background job may refresh a token while the app runs. Writes are
-- atomic (Store). On the Kindle's FAT32 nothing protects the file; the README says so.
local Credentials = {}
Credentials.__index = Credentials

local FILE = "accounts.json"

function Credentials.new(deps)
    return setmetatable({ store = deps.store }, Credentials)
end

-- The whole file, or an empty table if it is missing or damaged.
function Credentials:all()
    local t = self.store:read(FILE)
    if type(t) ~= "table" then
        return {}
    end
    return t
end

function Credentials:get(provider)
    local v = self:all()[provider]
    if type(v) ~= "table" then
        return nil
    end
    return v
end

function Credentials:set(provider, value)
    local t = self:all()
    t[provider] = value
    return self.store:write(FILE, t)
end

function Credentials:clear(provider)
    return self:set(provider, nil)
end

return Credentials
