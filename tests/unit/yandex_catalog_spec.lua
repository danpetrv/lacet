local Catalog = require("pereplet.core.catalog")
local Client = require("pereplet.providers.yandex.client")
local Credentials = require("pereplet.infra.credentials")
local FakeHttp = require("support.fake_http")
local Graphql = require("pereplet.providers.yandex.graphql")
local Json = require("pereplet.core.json")
local Store = require("pereplet.infra.store")
local YCatalog = require("pereplet.providers.yandex.catalog")
local codec = require("support.json")
local fixtures = require("support.fixtures")
local tmp = require("support.tmp")

local API = "https://api.bookmate.yandex.net/api/v5"
local GQL = "https://api-gateway.bookmate.yandex.net/graphql"
local json = Json.new(codec)

local TEXTS = {
    Search = fixtures.read("yandex/graphql/Search.graphql"),
    RootShowcases = fixtures.read("yandex/graphql/RootShowcases.graphql"),
    Showcase = fixtures.read("yandex/graphql/Showcase.graphql"),
}

-- routes: REST routes; graphql: operation -> function(variables) -> body text. Every GraphQL
-- request is checked against the whitelisted text, as Yandex does.
local function make(routes, graphql)
    local store = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = json })
    local credentials = Credentials.new({ store = store })
    credentials:set("yandex", { access = "a1", refresh = "r1" })
    local http = FakeHttp.new(routes or {})
    http.ops = {}
    http.routes["POST " .. GQL] = function(req)
        local body = assert(json:decode(req.body))
        http.ops[#http.ops + 1] = body
        if TEXTS[body.operationName] ~= body.query then
            return { status = 200, body = '{"errors":[{"message":"Whitelist: query not found"}]}' }
        end
        local answer = (graphql or {})[body.operationName]
        if not answer then
            return { status = 500, body = "" }
        end
        return { status = 200, body = answer(body.variables) }
    end
    local client = Client.new({ http = http, json = json, credentials = credentials, oauth = {} })
    return YCatalog.new({ client = client }), http
end

local function search_pages(vars)
    local c = vars.query.cursor
    if c == "" then
        return fixtures.read("yandex/search-1.json")
    end
    return fixtures.read("yandex/search-2.json")
end

local function kinds(items)
    local out = {}
    for _, x in ipairs(items) do
        out[#out + 1] = (Catalog.is_link(x) and x.kind or "book") .. ":" .. x.id
    end
    return out
end

describe("Yandex catalog: search", function()
    it("test_search_kinds_and_authors_filtered", function()
        local c, http = make({}, { Search = search_pages })
        local res = assert(c:search("сад"))
        expect(kinds(res.items)):to_equal({
            "book:book-21",
            "author:author-chekhov",
            "series:series-01",
            "serial:serial-01",
            "book:book-02",
            "book:book-22",
        })
        expect(res.total):to_be_nil()
        expect(res.others):to_be_nil()
        local vars = http.ops[1].variables.query
        expect(vars.query):to_be("сад")
        expect(vars.cursor):to_be("")
        expect(vars.noMisspell):to_be(false)
        expect(vars.types):to_equal({ "TEXTBOOK", "SERIAL", "SERIES", "AUTHOR" })
        local book, author, series, serial = res.items[1], res.items[2], res.items[3], res.items[4]
        expect(book.title):to_be("Вишнёвый сад и другие пьесы")
        expect(book.authors[1].name):to_be("Антон Чехов")
        expect(book.access):to_be("subscription")
        expect(book.in_library):to_be(false)
        expect(res.items[5].in_library):to_be(true)
        expect(book.cover.url):to_be("https://api.bookmate.ru/assets/books-covers/21/c21-large.jpeg")
        expect(author.subtitle):to_be("Автор · 14 произведений")
        expect(author.cover):to_be_nil() -- a shared placeholder is no portrait
        expect(series.subtitle):to_be("Серия · 3 книги")
        expect(serial.subtitle):to_be("Сериал · 12 эпизодов")
    end)

    it("a search cover as Yandex names it live: -ipad with ?image_hash=; the row gets -large", function()
        local at = "https://api.bookmate.ru/assets/books-covers/9c/67/"
        local c = make({}, {
            Search = function()
                return (
                    fixtures.read("yandex/search-1.json"):gsub(
                        "https://api.bookmate.ru/assets/books%-covers/21/c21%-large.jpeg",
                        at .. "ONDR2dl6-ipad.jpeg?image_hash=8fbb"
                    )
                )
            end,
        })
        local book = assert(c:search("сад")).items[1]
        expect(book.cover.url):to_be(at .. "ONDR2dl6-large.jpeg?image_hash=8fbb")
        expect(book.cover.full):to_equal({
            at .. "ONDR2dl6-original.jpeg",
            at .. "ONDR2dl6-ipad.jpeg?image_hash=8fbb",
        })
    end)

    it("test_search_paging_stops: the next page by cursor, then an empty cursor ends it", function()
        local c = make({}, { Search = search_pages })
        local first = assert(c:search("сад"))
        expect(first.next ~= nil):to_be(true)
        local second = assert(c:search("сад", nil, first.next))
        expect(kinds(second.items)):to_equal({ "book:book-23" })
        expect(second.next):to_be_nil()
    end)

    it("a repeated cursor or a page with nothing new ends it too", function()
        local c = make({}, {
            Search = function()
                return fixtures.read("yandex/search-1.json")
            end,
        })
        local first = assert(c:search("сад"))
        local second = assert(c:search("сад", nil, first.next))
        expect(#second.items):to_be(0)
        expect(second.next):to_be_nil()
    end)

    it("a GraphQL error is an error value", function()
        local c = make({}, {
            Search = function()
                return '{"errors":[{"message":"boom"}]}'
            end,
        })
        local res, err = c:search("сад")
        expect(res):to_be_nil()
        expect(err.kind):to_be("server")
    end)

    it("test_query_texts_match_fixtures", function()
        expect(Graphql.SEARCH):to_be(TEXTS.Search)
        expect(Graphql.ROOT_SHOWCASES):to_be(TEXTS.RootShowcases)
        expect(Graphql.SHOWCASE):to_be(TEXTS.Showcase)
    end)
end)

describe("Yandex catalog: showcase", function()
    local function showcase_routes(pages)
        local n = 0
        return {
            RootShowcases = function(vars)
                expect(vars.rootShowcaseParamsInput.notificationFilters):to_equal({})
                return fixtures.read("yandex/showcase-root.json")
            end,
            Showcase = function(vars)
                n = n + 1
                return pages(vars, n)
            end,
        }
    end

    it("test_showcase_sections_filtered: no featured, no audio, fewer than 3 books gone", function()
        local c, http = make(
            {},
            showcase_routes(function()
                return fixtures.read("yandex/showcase-1.json")
            end)
        )
        local res = assert(c:showcase())
        local titles = {}
        for _, s in ipairs(res.sections) do
            titles[#titles + 1] = s.id .. ":" .. s.title .. ":" .. #s.items
        end
        expect(titles):to_equal({
            "sec-new:Новое в подписке:5",
            "sec-top:Популярное:3",
        })
        expect(res.sections[1].items[2].id):to_be("book-24")
        local sv = http.ops[2].variables
        expect(sv.showcaseParamsInput.uuid):to_be("showcase-main")
        expect(sv.showcaseParamsInput.contentFilter):to_equal({})
        expect(sv.showcaseParamsInput.isSearch):to_be(false)
        expect(sv.showcaseItemsCursor):to_be("")
        expect(res.next ~= nil):to_be(true)
    end)

    it("the next page by its cursor; the feed's uuid is asked once", function()
        local c, http = make(
            {},
            showcase_routes(function(vars)
                if vars.showcaseItemsCursor == "" then
                    return fixtures.read("yandex/showcase-1.json")
                end
                return fixtures.read("yandex/showcase-1.json"):gsub('"sc%-2"', '""')
            end)
        )
        local first = assert(c:showcase())
        local second = assert(c:showcase(first.next))
        expect(http.ops[3].variables.showcaseItemsCursor):to_be("sc-2")
        expect(#http.ops):to_be(3)
        expect(#second.sections):to_be(2)
        expect(second.next):to_be_nil()
    end)

    it("three empty pages in a row end the feed", function()
        local c, http = make(
            {},
            showcase_routes(function(_, n)
                return (
                    fixtures.read("yandex/showcase-2.json"):gsub('"cursor": ""', '"cursor": "p' .. n .. '"')
                )
            end)
        )
        local res = assert(c:showcase())
        expect(#res.sections):to_be(0)
        expect(res.next):to_be_nil()
        expect(#http.ops):to_be(4) -- RootShowcases and three pages
    end)

    it(
        "a section pages on: the same showcase page asked with its sectionItemsCursor (live 2026-12-01)",
        function()
            local c, http = make(
                {},
                showcase_routes(function(vars)
                    if vars.sectionItemsCursor == "s2" then
                        return fixtures.read("yandex/showcase-1-s2.json")
                    end
                    return fixtures.read("yandex/showcase-1.json")
                end)
            )
            local res = assert(c:showcase())
            local sec = res.sections[1]
            expect(sec.id):to_be("sec-new")
            expect(sec.next ~= nil):to_be(true)
            expect(res.sections[2].next):to_be_nil() -- «Популярное»: its cursor is empty
            local more = assert(c:section("sec-new", sec.next))
            local ids = {}
            for _, b in ipairs(more.items) do
                ids[#ids + 1] = b.id
            end
            expect(ids):to_equal({ "book-28", "book-29" })
            expect(more.next):to_be_nil()
            local vars = http.ops[#http.ops].variables
            expect(vars.showcaseItemsCursor):to_be("")
            expect(vars.sectionItemsCursor):to_be("s2")
            expect(vars.showcaseParamsInput.uuid):to_be("showcase-main")
        end
    )

    it("no feed uuid from RootShowcases: the known one", function()
        local c, http = make({}, {
            RootShowcases = function()
                return '{"errors":[{"message":"boom"}]}'
            end,
            Showcase = function()
                return fixtures.read("yandex/showcase-1.json")
            end,
        })
        assert(c:showcase())
        expect(http.ops[2].variables.showcaseParamsInput.uuid):to_be("EKSEfw9w")
    end)
end)

describe("Yandex catalog: author and series", function()
    it("an author's books, serials as serials, a short page ends it", function()
        local c, http = make({
            [API .. "/authors/author-chekhov/books?role=author&page=1&per_page=50"] = {
                200,
                fixtures.read("yandex/authors-chekhov-books.json"),
            },
        })
        local res = assert(c:author_books("author-chekhov"))
        expect(#res.items):to_be(3)
        expect(res.items[1].id):to_be("book-21")
        expect(res.items[3].kind):to_be("serial")
        expect(res.next):to_be_nil()
        expect(#http.calls):to_be(1)
    end)

    it("test_series_hides_audio_twins", function()
        local c = make({
            [API .. "/series/series-01/parts?page=1&per_page=50"] = {
                200,
                fixtures.read("yandex/series-01-parts.json"),
            },
        })
        local res = assert(c:series_books("series-01"))
        local ids = {}
        for _, b in ipairs(res.items) do
            ids[#ids + 1] = b.id
        end
        expect(ids):to_equal({ "book-21", "book-24" })
    end)

    it("a full page has a next one", function()
        local parts = {}
        for i = 1, 50 do
            parts[i] = {
                position = i,
                resource_type = "book",
                resource = { uuid = "b" .. i, title = "Книга " .. i },
            }
        end
        local c = make({
            [API .. "/series/s/parts?page=1&per_page=50"] = { 200, json:encode({ parts = parts }) },
        })
        local res = assert(c:series_books("s"))
        expect(#res.items):to_be(50)
        expect(res.next):to_be(2)
    end)
end)

describe("Yandex catalog: the card", function()
    it("test_details_readable", function()
        local c = make({ [API .. "/books/book-21"] = { 200, fixtures.read("yandex/books/book-21.json") } })
        local d = assert(c:book("book-21"))
        expect(d.readable):to_be(true)
        expect(d.book.id):to_be("book-21")
        expect(d.book.title):to_be("Вишнёвый сад и другие пьесы")
        expect(d.book.in_library):to_be(false)
        expect(d.annotation):to_be(
            "Пьесы последних лет: «Вишнёвый сад»,\194\160«Три сестры».\n\nС\194\160комментариями."
        )
        expect(d.authors):to_equal({ { id = "author-chekhov", name = "Антон Чехов" } })
        expect(d.series):to_equal({ id = "series-01", title = "Пьесы Чехова" })
    end)

    it("test_details_unreadable", function()
        local c = make({ [API .. "/books/book-22"] = { 200, fixtures.read("yandex/books/book-22.json") } })
        local d = assert(c:book("book-22"))
        expect(d.readable):to_be(false)
        expect(d.series):to_be_nil()
    end)

    it("a book in the library says so", function()
        local c = make({ [API .. "/books/book-02"] = { 200, fixtures.read("yandex/books/book-02.json") } })
        expect(assert(c:book("book-02")).book.in_library):to_be(true)
    end)
end)

describe("Yandex catalog: «Читать» and «Хочу прочитать»", function()
    local CARD02 = json:encode({
        library_card = {
            uuid = "card-02",
            state = "reading",
            progress = 54,
            book = { uuid = "book-02", title = "Вишнёвый сад" },
        },
    })

    it("test_take_existing_card_no_post", function()
        local c, http = make({
            [API .. "/books/book-02"] = { 200, fixtures.read("yandex/books/book-02.json") },
            [API .. "/profile/library_cards/card-02"] = { 200, CARD02 },
        })
        local b = assert(c:take("book-02"))
        expect(b.id):to_be("book-02")
        expect(b.extra.card):to_be("card-02")
        expect(b.shelf_state):to_be("reading")
        for _, call in ipairs(http.calls) do
            expect(call.method):to_be("GET")
        end
    end)

    it("test_take_adds_card", function()
        local c, http = make({
            [API .. "/books/book-21"] = { 200, fixtures.read("yandex/books/book-21.json") },
            ["POST " .. API .. "/profile/library_cards"] = {
                201,
                json:encode({
                    library_card = {
                        uuid = "card-new",
                        state = "pending",
                        progress = 0,
                        book = {
                            uuid = "book-21",
                            title = "Вишнёвый сад и другие пьесы",
                        },
                    },
                }),
            },
        })
        local b = assert(c:take("book-21"))
        expect(b.extra.card):to_be("card-new")
        expect(b.in_library):to_be(true)
        local post = http:last()
        expect(post.method):to_be("POST")
        expect(FakeHttp.fields(post.body)):to_equal({
            book_uuid = "book-21",
            ["lc[state]"] = "pending",
            ["lc[progress]"] = "0",
            ["lc[public]"] = "true",
            ["lc[is_in_child_library]"] = "false",
        })
    end)

    it("an unreadable book is not taken", function()
        local c, http =
            make({ [API .. "/books/book-22"] = { 200, fixtures.read("yandex/books/book-22.json") } })
        local b, err = c:take("book-22")
        expect(b):to_be_nil()
        expect(err.kind):to_be("denied")
        expect(#http.calls):to_be(1)
    end)

    it("want: a book Yandex has a card for already gets no second one", function()
        local c, http =
            make({ [API .. "/books/book-02"] = { 200, fixtures.read("yandex/books/book-02.json") } })
        expect(c:want("book-02")):to_be(true)
        for _, call in ipairs(http.calls) do
            expect(call.method):to_be("GET")
        end
    end)

    it("test_want_posts_pending", function()
        local c, http = make({
            [API .. "/books/book-21"] = { 200, fixtures.read("yandex/books/book-21.json") },
            ["POST " .. API .. "/profile/library_cards"] = {
                201,
                json:encode({
                    library_card = {
                        uuid = "card-w",
                        state = "pending",
                        book = { uuid = "book-21", title = "T" },
                    },
                }),
            },
        })
        expect(c:want("book-21")):to_be(true)
        local f = FakeHttp.fields(http:last().body)
        expect(f.book_uuid):to_be("book-21")
        expect(f["lc[state]"]):to_be("pending")
    end)
end)
