-- What each book service needs to stay signed in: one file per service,
-- <data>/lacet/accounts/<service>.json, so two jobs writing at once (Yandex renews its token while
-- LitRes signs in again) never lose each other's write. A file is read on every get: a background
-- job may refresh a token while the app runs. Writes are atomic (Store). On the Kindle's FAT32
-- nothing protects the files; the README says so.
--
-- Versions before 0.10.0 kept all services in accounts.json. It is read for a service that has no
-- file of its own yet, and goes once this version has shown it works (finish_migration, on
-- "healthy"): an update rolled back before that finds it as it was.
local Credentials = {}
Credentials.__index = Credentials

local OLD = "accounts.json"

-- What a sign-out leaves: the old file must not bring the service back.
local SIGNED_OUT = { signed_out = true }

local function file(provider)
    return "accounts/" .. provider .. ".json"
end

function Credentials.new(deps)
    return setmetatable({ store = deps.store }, Credentials)
end

local function old_entry(self, provider)
    local old = self.store:read(OLD)
    return type(old) == "table" and old[provider] or nil
end

function Credentials:get(provider)
    local v = self.store:read(file(provider))
    if v == nil and not self.store:exists(file(provider)) then
        v = old_entry(self, provider)
    end
    if type(v) ~= "table" or v.signed_out then
        return nil
    end
    return v
end

function Credentials:set(provider, value)
    return self.store:write(file(provider), value == nil and SIGNED_OUT or value)
end

function Credentials:clear(provider)
    return self:set(provider, nil)
end

-- Moves what is only in accounts.json into the services' files, then removes it. Safe to run
-- again after a power cut. true, or nil, err (the old file stays).
function Credentials:finish_migration()
    if not self.store:exists(OLD) then
        return true
    end
    local old = self.store:read(OLD)
    for provider, value in pairs(type(old) == "table" and old or {}) do
        if type(value) == "table" and not self.store:exists(file(provider)) then
            local ok, err = self.store:write(file(provider), value)
            if not ok then
                return nil, err
            end
        end
    end
    return self.store:remove(OLD)
end

return Credentials
