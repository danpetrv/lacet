local Client = require("pereplet.providers.yandex.client")
local Credentials = require("pereplet.infra.credentials")
local Store = require("pereplet.infra.store")
local Json = require("pereplet.core.json")
local Err = require("pereplet.core.err")
local FakeHttp = require("support.fake_http")
local fixtures = require("support.fixtures")
local tmp = require("support.tmp")
local codec = require("support.json")

local API = "https://api.bookmate.yandex.net/api/v5"

-- An OAuth stand-in: refresh answers from a list, one per call.
local function fake_oauth(answers)
    local o = { calls = 0 }
    function o.refresh(_, tokens)
        o.calls = o.calls + 1
        o.got = tokens
        local a = answers[math.min(o.calls, #answers)]
        if type(a) == "function" then
            a = a()
        end
        if Err.is(a) then
            return nil, a
        end
        return a
    end
    return o
end

local function make(routes, opts)
    opts = opts or {}
    local store = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = Json.new(codec) })
    local credentials = Credentials.new({ store = store })
    if opts.signed_out == nil then
        credentials:set("yandex", { access = "a1", refresh = "r1" })
    end
    local http = FakeHttp.new(routes)
    local oauth = opts.oauth or fake_oauth({ Err.new("auth", "refresh refused") })
    local client = Client.new({
        http = http,
        json = Json.new(opts.codec or codec),
        base = API,
        credentials = credentials,
        oauth = oauth,
    })
    return client, http, credentials, oauth
end

local function cards_page(from, to)
    local list = {}
    for i = from, to do
        list[#list + 1] = string.format('{"uuid":"c%d","book":{"uuid":"b%d","title":"T%d"}}', i, i, i)
    end
    return '{"library_cards":[' .. table.concat(list, ",") .. "]}"
end

describe("Yandex client", function()
    it("test_headers", function()
        local client, http = make({ [API .. "/profile/library_cards/c1"] = { 200, '{"library_card":{}}' } })
        expect(client:get("/profile/library_cards/c1")):to_equal({ library_card = {} })
        local h = http:last().headers
        expect(h["auth-token"]):to_be("a1")
        expect(h["app-language"]):to_be("ru")
        expect(h["app-locale"]):to_be("ru")
        expect(h["bookmate-version"]):to_be("20200305")
        expect(h["authorization"]):to_be_nil()
    end)

    it("puts the query on the url", function()
        local client, http = make({ [API .. "/x?page=2&per_page=50"] = { 200, "{}" } })
        expect(client:get("/x", { page = 2, per_page = 50 })):to_equal({})
        expect(http:last().url):to_be(API .. "/x?page=2&per_page=50")
    end)

    it("form sends the fields urlencoded, in their order", function()
        local client, http = make({ ["PUT " .. API .. "/profile/library_cards/c1"] = { 204, "" } })
        expect(
            client:form(
                "PUT",
                "/profile/library_cards/c1",
                { { "lc[state]", "finished" }, { "lc[progress]", 100 } }
            )
        ):to_equal({})
        local req = http:last()
        expect(req.method):to_be("PUT")
        expect(req.headers["content-type"]):to_be("application/x-www-form-urlencoded")
        expect(req.body):to_be("lc%5Bstate%5D=finished&lc%5Bprogress%5D=100")
    end)

    it("test_no_token_to_other_hosts", function()
        local client, http = make({})
        for _, path in ipairs({ "https://evil.example/x", "//evil.example/x", "x", "@evil.example/x" }) do
            local res, err = client:get(path)
            expect(res):to_be_nil()
            expect(err.kind):to_be("invalid")
        end
        expect(#http.calls):to_be(0)
    end)

    it("signed out: nothing is sent", function()
        local client, http = make({}, { signed_out = true })
        local res, err = client:get("/profile/library_cards")
        expect(res):to_be_nil()
        expect(err.kind):to_be("auth")
        expect(#http.calls):to_be(0)
    end)

    it("test_401_refreshes_once_then_signs_out", function()
        -- The token is stale; a refresh gives a new one and the request is repeated with it.
        local url = API .. "/profile/library_cards/c1"
        local client, http, credentials, oauth = make({
            [url] = function(req)
                if req.headers["auth-token"] == "a2" then
                    return { status = 200, body = '{"library_card":{"uuid":"c1"}}', headers = {} }
                end
                return { status = 401, body = "", headers = {} }
            end,
        }, { oauth = fake_oauth({ { access = "a2", refresh = "r2" } }) })
        expect(client:get("/profile/library_cards/c1")):to_equal({ library_card = { uuid = "c1" } })
        expect(oauth.calls):to_be(1)
        expect(oauth.got):to_equal({ access = "a1", refresh = "r1" })
        expect(credentials:get("yandex")):to_equal({ access = "a2", refresh = "r2" })
        expect(#http.calls):to_be(2)

        -- Still 401 with the new token: one refresh only, then signed out (marked expired).
        local client2, http2, credentials2, oauth2 = make({ [url] = { 401, "" } }, {
            oauth = fake_oauth({ { access = "a2", refresh = "r2" } }),
        })
        local res, err = client2:get("/profile/library_cards/c1")
        expect(res):to_be_nil()
        expect(err.kind):to_be("auth")
        expect(oauth2.calls):to_be(1)
        expect(#http2.calls):to_be(2)
        expect(credentials2:get("yandex")):to_equal({ expired = true })

        -- The refresh itself refused: signed out, the old tokens are gone.
        local client3, _, credentials3 = make({ [url] = { 401, "" } })
        expect(select(2, client3:get("/profile/library_cards/c1")).kind):to_be("auth")
        expect(credentials3:get("yandex")):to_equal({ expired = true })
    end)

    it("a refresh that fails for lack of network keeps the session", function()
        local client, _, credentials = make({ [API .. "/x"] = { 401, "" } }, {
            oauth = fake_oauth({ Err.new("network", "timeout") }),
        })
        local res, err = client:get("/x")
        expect(res):to_be_nil()
        expect(err.kind):to_be("network")
        expect(credentials:get("yandex")):to_equal({ access = "a1", refresh = "r1" })
    end)

    it("test_403_is_denied_not_signout", function()
        for _, status in ipairs({ 402, 403 }) do
            local client, _, credentials, oauth =
                make({ [API .. "/books/b1"] = { status, '{"error":"no access"}' } })
            local res, err = client:get("/books/b1")
            expect(res):to_be_nil()
            expect(err.kind):to_be("denied")
            expect(oauth.calls):to_be(0)
            expect(credentials:get("yandex")):to_equal({ access = "a1", refresh = "r1" })
        end
    end)

    it("other statuses", function()
        local client = make({
            [API .. "/404"] = { 404, "" },
            [API .. "/429"] = { 429, "" },
            [API .. "/500"] = { 500, "" },
            [API .. "/418"] = { 418, "" },
            [API .. "/201"] = { 201, '{"a":1}' },
            [API .. "/bad"] = { 200, "<html>" },
        })
        expect(select(2, client:get("/404")).kind):to_be("not_found")
        expect(select(2, client:get("/429")).kind):to_be("rate_limit")
        expect(select(2, client:get("/500")).kind):to_be("server")
        expect(select(2, client:get("/418")).kind):to_be("server")
        expect(client:get("/201")):to_equal({ a = 1 })
        expect(select(2, client:get("/bad")).kind):to_be("server")
    end)

    it("a failed connection is a network error", function()
        local client = make({})
        expect(select(2, client:get("/nowhere")).kind):to_be("network")
    end)

    it("test_nulls_become_absent", function()
        local NULL = function() end
        local null_codec = {
            null = NULL,
            encode = codec.encode,
            decode = function()
                return {
                    library_card = { uuid = "c1", cfi = NULL, book = { annotation = NULL, title = "T" } },
                    list = { { a = NULL, b = 1 } },
                }
            end,
        }
        local client = make({ [API .. "/n"] = { 200, "{}" } }, { codec = null_codec })
        expect(client:get("/n")):to_equal({
            library_card = { uuid = "c1", book = { title = "T" } },
            list = { { b = 1 } },
        })
    end)

    it("test_pages_until_empty_or_repeat", function()
        -- The recorded library: two pages, then an empty one.
        local client, http = make({
            [API .. "/profile/library_cards?page=1"] = { 200, fixtures.read("yandex/library_cards-1.json") },
            [API .. "/profile/library_cards?page=2"] = { 200, fixtures.read("yandex/library_cards-2.json") },
            [API .. "/profile/library_cards?page=3"] = { 200, fixtures.read("yandex/library_cards-3.json") },
        })
        local cards = client:library_cards()
        expect(#cards):to_be(13)
        expect(cards[1].uuid):to_be("card-01")
        expect(#http.calls):to_be(3)

        -- 310 cards: every page is read.
        local routes = {}
        for p = 1, 31 do
            routes[API .. "/profile/library_cards?page=" .. p] = { 200, cards_page(p * 10 - 9, p * 10) }
        end
        routes[API .. "/profile/library_cards?page=32"] = { 200, '{"library_cards":[]}' }
        local big = make(routes)
        expect(#big:library_cards()):to_be(310)

        -- A service that answers every page with the first: stop at the repeat.
        local looping, lhttp = make({
            [API .. "/profile/library_cards?page=1"] = { 200, cards_page(1, 10) },
            [API .. "/profile/library_cards?page=2"] = { 200, cards_page(1, 10) },
        })
        expect(#looping:library_cards()):to_be(10)
        expect(#lhttp.calls):to_be(2)

        -- An empty list is an empty library; no list at all is a broken answer, and must not
        -- replace the library the app has.
        local empty = make({ [API .. "/profile/library_cards?page=1"] = { 200, '{"library_cards":[]}' } })
        expect(empty:library_cards()):to_equal({})
        for _, body in ipairs({ "{}", '{"library_cards":"x"}' }) do
            local broken = make({ [API .. "/profile/library_cards?page=1"] = { 200, body } })
            local got, err = broken:library_cards()
            expect(got):to_be_nil()
            expect(err.kind):to_be("server")
        end
    end)

    it("a failed page fails the whole list (no half library)", function()
        local client = make({
            [API .. "/profile/library_cards?page=1"] = { 200, cards_page(1, 10) },
            [API .. "/profile/library_cards?page=2"] = { 500, "" },
        })
        local cards, err = client:library_cards()
        expect(cards):to_be_nil()
        expect(err.kind):to_be("server")
    end)

    it("a refresh finishing after the person signed out does not sign them back in", function()
        local client, credentials, _
        client, _, credentials = make({ [API .. "/x"] = { 401, "" } }, {
            oauth = fake_oauth({
                function()
                    credentials:clear("yandex") -- the app signed out meanwhile
                    return { access = "a2", refresh = "r2" }
                end,
            }),
        })
        local res, err = client:get("/x")
        expect(res):to_be_nil()
        expect(err.kind):to_be("auth")
        expect(credentials:get("yandex")):to_be_nil()
    end)

    it("an expired refresh does not mark a session someone else replaced", function()
        local client, credentials, _
        client, _, credentials = make({ [API .. "/x"] = { 401, "" } }, {
            oauth = fake_oauth({
                function()
                    credentials:clear("yandex")
                    return Err.new("auth", "refused")
                end,
            }),
        })
        expect(select(2, client:get("/x")).kind):to_be("auth")
        expect(credentials:get("yandex")):to_be_nil()
        -- Signed in anew meanwhile: the new session stays as it is.
        local c2, cred2
        c2, _, cred2 = make({ [API .. "/x"] = { 401, "" } }, {
            oauth = fake_oauth({
                function()
                    cred2:set("yandex", { access = "new", refresh = "new-r" })
                    return Err.new("auth", "refused")
                end,
            }),
        })
        expect(select(2, c2:get("/x")).kind):to_be("auth")
        expect(cred2:get("yandex")):to_equal({ access = "new", refresh = "new-r" })
    end)

    it("tells which page it has read, so a long library is not cut off", function()
        local client = make({
            [API .. "/profile/library_cards?page=1"] = { 200, cards_page(1, 10) },
            [API .. "/profile/library_cards?page=2"] = { 200, cards_page(11, 12) },
            [API .. "/profile/library_cards?page=3"] = { 200, '{"library_cards":[]}' },
        })
        local pages = {}
        client:library_cards(function(n)
            pages[#pages + 1] = n
        end)
        expect(pages):to_equal({ 1, 2, 3 })
    end)

    it("a book file gets minutes, not the API's 30 seconds; API calls keep the default", function()
        local client, http = make({ [API .. "/f"] = { 200, "x" }, [API .. "/j"] = { 200, "{}" } })
        client:raw("/f")
        expect(http:last().timeout):to_equal({ block = 20, total = 300 })
        client:get("/j")
        expect(http:last().timeout):to_be_nil()
    end)
end)
