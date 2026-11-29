-- HTTP with the app's rules on top of a transport: https only, redirects only to https and
-- at most five (a redirect to another host goes without the request's credentials), a cap on
-- the body size, timeouts always set. Statuses are answers, not
-- errors: the caller decides what a 404 means. Only a failed connection is an Err here.
local Err = require("pereplet.core.err")

local Http = {}
Http.__index = Http

local MAX_REDIRECTS = 5
local REDIRECT = { [301] = true, [302] = true, [303] = true, [307] = true, [308] = true }

-- opts: transport, user_agent, max_bytes (50 MB), timeout {block, total}, allow_local,
-- hosts (optional: the only hosts to talk to, "example.com" or "*.example.com").
function Http.new(opts)
    return setmetatable({
        transport = opts.transport,
        user_agent = opts.user_agent or "Pereplet",
        max_bytes = opts.max_bytes or 50 * 1024 * 1024,
        timeout = opts.timeout or { block = 10, total = 30 },
        allow_local = opts.allow_local == true,
        hosts = opts.hosts,
    }, Http)
end

local function host_listed(hosts, host)
    for _, pattern in ipairs(hosts) do
        local suffix = pattern:match("^%*%.(.+)$")
        if host == pattern or (suffix and host:sub(-#suffix - 1) == "." .. suffix) then
            return true
        end
    end
    return false
end

function Http:allowed(url)
    if type(url) ~= "string" then
        return false
    end
    local host = url:match("^https://([^/:?#]+)")
    if host then
        return not self.hosts or host_listed(self.hosts, host:lower())
    end
    return self.allow_local and url:match("^http://127%.0%.0%.1[:/]") ~= nil
end

local function resolve(base, location)
    if location:match("^%a[%w+.-]*://") then
        return location
    end
    local origin = base:match("^(%a[%w+.-]*://[^/]+)")
    if location:sub(1, 1) == "/" then
        return origin .. location
    end
    local dir = base:match("^(.*/)") or (origin .. "/")
    return dir .. location
end

-- What signs a request in: it stays with the host it was meant for.
local CREDENTIALS = { ["auth-token"] = true, authorization = true, cookie = true, ["session-id"] = true }

local function host_of(url)
    return (url:match("^%a[%w+.-]*://([^/?#]+)") or ""):lower()
end

local function lower_keys(t)
    local out = {}
    for k, v in pairs(t or {}) do
        out[tostring(k):lower()] = v
    end
    return out
end

-- req: method, url, headers, body, max_bytes, timeout.
function Http:request(req)
    local url = req.url
    if not self:allowed(url) then
        return nil, Err.new("invalid", "not an allowed https address: " .. tostring(url))
    end
    local method = req.method or "GET"
    local body = req.body
    local headers = lower_keys(req.headers)
    headers["user-agent"] = headers["user-agent"] or self.user_agent
    local max_bytes = req.max_bytes or self.max_bytes

    for _ = 0, MAX_REDIRECTS do
        local status, res_headers, res_body = self.transport({
            method = method,
            url = url,
            headers = headers,
            body = body,
            max_bytes = max_bytes,
            timeout = req.timeout or self.timeout,
        })
        if not status then
            if res_headers == "too large" then
                return nil, Err.new("server", "too large")
            end
            return nil, Err.new("network", res_headers)
        end
        res_headers = lower_keys(res_headers)
        res_body = res_body or ""
        if #res_body > max_bytes then
            return nil, Err.new("server", "too large")
        end
        local location = res_headers["location"]
        if not (REDIRECT[status] and location) then
            return { status = status, headers = res_headers, body = res_body }
        end
        local next_url = resolve(url, location)
        if not self:allowed(next_url) then
            return nil, Err.new("invalid", "redirect to an address not allowed: " .. next_url)
        end
        if host_of(next_url) ~= host_of(url) then
            local kept = {}
            for k, v in pairs(headers) do
                if not CREDENTIALS[k] then
                    kept[k] = v
                end
            end
            headers = kept
        end
        url = next_url
        if status == 303 then
            method, body = "GET", nil
        end
    end
    return nil, Err.new("server", "too many redirects")
end

return Http
