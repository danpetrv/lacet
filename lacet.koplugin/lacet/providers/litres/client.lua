-- The LitRes API (api.litres.ru/foundation/api). Every request carries the session in
-- Session-Id and the fixed app-id; a book's file comes from the site (www.litres.ru) with the
-- same session in the SID cookie. Answers are { status, error = { type, code }, payload }.
--
-- A session that ended (HTTP 403, error.code SESSION_INVALID) gets one quiet sign-in with the
-- saved email and password and a retry; if the password no longer works, the session is over:
-- the password goes, a mark stays («Сессия истекла»). A wrong password is HTTP 401.
--
-- Errors carry the HTTP status and LitRes's error type (err.status, err.type), the answer's
-- data when there is some (err.data: a 409 on a position brings the service's one) and its
-- error.detail (err.info; not in the error's text: it names the account). Never the password,
-- never the session.
local Err = require("lacet.core.err")

local Client = {}
Client.__index = Client

local PROVIDER = "litres"
local APP_ID = "115"
-- A book's file is held in memory while it comes; an illustrated FB3 is 30 MB and more.
local MAX_FILE = 100 * 1024 * 1024
-- A book's file on slow Kindle Wi-Fi: minutes, not seconds.
local FILE_TIMEOUT = { block = 20, total = 300 }

-- deps: http, json (core Json), credentials, base (the API root, ".../api"), site (where books
-- are downloaded from).
function Client.new(deps)
    local base = (deps.base or "https://api.litres.ru/foundation/api"):gsub("/$", "")
    return setmetatable({
        http = deps.http,
        json = deps.json,
        credentials = deps.credentials,
        base = base,
        -- next_page links are "/api/…": they hang off what is above the API root
        root = base:gsub("/api$", ""),
        site = (deps.site or "https://www.litres.ru"):gsub("/$", ""),
    }, Client)
end

-- JSON null comes back as a sentinel; it means "absent" everywhere, so it goes.
local function strip(v, null)
    if type(v) ~= "table" then
        return v
    end
    for k, x in pairs(v) do
        if x == null then
            v[k] = nil
        else
            strip(x, null)
        end
    end
    return v
end

local function fail(kind, detail, status, typ, data, info)
    local e = Err.new(kind, detail)
    e.status, e.type, e.data, e.info = status, typ, data, info
    return nil, e
end

function Client:decode(body)
    if type(body) ~= "string" or body:match("^%s*$") then
        return nil
    end
    local v = self.json:decode(body)
    if type(v) ~= "table" then
        return nil
    end
    if self.json.null ~= nil then
        strip(v, self.json.null)
    end
    return v
end

local function session_invalid(res, answer)
    return res.status == 403
        and type(answer) == "table"
        and type(answer.error) == "table"
        and answer.error.code == "SESSION_INVALID"
end

-- An HTTP answer -> the payload, or nil, Err.
function Client:answer(res)
    local s = res.status
    local v = self:decode(res.body)
    local e = type(v) == "table" and type(v.error) == "table" and v.error or {}
    local typ = type(e.type) == "string" and e.type or nil
    local data = type(v) == "table" and type(v.payload) == "table" and v.payload.data or nil
    if s == 204 then
        return {}
    end
    if s == 200 or s == 201 then
        if type(v) ~= "table" then
            return fail("server", "not JSON (HTTP " .. s .. ")", s)
        end
        return type(v.payload) == "table" and v.payload or {}
    end
    local detail = "HTTP " .. s .. (typ and (" " .. typ) or "")
    if s == 401 then
        return fail("auth", detail, s, typ, data)
    end
    if s == 402 or s == 403 then
        return fail("denied", detail, s, typ, data)
    end
    if s == 404 then
        return fail("not_found", detail, s, typ, data)
    end
    if s == 429 then
        return fail("rate_limit", detail, s, typ, data)
    end
    if s == 400 or s == 409 or s == 422 then
        return fail("invalid", detail, s, typ, data, type(e.detail) == "string" and e.detail or nil)
    end
    return fail("server", detail, s, typ, data)
end

local function headers(extra)
    local h = { ["app-id"] = APP_ID, ["Accept"] = "application/json" }
    for k, v in pairs(extra or {}) do
        h[k] = v
    end
    return h
end

-- A path under the API: "users/me", "/users/me" or a next_page link "/api/users/me?…".
function Client:url(path)
    if type(path) ~= "string" or path:find("://", 1, true) or path:sub(1, 2) == "//" then
        return nil
    end
    if path:sub(1, 5) == "/api/" then
        return self.root .. path
    end
    return self.base .. "/" .. path:gsub("^/", "")
end

-- Sign in: the anonymous session from login-available, then the login itself. -> sid | nil, Err.
-- Writes nothing.
function Client:session(email, password)
    local function post(path, body, sid)
        local encoded, err = self.json:encode(body)
        if not encoded then
            return nil, err
        end
        return self.http:request({
            method = "POST",
            url = self.base .. "/" .. path,
            headers = headers({ ["Content-Type"] = "application/json", ["Session-Id"] = sid }),
            body = encoded,
        })
    end
    local res, err = post("auth/login-available", { login = email })
    if not res then
        return nil, err
    end
    if res.status ~= 200 then
        return self:answer(res)
    end
    local anon = res.headers and res.headers["request-session-id"]
    if type(anon) ~= "string" or anon == "" then
        return fail("server", "login-available: no session", res.status)
    end
    res, err = post("auth/login", { login = email, password = password }, anon)
    if not res then
        return nil, err
    end
    local payload
    payload, err = self:answer(res)
    if not payload then
        if err.status == 401 then
            err.detail = "wrong email or password"
        end
        return nil, err
    end
    local sid = type(payload.data) == "table" and payload.data.sid
    if type(sid) ~= "string" or sid == "" then
        return fail("server", "login: no session", res.status)
    end
    return sid
end

-- Sign in and keep { sid, login, password }.
function Client:login(email, password)
    local sid, err = self:session(email, password)
    if not sid then
        return nil, err
    end
    local ok, werr = self.credentials:set(PROVIDER, { sid = sid, login = email, password = password })
    if ok == nil and werr then
        return nil, werr
    end
    return true
end

-- The session ended and the password did not bring it back: the password goes, a mark stays.
-- Only if the file still holds the session this request started from.
function Client:expire(used)
    local now = self.credentials:get(PROVIDER)
    if now and now.sid == used.sid then
        self.credentials:set(PROVIDER, { expired = true, login = used.login })
    end
    return fail("auth", "session expired")
end

-- One quiet sign-in with what is saved. -> the new credentials | nil, Err.
function Client:relogin(used)
    if type(used.login) ~= "string" or type(used.password) ~= "string" then
        return self:expire(used)
    end
    local sid, err = self:session(used.login, used.password)
    if not sid then
        if err.kind == "auth" then
            return self:expire(used)
        end
        return nil, err
    end
    -- A job runs in a copy of the app: the person may have signed out (or in anew) meanwhile.
    -- Only the session this request started from is replaced.
    local now = self.credentials:get(PROVIDER)
    if not (now and now.sid == used.sid) then
        return fail("auth", "signed out meanwhile")
    end
    local fresh = { sid = sid, login = used.login, password = used.password }
    self.credentials:set(PROVIDER, fresh)
    return fresh
end

local function signed_in(creds)
    return creds ~= nil and type(creds.sid) == "string" and not creds.expired
end

-- req: method, path, body (a table, sent as JSON).
function Client:send(req)
    local url = self:url(req.path)
    if not url then
        return fail("invalid", "not an API path")
    end
    local creds = self.credentials:get(PROVIDER)
    if not signed_in(creds) then
        return fail("auth", "signed out")
    end
    local body
    if req.body ~= nil then
        local err
        body, err = self.json:encode(req.body)
        if not body then
            return nil, err
        end
    end
    local function call(sid)
        local res, err = self.http:request({
            method = req.method or "GET",
            url = url,
            headers = headers({
                ["Session-Id"] = sid,
                ["Content-Type"] = body and "application/json" or nil,
            }),
            body = body,
        })
        if not res then
            return nil, nil, err
        end
        return res, self:decode(res.body)
    end
    local res, answer, err = call(creds.sid)
    if not res then
        return nil, err
    end
    if session_invalid(res, answer) then
        local fresh
        fresh, err = self:relogin(creds)
        if not fresh then
            return nil, err
        end
        res, answer, err = call(fresh.sid)
        if not res then
            return nil, err
        end
        if session_invalid(res, answer) then
            return self:expire(fresh)
        end
    end
    return self:answer(res)
end

function Client:get(path)
    return self:send({ path = path })
end

function Client:post(path, body)
    return self:send({ method = "POST", path = path, body = body or {} })
end

-- A PUT with no body (the wishlist's «Отложить»).
function Client:put(path)
    return self:send({ method = "PUT", path = path })
end

-- A book's file from the site, with the session as the SID cookie. A 403 there says nothing of
-- why: if the session is dead, it is signed in again and the file asked for once more;
-- otherwise the book is not ours to download.
function Client:download(url)
    if type(url) ~= "string" or url:sub(1, #self.site + 1) ~= self.site .. "/" then
        return fail("invalid", "not a LitRes download")
    end
    local creds = self.credentials:get(PROVIDER)
    if not signed_in(creds) then
        return fail("auth", "signed out")
    end
    local function call(sid)
        return self.http:request({
            url = url,
            headers = { Cookie = "SID=" .. sid },
            max_bytes = MAX_FILE,
            timeout = FILE_TIMEOUT,
        })
    end
    local res, err = call(creds.sid)
    if not res then
        return nil, err
    end
    if res.status == 403 then
        -- Is the session alive? users/me signs in again by itself when it is not.
        local me
        me, err = self:get("users/me")
        if not me then
            return nil, err
        end
        local now = self.credentials:get(PROVIDER)
        if not (signed_in(now) and now.sid ~= creds.sid) then
            return fail("denied", "HTTP 403", 403)
        end
        res, err = call(now.sid)
        if not res then
            return nil, err
        end
    end
    if res.status ~= 200 then
        local _, e = self:answer(res)
        return nil, e
    end
    return res.body or ""
end

return Client
