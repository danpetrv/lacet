local App = require("pereplet.app.app")
local Book = require("pereplet.core.book")
local Catalog = require("pereplet.app.catalog")
local Err = require("pereplet.core.err")
local Jobs = require("pereplet.infra.jobs")
local JobsSync = require("pereplet.infra.jobs_sync")
local Json = require("pereplet.core.json")
local Library = require("pereplet.app.library")
local Providers = require("pereplet.app.providers")
local Store = require("pereplet.infra.store")
local Clock = require("support.clock")
local codec = require("support.json")
local tmp = require("support.tmp")

local function book(pid, id, title)
    return assert(Book.new({ provider = pid, id = id, title = title, access = "subscription" }))
end

-- A provider with a catalog whose answers the test sets; calls are counted by method.
local function provider(id, opts)
    opts = opts or {}
    local p = {
        id = id,
        title = id,
        badge = "X",
        capabilities = { showcase = true },
        calls = {},
        state = "signed_in",
    }
    local function count(m)
        p.calls[m] = (p.calls[m] or 0) + 1
    end
    function p.account()
        return {
            state = function()
                return p.state
            end,
        }
    end
    function p.library()
        return { items = opts.library or {} }
    end
    function p.search(query, kind, cursor)
        count("search")
        if p.fail then
            return nil, p.fail
        end
        return {
            items = { book(id, (kind or "r") .. (cursor or 1), query) },
            total = 7,
            others = kind == nil and 2 or nil,
            next = (cursor or 1) < 2 and (cursor or 1) + 1 or nil,
        }
    end
    function p.showcase()
        count("showcase")
        if p.fail then
            return nil, p.fail
        end
        return { sections = { { id = "s1", title = "Новое", items = { book(id, "b1", "Один") } } } }
    end
    function p.book(bid)
        count("book")
        return { book = book(id, bid, "Карточка"), authors = {}, readable = true }
    end
    function p.take(bid)
        count("take")
        if p.fail then
            return nil, p.fail
        end
        local b = book(id, bid, "Взятая")
        b.in_library, b.shelf_state = true, "reading"
        return b
    end
    function p.want(bid)
        count("want")
        p.wanted = bid
        return true
    end
    function p.author_books(aid, cursor)
        count("author_books")
        return { items = { book(id, "a-" .. aid, "Книга автора") }, next = cursor }
    end
    for _, f in ipairs({ "open", "pull_position", "push_position" }) do
        p[f] = function()
            return nil, Err.new("invalid", "not here")
        end
    end
    return p
end

local function make(list, root)
    local clock = Clock.new()
    local providers = Providers.new()
    for _, p in ipairs(list) do
        providers:register(p)
    end
    local store = Store.new({ root = root or tmp.dir(), fs = tmp.fs(), json = Json.new(codec) })
    local app = App.new({
        scheduler = clock,
        clock = clock,
        jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock }),
        store = store,
        providers = providers,
        version = "test",
    })
    app.library = Library.new({ app = app })
    local catalog = Catalog.new({ app = app })
    return catalog, app, clock
end

describe("app catalog: search", function()
    it("test_search_each_service_in_a_job", function()
        local ya, li = provider("yandex"), provider("litres")
        local catalog, app, clock = make({ ya, li })
        local changed = 0
        app.events:on("search_changed", function()
            changed = changed + 1
        end)
        catalog:search("сад")
        expect(catalog:results().yandex.busy):to_be(true)
        expect(catalog:query()):to_be("сад")
        clock:advance(1)
        local r = catalog:results()
        expect(r.yandex.busy):to_be(false)
        expect(r.yandex.items[1].title):to_be("сад")
        expect(r.yandex.total):to_be(7)
        expect(r.litres.others):to_be(2)
        expect(r.litres.next):to_be(2)
        expect(ya.calls.search):to_be(1)
        expect(li.calls.search):to_be(1)
        expect(changed >= 2):to_be(true)
    end)

    it("test_one_service_fails: its block has the error, the other is whole", function()
        local ya, li = provider("yandex"), provider("litres")
        li.fail = Err.new("network", "no route")
        local catalog, _, clock = make({ ya, li })
        catalog:search("сад")
        clock:advance(1)
        local r = catalog:results()
        expect(r.litres.err.kind):to_be("network")
        expect(r.litres.items):to_be_nil()
        expect(#r.yandex.items):to_be(1)
        expect(r.yandex.err):to_be_nil()
    end)

    it("test_signed_out_service_not_searched", function()
        local ya, li = provider("yandex"), provider("litres")
        li.state = "signed_out"
        local catalog, _, clock = make({ ya, li })
        catalog:search("сад")
        clock:advance(1)
        expect(li.calls.search):to_be_nil()
        expect(catalog:results().litres):to_be_nil()
    end)

    it("a service signed in after the search is searched when the results are next read", function()
        local ya, li = provider("yandex"), provider("litres")
        li.state = "signed_out"
        local catalog, _, clock = make({ ya, li })
        catalog:search("сад")
        clock:advance(1)
        li.state = "signed_in"
        catalog:catch_up()
        expect(catalog:results().litres.busy):to_be(true)
        clock:advance(1)
        expect(li.calls.search):to_be(1)
        expect(ya.calls.search):to_be(1)
        expect(catalog:results().litres.items[1].title):to_be("сад")
        catalog:catch_up()
        clock:advance(1)
        expect(li.calls.search):to_be(1)
    end)

    it("a new search cancels the old one's jobs that have not run yet", function()
        local ya = provider("yandex")
        local catalog, _, clock = make({ ya })
        catalog:search("сад")
        catalog:search("лес")
        clock:advance(1)
        expect(ya.calls.search):to_be(1)
        expect(catalog:results().yandex.items[1].title):to_be("лес")
    end)

    it("a new search drops what the old one brings late", function()
        local ya = provider("yandex")
        local catalog, _, clock = make({ ya })
        catalog:search("сад")
        catalog:search("лес")
        clock:advance(1)
        expect(catalog:results().yandex.items[1].title):to_be("лес")
    end)

    it("pages: search, purchase only, an author; a section without section() is its own items", function()
        local ya = provider("yandex")
        local catalog, _, clock = make({ ya })
        local got = {}
        catalog:page({ provider = "yandex", kind = "search", query = "сад" }, 2, function(res)
            got.search = res
        end)
        catalog:page({ provider = "yandex", kind = "purchase_only", query = "сад" }, nil, function(res)
            got.purchase = res
        end)
        catalog:page({ provider = "yandex", kind = "author", id = "x" }, nil, function(res)
            got.author = res
        end)
        local items = { book("yandex", "s1", "Из раздела") }
        catalog:page({ provider = "yandex", kind = "section", id = "s", items = items }, nil, function(res)
            got.section = res
        end)
        clock:advance(1)
        expect(got.search.items[1].id):to_be("r2")
        expect(got.search.next):to_be_nil()
        expect(got.purchase.items[1].id):to_be("purchase_only1")
        expect(got.author.items[1].id):to_be("a-x")
        expect(got.section.items[1].title):to_be("Из раздела")
        expect(got.section.next):to_be_nil()
    end)
end)

describe("app catalog: a showcase section's list", function()
    it("its first page is what the showcase gave, the next ones come from the service", function()
        local ya = provider("yandex")
        local asked = {}
        function ya.section(id, cursor)
            asked[#asked + 1] = id .. ":" .. tostring(cursor)
            return { items = { book("yandex", "more", "Ещё одна") } }
        end
        local catalog, _, clock = make({ ya })
        local items = { book("yandex", "s1", "Из витрины") }
        local source = { provider = "yandex", kind = "section", id = "sec", items = items, next = "c2" }
        local first, second
        catalog:page(source, nil, function(res)
            first = res
        end)
        clock:advance(1)
        expect(first.items[1].id):to_be("s1")
        expect(first.next):to_be("c2")
        expect(#asked):to_be(0)
        catalog:page(source, first.next, function(res)
            second = res
        end)
        clock:advance(1)
        expect(asked):to_equal({ "sec:c2" })
        expect(second.items[1].id):to_be("more")
    end)
end)

describe("app catalog: pages with nothing to show", function()
    it("empty pages are skipped, three in a row end the list (LitRes without a subscription)", function()
        local li = provider("litres")
        local asked = 0
        function li.search(_, _, cursor)
            asked = asked + 1
            return { items = {}, next = (cursor or 0) + 20 }
        end
        local catalog, _, clock = make({ li })
        local got
        catalog:page({ provider = "litres", kind = "search", query = "сад" }, nil, function(res)
            got = res
        end)
        clock:advance(1)
        expect(asked):to_be(3)
        expect(#got.items):to_be(0)
        expect(got.next):to_be_nil()
    end)

    it("an empty page before a full one is passed over in the same job", function()
        local li = provider("litres")
        local asked = 0
        function li.search(_, _, cursor)
            asked = asked + 1
            if not cursor then
                return { items = {}, next = 20 }
            end
            return { items = { book("litres", "9004", "Купленная") }, next = 40 }
        end
        local catalog, _, clock = make({ li })
        local got
        catalog:page({ provider = "litres", kind = "search", query = "сад" }, nil, function(res)
            got = res
        end)
        clock:advance(1)
        expect(asked):to_be(2)
        expect(got.items[1].id):to_be("9004")
        expect(got.next):to_be(40)
    end)
end)

describe("app catalog: showcase", function()
    it("test_showcase_cache_then_network", function()
        local root = tmp.dir()
        local ya = provider("yandex")
        local catalog, _, clock = make({ ya }, root)
        local calls = {}
        catalog:showcase("yandex", function(res, info)
            calls[#calls + 1] = { res = res, info = info }
        end)
        clock:advance(1)
        expect(#calls):to_be(1)
        expect(calls[1].info.cached):to_be(false)
        expect(calls[1].res.sections[1].title):to_be("Новое")
        -- the next start: the kept one at once, then the fresh one
        local again, app2, clock2 = make({ ya }, root)
        local seen = {}
        app2.events:on("showcase_changed", function(id)
            seen[#seen + 1] = id
        end)
        local later = {}
        again:showcase("yandex", function(res, info)
            later[#later + 1] = info.cached
            expect(res.sections[1].items[1].title):to_be("Один")
        end)
        expect(later):to_equal({ true })
        clock2:advance(1)
        expect(later):to_equal({ true, false })
        expect(seen):to_equal({ "yandex" })
    end)

    it("test_showcase_offline_keeps_cache", function()
        local root = tmp.dir()
        local ya = provider("yandex")
        local catalog, _, clock = make({ ya }, root)
        catalog:showcase("yandex", function() end)
        clock:advance(1)
        ya.fail = Err.new("network", "no route")
        local again, _, clock2 = make({ ya }, root)
        local got = {}
        again:showcase("yandex", function(res, info)
            got[#got + 1] = { res = res, info = info }
        end)
        clock2:advance(1)
        expect(#got):to_be(2)
        expect(got[2].res.sections[1].title):to_be("Новое")
        expect(got[2].info.cached):to_be(true)
        expect(got[2].info.err.kind):to_be("network")
    end)

    it("offline and nothing kept: the error", function()
        local ya = provider("yandex")
        ya.fail = Err.new("network", "no route")
        local catalog, _, clock = make({ ya })
        local got
        catalog:showcase("yandex", function(res, info)
            got = { res = res, info = info }
        end)
        clock:advance(1)
        expect(got.res):to_be_nil()
        expect(got.info.err.kind):to_be("network")
    end)
end)

describe("app catalog: the showcase shown", function()
    it("loaded once, and again when six hours old", function()
        local ya = provider("yandex")
        local catalog, _, clock = make({ ya })
        expect(catalog:showcase_view("yandex").busy):to_be(true)
        clock:advance(1)
        local v = catalog:showcase_view("yandex")
        expect(v.res.sections[1].title):to_be("Новое")
        expect(v.busy):to_be(false)
        catalog:showcase_view("yandex")
        clock:advance(1)
        expect(ya.calls.showcase):to_be(1)
        clock:advance(6 * 3600)
        catalog:showcase_view("yandex")
        clock:advance(1)
        expect(ya.calls.showcase):to_be(2)
    end)

    it("failed without network: loaded again when the network is back, not before", function()
        local ya = provider("yandex")
        ya.fail = Err.new("network", "no route")
        local catalog, app, clock = make({ ya })
        catalog:showcase_view("yandex")
        clock:advance(1)
        expect(catalog:showcase_view("yandex").info.err.kind):to_be("network")
        clock:advance(1)
        expect(ya.calls.showcase):to_be(1)
        ya.fail = nil
        app:on_network()
        catalog:showcase_view("yandex")
        clock:advance(1)
        expect(ya.calls.showcase):to_be(2)
        expect(catalog:showcase_view("yandex").info.err):to_be_nil()
    end)

    it("every change is said: showcase_changed", function()
        local ya = provider("yandex")
        local catalog, app, clock = make({ ya })
        local said = 0
        app.events:on("showcase_changed", function()
            said = said + 1
        end)
        catalog:showcase_view("yandex")
        clock:advance(1)
        expect(said):to_be(1)
    end)

    it("the account changed: the showcase is forgotten; signed out, its kept copy goes too", function()
        local ya = provider("yandex")
        local catalog, app, clock = make({ ya })
        catalog:showcase_view("yandex")
        clock:advance(1)
        app.events:emit("account_changed", "yandex")
        catalog:showcase_view("yandex")
        clock:advance(1)
        expect(ya.calls.showcase):to_be(2)
        expect(app.store:read("showcase/yandex.json") ~= nil):to_be(true)
        ya.state = "signed_out"
        app.events:emit("account_changed", "yandex")
        expect(app.store:read("showcase/yandex.json")):to_be_nil()
    end)
end)

describe("app catalog: the card", function()
    it("details in a job", function()
        local ya = provider("yandex")
        local catalog, _, clock = make({ ya })
        local d
        catalog:details("yandex", "b9", function(res)
            d = res
        end)
        clock:advance(1)
        expect(d.book.id):to_be("b9")
    end)

    it("test_read_adds_then_opens: take, then the book is in the library", function()
        local ya = provider("yandex")
        local catalog, app, clock = make({ ya })
        local got
        catalog:read(book("yandex", "b9", "Найденная"), function(b, err)
            got = { b = b, err = err }
        end)
        clock:advance(1)
        expect(ya.calls.take):to_be(1)
        expect(got.b.id):to_be("b9")
        expect(app.library:find("yandex:b9").shelf_state):to_be("reading")
    end)

    it("read fails: nothing added, the error passed on", function()
        local ya = provider("yandex")
        ya.fail = Err.new("denied", "no")
        local catalog, app, clock = make({ ya })
        local got
        catalog:read(book("yandex", "b9", "Найденная"), function(b, err)
            got = { b = b, err = err }
        end)
        clock:advance(1)
        expect(got.b):to_be_nil()
        expect(got.err.kind):to_be("denied")
        expect(app.library:find("yandex:b9")):to_be_nil()
    end)

    it("want: the service is told, the library refreshed", function()
        local ya = provider("yandex")
        local catalog, _, clock = make({ ya })
        local ok
        catalog:want(book("yandex", "b9", "Найденная"), function(res)
            ok = res
        end)
        clock:advance(1)
        expect(ok):to_be(true)
        expect(ya.wanted):to_be("b9")
    end)
end)
