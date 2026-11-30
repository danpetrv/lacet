local Yandex = require("pereplet.providers.yandex.init")
local Client = require("pereplet.providers.yandex.client")
local Parts = require("pereplet.providers.yandex.parts")
local Credentials = require("pereplet.infra.credentials")
local Store = require("pereplet.infra.store")
local Json = require("pereplet.core.json")
local FakeHttp = require("support.fake_http")
local fixtures = require("support.fixtures")
local contract = require("contract.provider_contract")
local tmp = require("support.tmp")
local codec = require("support.json")
local Cfi = require("pereplet.core.epub.cfi")
local Graphql = require("pereplet.providers.yandex.graphql")

local API = "https://api.bookmate.yandex.net/api/v5"
local TOKEN = "https://oauth.yandex.ru/token"
local GQL = "https://api-gateway.bookmate.yandex.net/graphql"
local QUERY = fixtures.read("yandex/graphql/ProgressUpdated.graphql")

-- Yandex as far as positions go: a card that a PUT changes but whose cfi only ProgressUpdated
-- moves, and a GraphQL that takes only the whitelisted query text.
local function yandex_positions(http, cards)
    local json = Json.new(codec)
    http.routes["POST " .. GQL] = function(req)
        http.graphql = http.graphql or {}
        local body = assert(json:decode(req.body))
        http.graphql[#http.graphql + 1] = body
        if body.query ~= QUERY then
            return { status = 200, body = '{"errors":[{"message":"Whitelist: query not found"}]}' }
        end
        local p = body.variables.textbookProgresses[1]
        for _, card in pairs(cards) do
            if card.book.uuid == p.uuid then
                local a, b = Cfi.parse(p.cfi.start), Cfi.parse(p.cfi["end"])
                card.cfi = Cfi.range(a.spine, a.start, b.start)
            end
        end
        return { status = 200, body = '{"data":{"progressUpdated":null}}' }
    end
    for uuid, card in pairs(cards) do
        http.routes[API .. "/profile/library_cards/" .. uuid] = function(req)
            if req.method == "PUT" then
                local f = FakeHttp.fields(req.body)
                http.put = f
                card.progress = tonumber(f["lc[progress]"])
                card.state = f["lc[state]"] or card.state
                return { status = 200, body = "{}" }
            end
            return { status = 200, body = assert(json:encode({ library_card = card })) }
        end
    end
end

local function card(uuid, book, extra)
    local c =
        { uuid = uuid, state = "reading", progress = 17, accessed_at = 1764400000, book = { uuid = book } }
    for k, v in pairs(extra or {}) do
        c[k] = v
    end
    return c
end

local function make(opts)
    opts = opts or {}
    local store = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = Json.new(codec) })
    local credentials = Credentials.new({ store = store })
    if opts.signed_in ~= false then
        credentials:set("yandex", { access = "a1", refresh = "r1" })
    end
    local http = FakeHttp.new({
        [API .. "/profile/library_cards?page=1"] = { 200, fixtures.read("yandex/library_cards-1.json") },
        [API .. "/profile/library_cards?page=2"] = { 200, fixtures.read("yandex/library_cards-2.json") },
        [API .. "/profile/library_cards?page=3"] = { 200, fixtures.read("yandex/library_cards-3.json") },
        ["POST " .. TOKEN] = { 200, fixtures.read("yandex/token.json") },
    })
    yandex_positions(http, opts.cards or { ["card-01"] = card("card-01", "book-01") })
    local oauth = require("pereplet.providers.yandex.oauth").new({
        http = http,
        json = Json.new(codec),
        client_id = "cid",
        pkce = function()
            return { verifier = "v", challenge = "c" }
        end,
    })
    local client =
        Client.new({ http = http, json = Json.new(codec), credentials = credentials, oauth = oauth })
    local parts = Parts.new({
        client = client,
        ecb_decrypt = function() end,
        cache = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = Json.new(codec) }),
    })
    return Yandex.new({ client = client, oauth = oauth, credentials = credentials, parts = parts }),
        credentials,
        http
end

describe("the Yandex provider meets the contract", function()
    contract(function()
        return (make())
    end, {
        ctx = function(book)
            return { extra = book.extra, state = { document = "doc-01" } }
        end,
    })
end)

describe("Yandex provider", function()
    it("is Яндекс Книги, badge Я", function()
        local p = make()
        expect(p.id):to_be("yandex")
        expect(p.title):to_be("Яндекс Книги")
        expect(p.badge):to_be("Я")
        expect(p.title_genitive):to_be("Яндекс Книг")
    end)

    it("the whole library at once: 12 books, the serial's episode hidden", function()
        local res = assert(make().library())
        expect(#res.items):to_be(12)
        expect(res.next):to_be_nil()
        for _, b in ipairs(res.items) do
            expect(b.id ~= "book-13"):to_be(true)
        end
    end)

    it("library failure is an error value", function()
        local p = make({ signed_in = false })
        local res, err = p.library()
        expect(res):to_be_nil()
        expect(err.kind):to_be("auth")
    end)

    it("account: signed out, sign in with a code, sign out", function()
        local p, credentials = make({ signed_in = false })
        local acc = p.account()
        expect(acc:state()):to_be("signed_out")
        local url = acc:signin_url()
        expect(url:match("^https://oauth%.yandex%.ru/authorize%?") ~= nil):to_be(true)
        expect(acc:finish_signin("ABC123")):to_be(true)
        expect(acc:state()):to_be("signed_in")
        expect(credentials:get("yandex")):to_equal({ access = "mock-access", refresh = "mock-refresh" })
        acc:sign_out()
        expect(acc:state()):to_be("signed_out")
        expect(credentials:get("yandex")):to_be_nil()
    end)

    it("account: an expired session says so", function()
        local p, credentials = make()
        credentials:set("yandex", { expired = true })
        expect(p.account():state()):to_be("expired")
    end)

    it("library passes the progress of its pages on", function()
        local pages = 0
        assert(make().library(nil, function()
            pages = pages + 1
        end))
        expect(pages):to_be(3)
    end)

    it("open gives a book in parts, which remembers what describe found", function()
        local p = make()
        local src = assert(p.open("book-01", { document = "doc-01" }))
        expect(src.kind):to_be("parts")
        expect(type(src.describe)):to_be("function")
        expect(type(src.fetch)):to_be("function")
    end)
end)

describe("Yandex positions", function()
    local CTX = { extra = { card = "card-01" }, state = { document = "doc-01" } }
    local POS = {
        percent = 42.6,
        start = "/6/12!/2/4/2/34/1:7",
        end_ = "/6/12!/2/4/2/38/1:9",
        read_at = 1764500000,
        session = "1f0c2a4e-1b2c-4d3e-8f40-5a6b7c8d9e0f",
        timespent_ms = 54000,
    }

    it("test_query_text_matches_fixture", function()
        -- Yandex takes only the phone app's query, to the byte
        expect(Graphql.PROGRESS_UPDATED):to_be(QUERY)
    end)

    it("sends ProgressUpdated first, as the phone does, then the card", function()
        local p, _, http = make()
        expect(p.push_position("book-01", POS, CTX)):to_be(true)
        local body = http.graphql[1]
        expect(body.operationName):to_be("ProgressUpdated")
        expect(body.variables.textbookProgresses):to_equal({
            {
                cfi = { start = "/6/12!/2/4/2/34/1:7", ["end"] = "/6/12!/2/4/2/38/1:9" },
                consumptionType = "CONSUMPTION",
                documentUuid = "doc-01",
                uuid = "book-01",
                readAt = "2025-11-30T10:53:20.000+00:00",
                sessionId = "1f0c2a4e-1b2c-4d3e-8f40-5a6b7c8d9e0f",
                timespent = 54000,
                timezoneId = "UTC",
            },
        })
        expect(http.calls[1].url):to_be(GQL)
        expect(http.calls[1].headers["auth-token"]):to_be("a1")
        expect(http.calls[1].headers["content-type"]):to_be("application/json")
        expect(http.calls[2].method):to_be("PUT")
        expect(http.put):to_equal({
            ["lc[progress]"] = "42",
            ["lc[cfi]"] = "/6/12!,/2/4/2/34/1:7,/2/4/2/34/1:7",
            ["lc[state]"] = "reading",
        })
    end)

    it("test_read_at_format", function()
        expect(Graphql.read_at(0)):to_be("1970-01-01T00:00:00.000+00:00")
        expect(Graphql.read_at(1764500000)):to_be("2025-11-30T10:53:20.000+00:00")
    end)

    it("test_finished_keeps_state", function()
        local cards = { ["card-01"] = card("card-01", "book-01", { state = "finished" }) }
        local p, _, http = make({ cards = cards })
        local ctx = { extra = CTX.extra, state = CTX.state, finished = true }
        expect(p.push_position("book-01", POS, ctx)):to_be(true)
        expect(http.put["lc[state]"]):to_be_nil()
        expect(cards["card-01"].state):to_be("finished")
    end)

    it("test_errors_in_200", function()
        local p, _, http = make()
        http.routes["POST " .. GQL] =
            { 200, '{"errors":[{"message":"Whitelist: query not found"}],"data":null}' }
        local ok, err = p.push_position("book-01", POS, CTX)
        expect(ok):to_be_nil()
        expect(err.kind):to_be("server")
        expect(tostring(err):find("Whitelist", 1, true) ~= nil):to_be(true)
        -- the card is not touched when the position did not go
        expect(#http.calls):to_be(1)
    end)

    it("a 401 on GraphQL refreshes the session once, as REST does", function()
        local p, credentials, http = make()
        local first = true
        local real = http.routes["POST " .. GQL]
        http.routes["POST " .. GQL] = function(req)
            if first then
                first = false
                return { status = 401, body = "" }
            end
            return real(req)
        end
        expect(p.push_position("book-01", POS, CTX)):to_be(true)
        expect(credentials:get("yandex").access):to_be("mock-access")
    end)

    it("test_pull_reads_card", function()
        local cards = {
            ["card-01"] = card("card-01", "book-01", {
                cfi = "/6/54!,/2/4/2/34/1:7,/2/4/2/38/1:9",
                progress = 63,
                accessed_at = 1764600000,
            }),
        }
        local p = make({ cards = cards })
        local got = assert(p.pull_position("book-01", CTX))
        expect(got):to_equal({
            start = "/6/54!/2/4/2/34/1:7",
            cfi = "/6/54!,/2/4/2/34/1:7,/2/4/2/38/1:9",
            percent = 63,
            accessed_at = 1764600000,
        })
        -- a card with no position yet
        cards["card-01"].cfi = nil
        got = assert(p.pull_position("book-01", CTX))
        expect(got.start):to_be_nil()
        expect(got.percent):to_be(63)
    end)

    it("without a card or a document there is nothing to send to", function()
        local p = make()
        expect(select(2, p.pull_position("book-01", {})).kind):to_be("invalid")
        expect(select(2, p.push_position("book-01", POS, { extra = { card = "card-01" } })).kind):to_be(
            "invalid"
        )
        expect(select(2, p.push_position("book-01", { percent = 1 }, CTX)).kind):to_be("invalid")
    end)
end)

describe("Yandex provider: the catalog", function()
    it("can show a showcase and add to the library; its search is the catalog's", function()
        local p, _, http = make()
        expect(p.capabilities.showcase):to_be(true)
        expect(p.capabilities.add_to_library):to_be(true)
        expect(p.capabilities.search_kinds):to_be_nil()
        http.routes["POST " .. GQL] = function(req)
            local body = assert(Json.new(codec):decode(req.body))
            expect(body.query):to_be(fixtures.read("yandex/graphql/Search.graphql"))
            return { status = 200, body = fixtures.read("yandex/search-1.json") }
        end
        local res = assert(p.search("сад"))
        expect(res.items[1].id):to_be("book-21")
        for _, m in ipairs({ "showcase", "author_books", "series_books", "take", "want" }) do
            expect(type(p[m])):to_be("function")
        end
        expect(p.section):to_be_nil()
    end)

    it("the card of a book", function()
        local p, _, http = make()
        http.routes[API .. "/books/book-21"] = { 200, fixtures.read("yandex/books/book-21.json") }
        local d = assert(p.book("book-21"))
        expect(d.readable):to_be(true)
        expect(d.book.ref):to_be("yandex:book-21")
    end)
end)
