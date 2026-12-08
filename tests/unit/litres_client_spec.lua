local Client = require("lacet.providers.litres.client")
local Credentials = require("lacet.infra.credentials")
local FakeHttp = require("support.fake_http")
local Json = require("lacet.core.json")
local Store = require("lacet.infra.store")
local codec = require("support.json")
local tmp = require("support.tmp")

local API = "https://api.litres.ru/foundation/api"
local SITE = "https://www.litres.ru"
local PASSWORD = "pa55-w0rd-secret"
local SID = "sid-0123456789abcdef"

-- LitRes's answers, as seen on the live API (2026-11-30).
local OK_ME = '{"status":200,"error":null,"payload":{"data":{"id":1,"subscription":{"is_active":true}}}}'
local SESSION_INVALID = '{"status":403,"error":{"type":"PermissionMissing",'
    .. '"title":"Permission required for this endpoint is missing","code":"SESSION_INVALID"}}'
local WRONG = '{"status":401,"error":{"type":"Unauthorized","title":"Incorrect user data"}}'

local function login_routes(sid, status)
    return {
        ["POST " .. API .. "/auth/login-available"] = {
            200,
            '{"status":200,"error":null,"payload":{"data":{"available":false}}}',
            { ["request-session-id"] = "anon-1" },
        },
        ["POST " .. API .. "/auth/login"] = status == 401 and { 401, WRONG }
            or { 200, '{"status":200,"error":null,"payload":{"data":{"sid":"' .. sid .. '"}}}' },
    }
end

local function make(routes, creds)
    local store = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = Json.new(codec) })
    local credentials = Credentials.new({ store = store })
    if creds ~= false then
        credentials:set("litres", creds or { sid = SID, login = "reader@example.com", password = PASSWORD })
    end
    local http = FakeHttp.new(routes)
    local client = Client.new({ http = http, json = Json.new(codec), credentials = credentials })
    return client, http, credentials
end

local function merge(a, b)
    for k, v in pairs(b) do
        a[k] = v
    end
    return a
end

describe("LitRes client", function()
    it("test_login_two_steps", function()
        local client, http, credentials = make(login_routes("sid-new"), false)
        expect(client:login("reader@example.com", PASSWORD)):to_be(true)
        expect(#http.calls):to_be(2)
        local first, second = http.calls[1], http.calls[2]
        expect(first.headers["app-id"]):to_be("115")
        expect(first.headers["session-id"]):to_be_nil()
        expect(assert(Json.new(codec):decode(first.body))):to_equal({ login = "reader@example.com" })
        expect(second.headers["session-id"]):to_be("anon-1")
        expect(second.headers["content-type"]):to_be("application/json")
        expect(assert(Json.new(codec):decode(second.body))):to_equal({
            login = "reader@example.com",
            password = PASSWORD,
        })
        expect(credentials:get("litres")):to_equal({
            sid = "sid-new",
            login = "reader@example.com",
            password = PASSWORD,
        })
    end)

    it("test_bad_password", function()
        local client, _, credentials = make(login_routes(nil, 401), false)
        local ok, err = client:login("reader@example.com", "wrong")
        expect(ok):to_be_nil()
        expect(err.kind):to_be("auth")
        expect(credentials:get("litres")):to_be_nil()
    end)

    it("no network on sign-in is said so", function()
        local client = make({}, false)
        local ok, err = client:login("reader@example.com", PASSWORD)
        expect(ok):to_be_nil()
        expect(err.kind):to_be("network")
    end)

    it("test_headers_and_payload", function()
        local client, http = make({ [API .. "/users/me"] = { 200, OK_ME } })
        local payload = assert(client:get("users/me"))
        expect(payload.data.subscription.is_active):to_be(true)
        local h = http:last().headers
        expect(h["session-id"]):to_be(SID)
        expect(h["app-id"]):to_be("115")
        expect(h["accept"]):to_be("application/json")
        expect(h["cookie"]):to_be_nil()
    end)

    it("put: no body, and a 204 with nothing in it is a success (wishlist, live 2026-11-30)", function()
        local client, http = make({ ["PUT " .. API .. "/wishlist/arts/9001"] = { 204, "" } })
        expect(client:put("wishlist/arts/9001")):to_equal({})
        local req = http:last()
        expect(req.method):to_be("PUT")
        expect(req.body):to_be_nil()
        expect(req.headers["session-id"]):to_be(SID)
    end)

    it("test_next_page_is_followed_as_given", function()
        local client, http = make({ [API .. "/users/me/arts?limit=2&after=Pm%3D"] = { 200, OK_ME } })
        expect(client:get("/api/users/me/arts?limit=2&after=Pm%3D")):to_be_truthy()
        expect(http:last().url):to_be(API .. "/users/me/arts?limit=2&after=Pm%3D")
        -- nothing outside the API
        local none, err = client:get("https://evil.example/api/x")
        expect(none):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)

    it("test_relogin_once", function()
        local client, http, credentials = make(merge(login_routes("sid-2"), {
            [API .. "/users/me"] = function(req)
                if req.headers["session-id"] == "sid-2" then
                    return { status = 200, body = OK_ME, headers = {} }
                end
                return { status = 403, body = SESSION_INVALID, headers = {} }
            end,
        }))
        expect(client:get("users/me")):to_be_truthy()
        expect(client:get("users/me")):to_be_truthy()
        expect(credentials:get("litres").sid):to_be("sid-2")
        expect(credentials:get("litres").password):to_be(PASSWORD)
        -- me (old sid), login-available, login, me (new sid), me
        expect(#http.calls):to_be(5)
    end)

    it("test_bad_password_expires", function()
        local client, http, credentials = make(merge(login_routes(nil, 401), {
            [API .. "/users/me"] = { 403, SESSION_INVALID },
        }))
        local payload, err = client:get("users/me")
        expect(payload):to_be_nil()
        expect(err.kind):to_be("auth")
        expect(credentials:get("litres")):to_equal({ expired = true, login = "reader@example.com" })
        -- once: no second sign-in, no loop
        expect(#http.calls):to_be(3)
        local again
        again, err = client:get("users/me")
        expect(again):to_be_nil()
        expect(err.kind):to_be("auth")
        expect(#http.calls):to_be(3)
    end)

    it("no network while signing in again keeps the session as it was", function()
        local client, _, credentials = make({ [API .. "/users/me"] = { 403, SESSION_INVALID } })
        local payload, err = client:get("users/me")
        expect(payload):to_be_nil()
        expect(err.kind):to_be("network")
        expect(credentials:get("litres").sid):to_be(SID)
    end)

    it("a 403 that is not about the session is not a sign-in", function()
        local client, http = make({
            [API .. "/arts/1/files/grouped"] = {
                403,
                '{"status":403,"error":{"type":"Forbidden","title":"no"}}',
            },
        })
        local payload, err = client:get("arts/1/files/grouped")
        expect(payload):to_be_nil()
        expect(err.kind):to_be("denied")
        expect(#http.calls):to_be(1)
    end)

    it("test_errors_keep_status_and_type", function()
        local client = make({
            [API .. "/users/me/arts/7/fb3/autobookmark"] = {
                409,
                '{"error":{"type":"AutoBookmarkConflictVersion","title":"Autobookmark invalid version"},'
                    .. '"payload":{"data":{"version":3}}}',
            },
        })
        local ok, err = client:post("users/me/arts/7/fb3/autobookmark", { version = 2 })
        expect(ok):to_be_nil()
        expect(err.status):to_be(409)
        expect(err.type):to_be("AutoBookmarkConflictVersion")
        expect(err.data):to_equal({ version = 3 })
    end)

    it("test_no_secret_in_errors", function()
        local cases = {
            { login_routes(nil, 401), false },
            { merge(login_routes(nil, 401), { [API .. "/users/me"] = { 403, SESSION_INVALID } }) },
            { { [API .. "/users/me"] = { 500, "<html>" .. SID .. PASSWORD .. "</html>" } } },
            { { [API .. "/users/me"] = { 200, "not json " .. SID } } },
            { {} },
        }
        for _, c in ipairs(cases) do
            local client = make(c[1], c[2])
            local _, err
            if c[2] == false then
                _, err = client:login("reader@example.com", PASSWORD)
            else
                _, err = client:get("users/me")
            end
            local text = tostring(err)
            expect(text:find(PASSWORD, 1, true)):to_be_nil()
            expect(text:find(SID, 1, true)):to_be_nil()
            expect(text:find("sid-", 1, true)):to_be_nil()
        end
    end)

    it("test_download_sends_cookie", function()
        local url = SITE .. "/download_book_subscr/7/70/book.fb3"
        local client, http = make({ [url] = { 200, "PK\3\4fb3" } })
        expect(client:download(url)):to_be("PK\3\4fb3")
        local req = http:last()
        expect(req.headers["cookie"]):to_be("SID=" .. SID)
        expect(req.headers["session-id"]):to_be_nil()
        -- an illustrated FB3 is 30 MB and more («Последователи», Иса Белль: 28.8 MB)
        expect(req.max_bytes):to_be(100 * 1024 * 1024)
        -- only LitRes's own site
        local none, err = client:download("https://evil.example/book.fb3")
        expect(none):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)

    it("a 403 on a download: a dead session signs in again, a live one is no access", function()
        local url = SITE .. "/download_book_subscr/7/70/book.fb3"
        local client, _, credentials = make(merge(login_routes("sid-2"), {
            [url] = function(req)
                if req.headers["cookie"] == "SID=sid-2" then
                    return { status = 200, body = "PK", headers = {} }
                end
                return { status = 403, body = "<html>", headers = {} }
            end,
            [API .. "/users/me"] = function(req)
                if req.headers["session-id"] == "sid-2" then
                    return { status = 200, body = OK_ME, headers = {} }
                end
                return { status = 403, body = SESSION_INVALID, headers = {} }
            end,
        }))
        expect(client:download(url)):to_be("PK")
        expect(credentials:get("litres").sid):to_be("sid-2")

        local denied
        client = make({ [url] = { 403, "<html>" }, [API .. "/users/me"] = { 200, OK_ME } })
        local bytes
        bytes, denied = client:download(url)
        expect(bytes):to_be_nil()
        expect(denied.kind):to_be("denied")
    end)

    it("signed out: nothing is asked", function()
        local client, http = make({}, false)
        local payload, err = client:get("users/me")
        expect(payload):to_be_nil()
        expect(err.kind):to_be("auth")
        expect(#http.calls):to_be(0)
    end)

    it("signed out while signing in again: the password is not written back", function()
        local client, _, credentials
        local routes = login_routes("sid-2")
        local available = routes["POST " .. API .. "/auth/login-available"]
        routes["POST " .. API .. "/auth/login-available"] = function()
            -- the person signs out while the job is on its way
            credentials:clear("litres")
            return { status = available[1], body = available[2], headers = available[3] }
        end
        routes[API .. "/users/me"] = { 403, SESSION_INVALID }
        client, _, credentials = make(routes)
        local payload, err = client:get("users/me")
        expect(payload):to_be_nil()
        expect(err.kind):to_be("auth")
        expect(credentials:get("litres")):to_be_nil()
    end)
end)
