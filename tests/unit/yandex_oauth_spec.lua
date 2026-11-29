local Oauth = require("pereplet.providers.yandex.oauth")
local Json = require("pereplet.core.json")
local FakeHttp = require("support.fake_http")
local fixtures = require("support.fixtures")
local codec = require("support.json")

local TOKEN = "https://oauth.yandex.ru/token"

local function make(routes, opts)
    opts = opts or {}
    local http = FakeHttp.new(routes)
    local n = 0
    local oauth = Oauth.new({
        http = http,
        json = Json.new(codec),
        client_id = opts.client_id == nil and "cid" or opts.client_id or nil,
        pkce = function()
            n = n + 1
            return { verifier = "verifier-" .. n, challenge = "challenge-" .. n }
        end,
    })
    return oauth, http
end

local function query(url)
    return FakeHttp.fields(url:match("%?(.*)$"))
end

describe("Yandex OAuth", function()
    it("test_authorize_url_has_pkce_and_redirect", function()
        local oauth = make({})
        local url = oauth:authorize_url()
        expect(url:match("^https://oauth%.yandex%.ru/authorize%?") ~= nil):to_be(true)
        expect(query(url)):to_equal({
            response_type = "code",
            client_id = "cid",
            redirect_uri = "https://oauth.yandex.ru/verification_code",
            code_challenge = "challenge-1",
            code_challenge_method = "S256",
        })
        expect(url:find("redirect_uri=https%3A%2F%2Foauth.yandex.ru%2Fverification_code", 1, true) ~= nil):to_be(
            true
        )
    end)

    it("a new link each time, with a new verifier", function()
        local oauth = make({})
        oauth:authorize_url()
        expect(query(oauth:authorize_url()).code_challenge):to_be("challenge-2")
        expect(oauth.verifier):to_be("verifier-2")
    end)

    it("without a client id there is no link", function()
        local oauth = make({}, { client_id = false })
        local url, err = oauth:authorize_url()
        expect(url):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)

    it("test_exchange_sends_verifier_no_secret", function()
        local oauth, http = make({ ["POST " .. TOKEN] = { 200, fixtures.read("yandex/token.json") } })
        oauth:authorize_url()
        local tokens, err = oauth:exchange("  ABC 123\n")
        expect(err):to_be_nil()
        expect(tokens):to_equal({ access = "mock-access", refresh = "mock-refresh" })
        local req = http:last()
        expect(req.headers["content-type"]):to_be("application/x-www-form-urlencoded")
        expect(FakeHttp.fields(req.body)):to_equal({
            grant_type = "authorization_code",
            code = "abc123",
            client_id = "cid",
            code_verifier = "verifier-1",
        })
        expect(req.body:find("secret", 1, true)):to_be_nil()
    end)

    it("a code that does not fit is an auth error, bad code", function()
        local oauth = make({
            ["POST " .. TOKEN] = { 400, '{"error":"invalid_grant","error_description":"Code has expired"}' },
        })
        oauth:authorize_url()
        local tokens, err = oauth:exchange("zzz")
        expect(tokens):to_be_nil()
        expect(err.kind):to_be("auth")
        expect(err.detail):to_be("bad code")
    end)

    it("an empty code is not sent", function()
        local oauth, http = make({})
        oauth:authorize_url()
        local _, err = oauth:exchange("   ")
        expect(err.kind):to_be("auth")
        expect(#http.calls):to_be(0)
    end)

    it("exchange before a link was made has no verifier", function()
        local oauth = make({})
        local _, err = oauth:exchange("abc")
        expect(err.kind):to_be("invalid")
    end)

    it("an answer without an access token is the server's fault", function()
        local oauth = make({ ["POST " .. TOKEN] = { 200, '{"token_type":"bearer"}' } })
        oauth:authorize_url()
        local _, err = oauth:exchange("abc")
        expect(err.kind):to_be("server")
    end)

    it(
        "refresh sends the refresh token and the client id, keeps the old refresh token if none comes",
        function()
            local oauth, http =
                make({ ["POST " .. TOKEN] = { 200, '{"access_token":"new-access","expires_in":100}' } })
            local tokens = oauth:refresh({ access = "old", refresh = "r1" })
            expect(tokens):to_equal({ access = "new-access", refresh = "r1" })
            expect(FakeHttp.fields(http:last().body)):to_equal({
                grant_type = "refresh_token",
                refresh_token = "r1",
                client_id = "cid",
            })
        end
    )

    it("a refused refresh is auth, a broken server is not", function()
        local refused = make({ ["POST " .. TOKEN] = { 400, '{"error":"invalid_grant"}' } })
        expect(select(2, refused:refresh({ refresh = "r1" })).kind):to_be("auth")
        local broken = make({ ["POST " .. TOKEN] = { 503, "" } })
        expect(select(2, broken:refresh({ refresh = "r1" })).kind):to_be("server")
        local offline = make({})
        expect(select(2, offline:refresh({ refresh = "r1" })).kind):to_be("network")
        local none = make({})
        expect(select(2, none:refresh({ access = "a" })).kind):to_be("auth")
    end)

    it("only 400/401 from /token end a session; throttling or a firewall do not", function()
        for status, kind in pairs({ [401] = "auth", [403] = "server", [408] = "server", [429] = "rate_limit" }) do
            local oauth = make({ ["POST " .. TOKEN] = { status, "" } })
            expect(select(2, oauth:refresh({ refresh = "r1" })).kind):to_be(kind)
            oauth:authorize_url()
            local _, err = oauth:exchange("abc")
            expect(err.kind):to_be(kind)
        end
    end)
end)
