-- Signing in to a service and out of it. The code goes to the service in a job (the network
-- never holds the screen); after it the library is fetched at once. Announces
-- account_changed(provider_id).
local Err = require("pereplet.core.err")

local Accounts = {}
Accounts.__index = Accounts

-- deps: app (providers, jobs, events, library).
function Accounts.new(deps)
    return setmetatable({ app = deps.app }, Accounts)
end

function Accounts:provider(id)
    local p = self.app.providers:get(id)
    if not p then
        return nil, Err.new("invalid", "no service " .. tostring(id))
    end
    return p
end

-- The link to show as a QR code. It remembers its PKCE verifier, so the job that sends the
-- code (a copy of this process) has it.
function Accounts:signin_url(id)
    local p, err = self:provider(id)
    if not p then
        return nil, err
    end
    return p.account():signin_url()
end

-- cb(true) or cb(nil, Err), on the UI loop.
function Accounts:finish(id, code, cb)
    return self:signin_job(id, cb, function(p)
        return p.account():finish_signin(code)
    end)
end

-- A service that signs in by email and password (LitRes); cb as for finish.
function Accounts:sign_in(id, email, password, cb)
    return self:signin_job(id, cb, function(p)
        return p.account():sign_in(email, password)
    end)
end

function Accounts:signin_job(id, cb, work)
    local p, err = self:provider(id)
    if not p then
        return cb(nil, err)
    end
    self.app.jobs:submit({
        name = "signin." .. id,
        timeout = 60,
        fn = function()
            return work(p)
        end,
        on_done = function(ok, ferr)
            if not ok then
                return cb(nil, ferr or Err.new("server", "sign-in failed"))
            end
            self.app.events:emit("account_changed", id)
            if self.app.library then
                self.app.library:refresh({ force = true })
            end
            cb(true)
        end,
    })
end

function Accounts:sign_out(id)
    if self.app.library then
        self.app.library:sign_out(id)
    else
        local p = self.app.providers:get(id)
        if p then
            p.account():sign_out()
        end
    end
    self.app.events:emit("account_changed", id)
end

return Accounts
