-- Signing in to Yandex: OAuth with PKCE and no client secret. The Kindle shows the sign-in
-- link as a QR code; the person signs in on the phone, and Yandex shows a code on its own page
-- (verification_code), which they type on the Kindle. The refresh token keeps the session.
local Err = require("pereplet.core.err")
local Url = require("pereplet.core.url")

local Oauth = {}
Oauth.__index = Oauth

local REDIRECT = "https://oauth.yandex.ru/verification_code"

-- deps: http, json, client_id (nil in a build without one), pkce = fn() -> {verifier, challenge},
-- base (https://oauth.yandex.ru).
function Oauth.new(deps)
    return setmetatable({
        http = deps.http,
        json = deps.json,
        client_id = deps.client_id,
        pkce = deps.pkce,
        base = deps.base or "https://oauth.yandex.ru",
        verifier = nil,
    }, Oauth)
end

-- A new link each time; the verifier for the code that comes back is kept here.
function Oauth:authorize_url()
    if not self.client_id then
        return nil, Err.new("invalid", "this build has no Yandex client id")
    end
    local p = self.pkce()
    self.verifier = p.verifier
    return self.base
        .. "/authorize?"
        .. Url.form({
            { "response_type", "code" },
            { "client_id", self.client_id },
            { "redirect_uri", REDIRECT },
            { "code_challenge", p.challenge },
            { "code_challenge_method", "S256" },
        })
end

-- Posts to /token; on 200 the tokens in our own shape { access, refresh }.
function Oauth:token(fields, refused)
    local res, err = self.http:request({
        method = "POST",
        url = self.base .. "/token",
        headers = { ["Content-Type"] = "application/x-www-form-urlencoded" },
        body = Url.form(fields),
    })
    if not res then
        return nil, err
    end
    -- Only these say "this code / this refresh token is no good". A 403 (a firewall) or a 429
    -- (throttling) is about the moment, and must not end a session.
    if res.status == 400 or res.status == 401 then
        return nil, Err.new("auth", refused)
    end
    if res.status == 429 then
        return nil, Err.new("rate_limit", "token: HTTP 429")
    end
    if res.status ~= 200 then
        return nil, Err.new("server", "token: HTTP " .. res.status)
    end
    local t = self.json:decode(res.body)
    if type(t) ~= "table" or type(t.access_token) ~= "string" or t.access_token == "" then
        return nil, Err.new("server", "token: no access_token")
    end
    return { access = t.access_token, refresh = type(t.refresh_token) == "string" and t.refresh_token or nil }
end

-- code: as typed; spaces are dropped and letters lowered.
function Oauth:exchange(code)
    if not self.verifier or not self.client_id then
        return nil, Err.new("invalid", "no sign-in in progress")
    end
    code = tostring(code or ""):gsub("%s+", ""):lower()
    if code == "" then
        return nil, Err.new("auth", "bad code")
    end
    return self:token({
        { "grant_type", "authorization_code" },
        { "code", code },
        { "client_id", self.client_id },
        { "code_verifier", self.verifier },
    }, "bad code")
end

-- tokens: { access, refresh }. Yandex may leave the refresh token out: the old one stays.
function Oauth:refresh(tokens)
    if type(tokens) ~= "table" or type(tokens.refresh) ~= "string" then
        return nil, Err.new("auth", "no refresh token")
    end
    local fresh, err = self:token({
        { "grant_type", "refresh_token" },
        { "refresh_token", tokens.refresh },
        { "client_id", self.client_id },
    }, "refresh refused")
    if not fresh then
        return nil, err
    end
    fresh.refresh = fresh.refresh or tokens.refresh
    return fresh
end

return Oauth
