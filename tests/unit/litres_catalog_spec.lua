local Client = require("pereplet.providers.litres.client")
local Credentials = require("pereplet.infra.credentials")
local FakeHttp = require("support.fake_http")
local Json = require("pereplet.core.json")
local LCatalog = require("pereplet.providers.litres.catalog")
local Store = require("pereplet.infra.store")
local Url = require("pereplet.core.url")
local codec = require("support.json")
local fixtures = require("support.fixtures")
local tmp = require("support.tmp")

local API = "https://api.litres.ru/foundation/api"
local json = Json.new(codec)
local Q = Url.encode("сад")
local SUB = API
    .. "/search?q="
    .. Q
    .. "&types=text_book&limit=20&offset=0&only_litres_subscription_arts=true"
local ALL = API .. "/search?q=" .. Q .. "&types=text_book&limit=20&offset=0"

local function make(routes, opts)
    opts = opts or {}
    local store = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = json })
    local credentials = Credentials.new({ store = store })
    credentials:set("litres", { sid = "sid-1", login = "reader@example.com", password = "pw" })
    routes[API .. "/users/me"] = routes[API .. "/users/me"]
        or { 200, fixtures.read(opts.inactive and "litres/me-inactive.json" or "litres/me.json") }
    local http = FakeHttp.new(routes)
    local client = Client.new({ http = http, json = json, credentials = credentials })
    return LCatalog.new({ client = client, cdn = "https://cdn.example" }), http
end

local function ids(items)
    local out = {}
    for _, b in ipairs(items) do
        out[#out + 1] = b.id .. ":" .. tostring(b.access)
    end
    return out
end

local function writes(http)
    local n = 0
    for _, c in ipairs(http.calls) do
        if c.method ~= "GET" then
            n = n + 1
        end
    end
    return n
end

describe("LitRes catalog: search", function()
    it("test_search_readable_only: the subscription's text books, its total", function()
        local c = make({
            [SUB] = { 200, fixtures.read("litres/search-sub.json") },
            [ALL] = { 200, fixtures.read("litres/search-all.json") },
        })
        local res = assert(c:search("сад"))
        -- what is bought comes too, from the unfiltered search that counts the rest
        expect(ids(res.items)):to_equal({ "9004:owned", "9101:subscription", "9103:subscription" })
        expect(res.total):to_be(4)
        expect(res.next):to_be_nil()
        expect(res.items[2].in_library):to_be(false)
        expect(res.items[2].authors):to_equal({ { name = "Мария Садова" } })
        expect(res.items[2].cover.url):to_be("https://cdn.example/pub/c/cover_415/9101.jpg")
    end)

    it("test_search_others_count: all text books less the subscription's", function()
        local c, http = make({
            [SUB] = { 200, fixtures.read("litres/search-sub.json") },
            [ALL] = { 200, fixtures.read("litres/search-all.json") },
        })
        local res = assert(c:search("сад"))
        expect(res.others):to_be(3) -- 7 text books, 3 of the subscription, 1 bought
        expect(#http.calls):to_be(3) -- users/me, the search, the count
    end)

    it("the count failed: «Ещё» without a number, not «Ничего не нашлось»", function()
        local c = make({
            [SUB] = { 200, fixtures.read("litres/search-empty.json") },
            [ALL] = { 503, "" },
        })
        local res = assert(c:search("сад"))
        expect(#res.items):to_be(0)
        expect(res.others):to_be(true)
    end)

    it("no others: nil", function()
        local c = make({
            [SUB] = { 200, fixtures.read("litres/search-sub.json") },
            [ALL] = { 200, fixtures.read("litres/search-sub.json") },
        })
        expect(assert(c:search("сад")).others):to_be_nil()
    end)

    it(
        "the purchase-only list: what the subscription does not give, the bought ones are in the readable block",
        function()
            local c = make({ [ALL] = { 200, fixtures.read("litres/search-all.json") } })
            local res = assert(c:search("сад", "purchase_only"))
            expect(ids(res.items)):to_equal({ "9105:purchase_only", "9106:purchase_only" })
        end
    )

    it("pages by next_offset", function()
        local page1 = fixtures.read("litres/search-sub.json"):gsub('"next_offset": null', '"next_offset": 20')
        local c, http = make({
            [SUB] = { 200, page1 },
            [ALL] = { 200, fixtures.read("litres/search-all.json") },
            [SUB:gsub("offset=0", "offset=20")] = { 200, fixtures.read("litres/search-empty.json") },
        })
        local first = assert(c:search("сад"))
        expect(first.next ~= nil):to_be(true)
        local n = #http.calls
        local second = assert(c:search("сад", nil, first.next))
        expect(#second.items):to_be(0)
        expect(second.next):to_be_nil()
        expect(#http.calls - n):to_be(1) -- no users/me, no count again
    end)

    it("nothing found: no items, no total", function()
        local c = make({
            [SUB] = { 200, fixtures.read("litres/search-empty.json") },
            [ALL] = { 200, fixtures.read("litres/search-empty.json") },
        })
        local res = assert(c:search("сад"))
        expect(#res.items):to_be(0)
        expect(res.total == nil or res.total == 0):to_be(true)
        expect(res.others):to_be_nil()
    end)

    it("test_search_no_subscription: only what is bought is readable, the rest is purchase only", function()
        local c, http = make(
            { [ALL] = { 200, fixtures.read("litres/search-all.json") } },
            { inactive = true }
        )
        local res = assert(c:search("сад"))
        expect(ids(res.items)):to_equal({ "9004:owned" })
        expect(res.others):to_be(true)
        for _, call in ipairs(http.calls) do
            expect(call.url:find("only_litres_subscription_arts", 1, true)):to_be_nil()
        end
        local rest = assert(c:search("сад", "purchase_only"))
        expect(ids(rest.items)):to_equal({ "9101:purchase_only", "9105:purchase_only", "9106:purchase_only" })
    end)

    it("a failure is an error value", function()
        local c = make({ [SUB] = { 500, "" } })
        local res, err = c:search("сад")
        expect(res):to_be_nil()
        expect(err.kind):to_be("server")
    end)
end)

describe("LitRes catalog: showcase", function()
    local function routes()
        return {
            [API .. "/arts/personal-recommendations?limit=20"] = {
                200,
                fixtures.read("litres/recommended.json"),
            },
            [API .. "/arts?o=new&only_litres_subscription_arts=true&limit=20"] = {
                200,
                fixtures.read("litres/showcase-new.json"),
            },
            [API .. "/arts?o=popular&only_litres_subscription_arts=true&limit=20"] = {
                200,
                fixtures.read("litres/showcase-popular.json"),
            },
        }
    end

    it("test_showcase_by_subscription: three sections, text books only", function()
        local c, http = make(routes())
        local res = assert(c:showcase())
        local got = {}
        for _, s in ipairs(res.sections) do
            got[#got + 1] = s.id .. ":" .. s.title .. ":" .. table.concat(ids(s.items), ",")
        end
        expect(got):to_equal({
            "recommended:Рекомендуем вам:9201:subscription,9203:purchase_only,9204:subscription",
            "new:Новинки по подписке:9301:subscription,9302:subscription,9304:subscription",
            "popular:Популярное по подписке:9401:subscription,9402:subscription",
        })
        expect(res.note):to_be_nil()
        expect(res.next):to_be_nil()
        expect(writes(http)):to_be(0)
    end)

    it("test_showcase_no_subscription: a note instead of the subscription's sections", function()
        local c, http = make(routes(), { inactive = true })
        local res = assert(c:showcase())
        expect(#res.sections):to_be(1)
        expect(res.sections[1].id):to_be("recommended")
        expect(ids(res.sections[1].items)):to_equal({
            "9201:purchase_only",
            "9203:purchase_only",
            "9204:purchase_only",
        })
        expect(res.note):to_be("Подписка Литреса закончилась")
        for _, call in ipairs(http.calls) do
            expect(call.url:find("only_litres_subscription_arts", 1, true)):to_be_nil()
        end
    end)

    it("a section's full list pages by next_page", function()
        local r = routes()
        r[API .. "/arts/personal-recommendations?limit=20&offset=20"] = {
            200,
            fixtures.read("litres/recommended-2.json"),
        }
        local c = make(r)
        local first = assert(c:section("recommended"))
        expect(#first.items):to_be(3)
        local second = assert(c:section("recommended", first.next))
        expect(ids(second.items)):to_equal({ "9205:subscription" })
        expect(second.next):to_be_nil()
    end)

    it("a showcase section goes on from where the showcase left it", function()
        local r = routes()
        r[API .. "/arts/personal-recommendations?limit=20&offset=20"] = {
            200,
            fixtures.read("litres/recommended-2.json"),
        }
        local c, http = make(r)
        local sec = assert(c:showcase()).sections[1]
        expect(sec.next ~= nil):to_be(true)
        local n = #http.calls
        local more = assert(c:section("recommended", sec.next))
        expect(ids(more.items)):to_equal({ "9205:subscription" })
        expect(#http.calls - n):to_be(1)
    end)

    it("an unknown section is not found", function()
        local c = make({})
        local res, err = c:section("nope")
        expect(res):to_be_nil()
        expect(err.kind):to_be("not_found")
    end)
end)

describe("LitRes catalog: the card, an author, a series", function()
    it("test_details_annotation_without_html", function()
        local c = make({ [API .. "/arts/9101"] = { 200, fixtures.read("litres/art-9101.json") } })
        local d = assert(c:book("9101"))
        expect(d.book.id):to_be("9101")
        expect(d.book.access):to_be("subscription")
        expect(d.annotation):to_be("Книга о саде.\n\nИ\194\160о стекле.")
        expect(d.authors):to_equal({
            { id = "501", name = "Мария Садова" },
            { id = "503", name = "Пётр Второй" },
        })
        expect(d.series):to_equal({ id = "701", title = "Садовый цикл" })
        expect(d.readable):to_be(true)
        expect(d.wanted):to_be(false)
    end)

    it("a purchase-only book is not readable; a deferred one is wanted", function()
        local c = make({
            [API .. "/arts/9105"] = { 200, fixtures.read("litres/art-9105.json") },
            [API .. "/arts/9103"] = { 200, fixtures.read("litres/art-9103.json") },
        })
        local d = assert(c:book("9105"))
        expect(d.readable):to_be(false)
        expect(d.book.access):to_be("purchase_only")
        expect(assert(c:book("9103")).wanted):to_be(true)
    end)

    it("an author's and a series' books", function()
        local c = make({
            [API .. "/authors/501/arts?limit=20"] = { 200, fixtures.read("litres/author-501.json") },
            [API .. "/series/701/arts?limit=20"] = { 200, fixtures.read("litres/series-701.json") },
        })
        expect(ids(assert(c:author_books("501")).items)):to_equal({
            "9101:subscription",
            "9105:purchase_only",
        })
        expect(ids(assert(c:series_books("701")).items)):to_equal({ "9101:subscription", "9103:subscription" })
    end)
end)

describe("LitRes catalog: «Читать» and «Отложить»", function()
    it("test_take_writes_nothing: the book as being read, from its card", function()
        local c, http = make({ [API .. "/arts/9101"] = { 200, fixtures.read("litres/art-9101.json") } })
        local b = assert(c:take("9101"))
        expect(b.id):to_be("9101")
        expect(b.shelf_state):to_be("reading")
        expect(b.in_library):to_be(true)
        expect(b.extra.release_file_id):to_be(91011)
        expect(writes(http)):to_be(0)
    end)

    it("a purchase-only book is not taken", function()
        local c = make({ [API .. "/arts/9105"] = { 200, fixtures.read("litres/art-9105.json") } })
        local b, err = c:take("9105")
        expect(b):to_be_nil()
        expect(err.kind):to_be("denied")
    end)

    it("without the subscription a book of the subscription is not taken", function()
        local c = make(
            { [API .. "/arts/9101"] = { 200, fixtures.read("litres/art-9101.json") } },
            { inactive = true }
        )
        local b, err = c:take("9101")
        expect(b):to_be_nil()
        expect(err.kind):to_be("denied")
        expect(assert(c:book("9101")).readable):to_be(false)
    end)

    it("test_want: PUT wishlist/arts/<id>, no body", function()
        local c, http = make({ ["PUT " .. API .. "/wishlist/arts/9101"] = { 204, "" } })
        expect(c:want("9101")):to_be(true)
        expect(http:last().method):to_be("PUT")
        expect(http:last().body):to_be_nil()
    end)
end)
