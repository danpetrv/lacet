-- The Yandex Books REST API (v5). Every request carries the access token in Auth-Token and
-- the fixed "dialect" headers. A 401 gets one quiet token refresh and a retry; if that does not
-- help, the session is over. 402/403 are about one item and never end the session.
local Err = require("pereplet.core.err")
local Url = require("pereplet.core.url")

local Client = {}
Client.__index = Client

local PROVIDER = "yandex"
local MAX_PAGES = 200
-- A book's file (a big picture, a long chapter) on slow Kindle Wi-Fi: minutes, not seconds.
local FILE_TIMEOUT = { block = 20, total = 300 }

-- deps: http, json (core Json), base (REST root), graphql (its URL), credentials, oauth.
function Client.new(deps)
    return setmetatable({
        http = deps.http,
        json = deps.json,
        base = deps.base or "https://api.bookmate.yandex.net/api/v5",
        graphql_url = deps.graphql or "https://api-gateway.bookmate.yandex.net/graphql",
        credentials = deps.credentials,
        oauth = deps.oauth,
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

function Client:headers(access, extra)
    local h = {
        ["Auth-Token"] = access,
        ["App-Language"] = "ru",
        ["App-Locale"] = "ru",
        ["Bookmate-Version"] = "20200305",
    }
    for k, v in pairs(extra or {}) do
        h[k] = v
    end
    return h
end

function Client:answer(res, raw)
    local s = res.status
    if s == 200 or s == 201 or s == 204 then
        if raw then
            return res.body or ""
        end
        if res.body == nil or res.body:match("^%s*$") then
            return {}
        end
        local v, err = self.json:decode(res.body)
        if type(v) ~= "table" then
            return nil, Err.new("server", "not JSON: " .. tostring(err and err.detail))
        end
        if self.json.null ~= nil then
            strip(v, self.json.null)
        end
        return v
    end
    if s == 402 or s == 403 then
        return nil, Err.new("denied", "HTTP " .. s)
    end
    if s == 404 then
        return nil, Err.new("not_found", "HTTP 404")
    end
    if s == 429 then
        return nil, Err.new("rate_limit", "HTTP 429")
    end
    return nil, Err.new("server", "HTTP " .. s)
end

-- The refresh did not save the session: the tokens go, a mark stays so the app can say
-- "signed out, sign in again" and keep showing the library it has.
function Client:expire(used)
    if self:still(used) then
        self.credentials:set(PROVIDER, { expired = true })
    end
    return nil, Err.new("auth", "session expired")
end

-- A job runs in a copy of the app: by the time a refresh comes back, the person may have signed
-- out or in again. The file is written only if it still holds the session this one started from.
function Client:still(used)
    local now = self.credentials:get(PROVIDER)
    return now ~= nil and now.access == used.access and now.refresh == used.refresh
end

-- req: method, path, body, headers, raw (no JSON), graphql (to the GraphQL URL, no path). Only
-- paths under the API root and the GraphQL URL: the token goes nowhere else.
function Client:send(req)
    local path = req.path
    local url
    if req.graphql then
        url = self.graphql_url
    elseif type(path) ~= "string" or path:sub(1, 1) ~= "/" or path:sub(1, 2) == "//" then
        return nil, Err.new("invalid", "not an API path: " .. tostring(path))
    else
        url = self.base .. path
    end
    local creds = self.credentials:get(PROVIDER)
    if not creds or type(creds.access) ~= "string" then
        return nil, Err.new("auth", "signed out")
    end
    local function call(access)
        return self.http:request({
            method = req.method or "GET",
            url = url,
            headers = self:headers(access, req.headers),
            body = req.body,
            timeout = req.timeout,
        })
    end
    local res, err = call(creds.access)
    if not res then
        return nil, err
    end
    if res.status == 401 then
        local tokens, rerr = self.oauth:refresh(creds)
        if not tokens then
            if rerr.kind == "auth" then
                return self:expire(creds)
            end
            return nil, rerr
        end
        if not self:still(creds) then
            return nil, Err.new("auth", "signed out meanwhile")
        end
        self.credentials:set(PROVIDER, tokens)
        res, err = call(tokens.access)
        if not res then
            return nil, err
        end
        if res.status == 401 then
            return self:expire(tokens)
        end
    end
    return self:answer(res, req.raw)
end

-- query: a map or a list of { name, value }.
function Client:get(path, query)
    if query and next(query) ~= nil and type(path) == "string" then
        path = path .. "?" .. Url.form(query)
    end
    return self:send({ path = path })
end

-- The body as it came (book files); statuses and the 401 refresh as for get.
function Client:raw(path, query)
    if query and next(query) ~= nil and type(path) == "string" then
        path = path .. "?" .. Url.form(query)
    end
    return self:send({ path = path, raw = true, timeout = FILE_TIMEOUT })
end

function Client:form(method, path, fields)
    return self:send({
        method = method,
        path = path,
        headers = { ["Content-Type"] = "application/x-www-form-urlencoded" },
        body = Url.form(fields or {}),
    })
end

-- A GraphQL request (a table: operationName, query, variables) -> its data. Errors come inside
-- an HTTP 200 too: any "errors" is a failure.
function Client:graphql(request)
    local body, err = self.json:encode(request)
    if not body then
        return nil, err
    end
    local res
    res, err = self:send({
        method = "POST",
        graphql = true,
        headers = { ["Content-Type"] = "application/json" },
        body = body,
    })
    if not res then
        return nil, err
    end
    if type(res.errors) == "table" and next(res.errors) ~= nil then
        local first = res.errors[1]
        local msg = type(first) == "table" and first.message or "errors"
        return nil, Err.new("server", "graphql: " .. tostring(msg))
    end
    return res.data or {}
end

-- Every card, page by page from 1 to the first empty one. The page size is the service's;
-- a page that brings nothing new (a looping service) ends it too. report(page), if given, hears
-- of each page read (a job's progress: a long library is not cut off by the job's timeout).
function Client:library_cards(report)
    local all, seen = {}, {}
    for page = 1, MAX_PAGES do
        local data, err = self:get("/profile/library_cards", { page = page })
        if not data then
            return nil, err
        end
        if report then
            report(page)
        end
        local cards = data.library_cards
        if type(cards) ~= "table" then
            return nil, Err.new("server", "library_cards: no list on page " .. page)
        end
        if #cards == 0 then
            break
        end
        local fresh = 0
        for _, card in ipairs(cards) do
            if type(card) == "table" and type(card.uuid) == "string" and not seen[card.uuid] then
                seen[card.uuid] = true
                all[#all + 1] = card
                fresh = fresh + 1
            end
        end
        if fresh == 0 then
            break
        end
    end
    return all
end

return Client
