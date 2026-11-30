local Library = require("pereplet.app.library")
local App = require("pereplet.app.app")
local Providers = require("pereplet.app.providers")
local Book = require("pereplet.core.book")
local Err = require("pereplet.core.err")
local Jobs = require("pereplet.infra.jobs")
local JobsSync = require("pereplet.infra.jobs_sync")
local Store = require("pereplet.infra.store")
local Json = require("pereplet.core.json")
local Clock = require("support.clock")
local tmp = require("support.tmp")
local codec = require("support.json")

-- A provider whose answers the test sets: books (titles), state, and a failure.
local function provider(id, titles, opts)
    opts = opts or {}
    local p = { id = id, title = id, badge = id:sub(1, 1):upper(), capabilities = {}, calls = 0 }
    p.state = opts.state or "signed_in"
    p.fail = opts.fail
    p.titles = titles
    local account = {}
    function account.state()
        return p.state
    end
    function account.sign_out()
        p.state = "signed_out"
        return true
    end
    function p.account()
        return account
    end
    function p.library(cursor, report)
        p.calls = p.calls + 1
        p.got_report = type(report) == "function"
        if p.fail then
            if p.fail.kind == "auth" then
                p.state = "expired"
            end
            return nil, p.fail
        end
        -- Two pages, to see that the library follows the cursor.
        local from = cursor or 1
        local items = {}
        for i = from, math.min(from + 1, #p.titles) do
            items[#items + 1] = assert(Book.new({
                provider = id,
                id = tostring(i),
                title = p.titles[i],
                shelf_state = "reading",
                read_at = 100 + i,
            }))
        end
        return { items = items, next = from + 2 <= #p.titles and from + 2 or nil }
    end
    for _, f in ipairs({ "search", "book", "open", "pull_position", "push_position" }) do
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
    local library = Library.new({ app = app })
    return library, app, clock, store
end

local function titles(list)
    local out = {}
    for i, b in ipairs(list) do
        out[i] = b.title
    end
    table.sort(out)
    return out
end

describe("Library", function()
    it("test_refresh_merges_providers", function()
        local ya = provider("yandex", { "Я1", "Я2", "Я3" })
        local li = provider("litres", { "Л1" })
        local library, app, clock = make({ ya, li })
        local changed = 0
        app.events:on("library_changed", function()
            changed = changed + 1
        end)
        library:refresh({ force = true })
        clock:advance(1)
        expect(titles(library:books())):to_equal({ "Л1", "Я1", "Я2", "Я3" })
        expect(changed):to_be(2)
        expect(#library:shelves().reading):to_be(4)
    end)

    it("a second refresh replaces a provider's books, it does not add to them", function()
        local ya = provider("yandex", { "Я1", "Я2" })
        local library, _, clock = make({ ya })
        library:refresh({ force = true })
        clock:advance(1)
        ya.titles = { "Я1" }
        library:refresh({ force = true })
        clock:advance(1)
        expect(titles(library:books())):to_equal({ "Я1" })
    end)

    it("test_offline_start_shows_cached_library", function()
        local root = tmp.dir()
        local first = make({ provider("yandex", { "Я1", "Я2" }) }, root)
        first:refresh({ force = true })
        first.app.scheduler:advance(1)

        -- The next start, without network: the books come from the disk, no error event.
        local offline = provider("yandex", { "Я1", "Я2" }, { fail = Err.new("network", "no route") })
        local library, app, clock = make({ offline }, root)
        local events = {}
        for _, name in ipairs({ "library_changed", "signed_out", "library_failed" }) do
            app.events:on(name, function()
                events[#events + 1] = name
            end)
        end
        expect(titles(library:books())):to_equal({ "Я1", "Я2" })
        app:start()
        clock:advance(1)
        expect(offline.calls):to_be(1)
        expect(titles(library:books())):to_equal({ "Я1", "Я2" })
        expect(events):to_equal({ "library_failed" })
        expect(library:last_error("yandex").kind):to_be("network")
    end)

    it("a damaged cache is an empty library, not a crash", function()
        local root = tmp.dir()
        tmp.write(root .. "/library.json", "{broken")
        local library = make({ provider("yandex", { "Я1" }) }, root)
        expect(library:books()):to_equal({})
    end)

    it("test_signed_out_provider_hidden", function()
        local root = tmp.dir()
        local first = make({ provider("yandex", { "Я1" }), provider("litres", { "Л1" }) }, root)
        first:refresh({ force = true })
        first.app.scheduler:advance(1)
        local ya = provider("yandex", { "Я1" }, { state = "signed_out" })
        local library, _, clock = make({ ya, provider("litres", { "Л1" }) }, root)
        expect(titles(library:books())):to_equal({ "Л1" })
        library:refresh({ force = true })
        clock:advance(1)
        expect(ya.calls):to_be(0)
        -- A provider nobody registered (an older build's data) is not shown either.
        local only_litres = make({ provider("litres", { "Л1" }) }, root)
        expect(titles(only_litres:books())):to_equal({ "Л1" })
    end)

    it("sign out: the provider's books go, from the disk too", function()
        local root = tmp.dir()
        local ya = provider("yandex", { "Я1" })
        local library, app, clock = make({ ya, provider("litres", { "Л1" }) }, root)
        library:refresh({ force = true })
        clock:advance(1)
        local changed = 0
        app.events:on("library_changed", function()
            changed = changed + 1
        end)
        library:sign_out("yandex")
        expect(ya.state):to_be("signed_out")
        expect(titles(library:books())):to_equal({ "Л1" })
        expect(changed):to_be(1)
        ya.state = "signed_in"
        local again = make({ ya, provider("litres", { "Л1" }) }, root)
        expect(titles(again:books())):to_equal({ "Л1" })
    end)

    it("test_throttle", function()
        local ya = provider("yandex", { "Я1" })
        local library, app, clock = make({ ya })
        app:start()
        clock:advance(1)
        expect(ya.calls):to_be(1)
        app:on_network()
        app:on_resume()
        clock:advance(60)
        expect(ya.calls):to_be(1)
        clock:advance(5 * 60)
        app:on_resume()
        clock:advance(1)
        expect(ya.calls):to_be(2)
        -- By hand: at once.
        library:refresh({ force = true })
        clock:advance(1)
        expect(ya.calls):to_be(3)
    end)

    it("a refresh already running is not started again", function()
        local ya = provider("yandex", { "Я1" })
        local library, _, clock = make({ ya })
        library:refresh({ force = true })
        library:refresh()
        clock:advance(1)
        expect(ya.calls):to_be(1)
    end)

    it("a forced refresh asked for while one runs comes right after it, once", function()
        local ya = provider("yandex", { "Я1" })
        local library, _, clock = make({ ya })
        library:refresh()
        library:refresh({ force = true }) -- e.g. just signed in to another service
        library:refresh({ force = true })
        clock:advance(1)
        clock:advance(1)
        expect(ya.calls):to_be(2)
        expect(library:refreshing()):to_be(false)
    end)

    it("test_auth_error_signals", function()
        local ya = provider("yandex", { "Я1" })
        local library, app, clock = make({ ya })
        library:refresh({ force = true })
        clock:advance(1)
        local signed_out = {}
        app.events:on("signed_out", function(id)
            signed_out[#signed_out + 1] = id
        end)
        ya.fail = Err.new("auth", "session expired")
        library:refresh({ force = true })
        clock:advance(1)
        expect(signed_out):to_equal({ "yandex" })
        -- The session ended by itself: what was there stays visible.
        expect(ya.state):to_be("expired")
        expect(titles(library:books())):to_equal({ "Я1" })
        library:refresh({ force = true })
        clock:advance(1)
        expect(ya.calls):to_be(2)
    end)

    it("a refresh that was under way when the person signed out does not bring the books back", function()
        local root = tmp.dir()
        local ya = provider("yandex", { "Я1" })
        local library, _, clock = make({ ya, provider("litres", { "Л1" }) }, root)
        library:refresh({ force = true })
        library:sign_out("yandex")
        clock:advance(1)
        ya.state = "signed_in" -- as if signed in again later
        expect(titles(library:books())):to_equal({ "Л1" })
        local again = make({ ya, provider("litres", { "Л1" }) }, root)
        expect(titles(again:books())):to_equal({ "Л1" })
    end)

    it("gives the service a way to report progress, so a long library is not cut off", function()
        local ya = provider("yandex", { "Я1" })
        local library, _, clock = make({ ya })
        library:refresh({ force = true })
        clock:advance(1)
        expect(ya.got_report):to_be(true)
    end)

    it("a cache of another format, or entries that are not books, are left out", function()
        local root = tmp.dir()
        local book = '{"ref":"yandex:1","provider":"yandex","id":"1","title":"Я1"}'
        tmp.write(root .. "/library.json", '{"format":99,"providers":{"yandex":{"books":[' .. book .. "]}}}")
        expect(make({ provider("yandex", { "Я1" }) }, root):books()):to_equal({})
        -- Written by 0.2.0, before the format had a number: the same shape, kept.
        tmp.write(root .. "/library.json", '{"providers":{"yandex":{"books":[' .. book .. "]}}}")
        expect(titles(make({ provider("yandex", { "Я1" }) }, root):books())):to_equal({ "Я1" })
        tmp.write(
            root .. "/library.json",
            '{"format":1,"providers":{"yandex":{"books":['
                .. '{"ref":"yandex:1","provider":"yandex","id":"1","title":"Я1"},'
                .. '{"title":"no ref"},"nonsense",'
                .. '{"ref":"litres:2","provider":"litres","id":"2","title":"чужая"}]}}}'
        )
        expect(titles(make({ provider("yandex", { "Я1" }) }, root):books())):to_equal({ "Я1" })
    end)

    it("what it writes it reads back", function()
        local root = tmp.dir()
        local first = make({ provider("yandex", { "Я1", "Я2" }) }, root)
        first:refresh({ force = true })
        first.app.scheduler:advance(1)
        expect(tmp.read(root .. "/library.json"):find('"format"', 1, true) ~= nil):to_be(true)
        expect(titles(make({ provider("yandex", { "Я1" }) }, root):books())):to_equal({ "Я1", "Я2" })
    end)

    it("close: no more refreshes from the app's events", function()
        local ya = provider("yandex", { "Я1" })
        local library, app, clock = make({ ya })
        library:close()
        app:start()
        app:on_network()
        clock:advance(1)
        expect(ya.calls):to_be(0)
    end)
end)

describe("Library:add — books opened from search and showcases", function()
    local function found(id, title)
        return assert(Book.new({ provider = "yandex", id = id, title = title, shelf_state = "reading" }))
    end

    it("test_added_book_survives_refresh", function()
        local root = tmp.dir()
        local ya = provider("yandex", { "Я1" })
        local library, app, clock = make({ ya }, root)
        library:refresh({ force = true })
        clock:advance(1)
        local changed = 0
        app.events:on("library_changed", function()
            changed = changed + 1
        end)
        library:add(found("new-1", "Найденная"))
        expect(changed):to_be(1)
        expect(titles(library:books())):to_equal({ "Найденная", "Я1" })
        -- the service does not list it yet (no position has reached it)
        library:refresh({ force = true })
        clock:advance(1)
        expect(titles(library:books())):to_equal({ "Найденная", "Я1" })
        -- and after a restart, from library.json
        local again = make({ ya }, root)
        expect(titles(again:books())):to_equal({ "Найденная", "Я1" })
    end)

    it("test_added_book_dropped_once_listed: the service's own record takes over", function()
        local ya = provider("yandex", { "Я1" })
        local library, _, clock = make({ ya })
        library:add(found("2", "Найденная"))
        ya.titles = { "Я1", "Я2 от сервиса" }
        library:refresh({ force = true })
        clock:advance(1)
        expect(titles(library:books())):to_equal({ "Я1", "Я2 от сервиса" })
        expect(library.by_provider.yandex.added == nil or #library.by_provider.yandex.added == 0):to_be(true)
    end)

    it("a book already in the library is not added twice", function()
        local ya = provider("yandex", { "Я1" })
        local library, _, clock = make({ ya })
        library:refresh({ force = true })
        clock:advance(1)
        library:add(found("1", "Я1"))
        expect(titles(library:books())):to_equal({ "Я1" })
        library:add(found("new", "Н"))
        library:add(found("new", "Н"))
        expect(titles(library:books())):to_equal({ "Н", "Я1" })
    end)

    it("signing out drops what was added", function()
        local ya = provider("yandex", { "Я1" })
        local library = make({ ya })
        library:add(found("new", "Н"))
        library:sign_out("yandex")
        expect(#library:books()):to_be(0)
    end)

    it("find: a book of the library by its ref", function()
        local ya = provider("yandex", { "Я1" })
        local library, _, clock = make({ ya })
        library:refresh({ force = true })
        clock:advance(1)
        library:add(found("new", "Н"))
        expect(library:find("yandex:1").title):to_be("Я1")
        expect(library:find("yandex:new").title):to_be("Н")
        expect(library:find("yandex:none")):to_be_nil()
    end)
end)
