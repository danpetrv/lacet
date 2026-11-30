local App = require("pereplet.app.app")
local Books = require("pereplet.app.books")
local Err = require("pereplet.core.err")
local Jobs = require("pereplet.infra.jobs")
local JobsSync = require("pereplet.infra.jobs_sync")
local Json = require("pereplet.core.json")
local Positions = require("pereplet.app.positions")
local Providers = require("pereplet.app.providers")
local Store = require("pereplet.infra.store")
local Sync = require("pereplet.app.sync")
local Clock = require("support.clock")
local codec = require("support.json")
local fixtures = require("support.fixtures")
local tmp = require("support.tmp")

local REF = "yandex:book-01"
local HERE = "/6/10!/2/4/8/1:11"
local NEXT = "/6/10!/2/4/10/1:5"
local PHONE = "/6/12!/2/4/4/1:0"

-- A service with one card: pushes move it (unless offline), pulls read it.
local function service()
    local p = {
        id = "yandex",
        title = "Яндекс Книги",
        badge = "Я",
        capabilities = {},
        pulls = 0,
        pushes = {},
        server = {},
    }
    function p.account()
        return {
            state = function()
                return p.signed_out and "signed_out" or "signed_in"
            end,
        }
    end
    function p.pull_position(_, ctx)
        p.pulls = p.pulls + 1
        p.ctx = ctx
        if p.offline then
            return nil, Err.new("network", "offline")
        end
        return { start = p.server.start, percent = p.server.percent }
    end
    function p.push_position(_, pos, ctx)
        if p.offline then
            return nil, Err.new("network", "offline")
        end
        p.pushes[#p.pushes + 1] = pos
        p.push_ctx = ctx
        p.server = { start = pos.start, percent = pos.percent }
        if p.lose_answer then
            return nil, Err.new("network", "the answer was lost")
        end
        return true
    end
    for _, f in ipairs({ "library", "search", "book", "open" }) do
        p[f] = function()
            return nil, Err.new("invalid", "no")
        end
    end
    return p
end

local function make(p, root, clock, opts)
    clock = clock or Clock.new()
    local providers = Providers.new()
    providers:register(p)
    local store = Store.new({ root = root or tmp.dir(), fs = tmp.fs(), json = Json.new(codec) })
    local app = App.new({
        scheduler = clock,
        clock = clock,
        jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock }),
        store = store,
        providers = providers,
    })
    app.library = {
        books = function()
            return {
                {
                    ref = REF,
                    provider = "yandex",
                    id = "book-01",
                    extra = { card = "card-01" },
                    shelf_state = p.finished and "finished" or "reading",
                    access = p.access,
                },
            }
        end,
    }
    app.books = {
        meta = function()
            return { state = { document = "doc-01" } }
        end,
    }
    local n = 0
    local sync = Sync.new({
        app = app,
        store = store,
        delay = opts and opts.delay,
        uuid = function()
            n = n + 1
            return "session-" .. n
        end,
    })
    return sync, clock, app, store
end

local function pos(start, percent)
    return { start = start, end_ = start, percent = percent or 17 }
end

describe("Sync", function()
    it("a position goes after a minute of reading, with what the service needs", function()
        local p = service()
        local sync, clock = make(p)
        sync:begin(REF)
        clock:advance(20)
        sync:put(REF, pos(HERE, 17))
        clock:advance(59)
        expect(#p.pushes):to_be(0)
        clock:advance(2)
        expect(#p.pushes):to_be(1)
        expect(p.pushes[1].start):to_be(HERE)
        expect(p.pushes[1].percent):to_be(17)
        expect(p.pushes[1].session):to_be("session-1")
        expect(p.pushes[1].timespent_ms):to_be(20000)
        expect(p.pushes[1].read_at):to_be(20)
        expect(p.push_ctx):to_equal({
            extra = { card = "card-01" },
            state = { document = "doc-01" },
            finished = false,
            available = true,
        })
        expect(sync:pending(REF)):to_be_nil()
        expect(sync:state(REF).last_seen):to_be(HERE)
    end)

    it("the minute can be made shorter (the UI tests do)", function()
        local p = service()
        local sync, clock = make(p, nil, nil, { delay = 2 })
        sync:begin(REF)
        sync:put(REF, pos(HERE))
        clock:advance(3)
        expect(#p.pushes):to_be(1)
    end)

    it("test_one_timer", function()
        local p = service()
        local sync, clock = make(p)
        sync:begin(REF)
        for i = 1, 5 do
            clock:advance(5)
            sync:put(REF, pos(i % 2 == 0 and HERE or NEXT, i))
        end
        clock:advance(61)
        expect(p.pulls):to_be(1)
        expect(#p.pushes):to_be(1)
        expect(p.pushes[1].percent):to_be(5)
        expect(p.pushes[1].timespent_ms):to_be(25000)
    end)

    it("test_timespent_clamped", function()
        local p = service()
        local sync, clock = make(p)
        sync:begin(REF)
        sync:put(REF, pos(HERE)) -- the same second: one second, never zero
        clock:advance(10)
        sync:put(REF, pos(NEXT)) -- 10 s
        clock:advance(3600) -- the minute's timer sends these two meanwhile
        expect(p.pushes[1].timespent_ms):to_be((1 + 10) * 1000)
        sync:put(REF, pos(HERE)) -- an hour on one page counts as five minutes
        sync:send(REF)
        clock:advance(1)
        expect(p.pushes[2].timespent_ms):to_be(300 * 1000)
    end)

    it("test_outbox_survives_restart", function()
        local p = service()
        p.offline = true
        local root = tmp.dir()
        local sync, clock = make(p, root)
        sync:begin(REF)
        clock:advance(30)
        sync:put(REF, pos(HERE, 23))
        clock:advance(61)
        expect(#p.pushes):to_be(0)
        expect(sync:pending(REF).start):to_be(HERE)
        -- KOReader starts again; the network is back
        p.offline = false
        local again, clock2, app2 = make(p, root)
        app2.events:emit("started")
        clock2:advance(1)
        expect(#p.pushes):to_be(1)
        expect(p.pushes[1].start):to_be(HERE)
        expect(p.pushes[1].percent):to_be(23)
        expect(p.pushes[1].timespent_ms):to_be(30000)
        expect(again:pending(REF)):to_be_nil()
    end)

    it("the network coming back sends what waits", function()
        local p = service()
        p.offline = true
        local sync, clock, app = make(p)
        sync:begin(REF)
        sync:put(REF, pos(HERE))
        sync:send(REF)
        clock:advance(1)
        p.offline = false
        app.events:emit("network")
        clock:advance(1)
        expect(#p.pushes):to_be(1)
    end)

    it("test_own_echo_is_not_news", function()
        local p = service()
        p.lose_answer = true
        local sync, clock = make(p)
        sync:begin(REF)
        sync:put(REF, pos(HERE))
        sync:send(REF)
        clock:advance(1)
        -- the service took it, we never heard: the position waits to go again
        expect(p.server.start):to_be(HERE)
        expect(sync:pending(REF).start):to_be(HERE)
        -- what the service shows now is our own position: no question
        expect(sync:choice(REF, HERE, true, 30)):to_be("stay")
        -- and the next try is no conflict either
        p.lose_answer = false
        sync:send(REF)
        clock:advance(1)
        expect(#p.pushes):to_be(2)
        expect(sync:pending(REF)):to_be_nil()
    end)

    it("test_conflict_not_overwritten", function()
        local p = service()
        local sync, clock, app = make(p)
        local heard
        app.events:on("position_conflict", function(ref)
            heard = ref
        end)
        sync:begin(REF)
        sync:agree(REF, HERE, "stay")
        -- meanwhile someone read on the phone
        p.server = { start = PHONE, percent = 60 }
        sync:put(REF, pos(NEXT))
        sync:send(REF)
        clock:advance(1)
        expect(#p.pushes):to_be(0)
        expect(heard):to_be(REF)
        expect(sync:pending(REF).conflict):to_be(true)
        -- a conflict waits for the reader's answer, the timer does not send it
        sync:put(REF, pos(HERE))
        clock:advance(61)
        expect(#p.pushes):to_be(0)
        expect(sync:choice(REF, PHONE, true, 30)):to_be("ask")
    end)

    it("staying after the question sends ours; going there drops it", function()
        local p = service()
        local sync, clock = make(p)
        p.server = { start = PHONE, percent = 60 }
        sync:begin(REF)
        sync:put(REF, pos(NEXT))
        sync:send(REF)
        clock:advance(1)
        expect(sync:pending(REF).conflict):to_be(true)
        sync:agree(REF, PHONE, "stay")
        clock:advance(1)
        expect(#p.pushes):to_be(1)
        expect(p.pushes[1].start):to_be(NEXT)
        -- the phone moves again, and this time the reader goes there
        p.server = { start = HERE, percent = 30 }
        sync:put(REF, pos(PHONE))
        sync:agree(REF, HERE, "go")
        expect(sync:pending(REF)):to_be_nil()
        expect(sync:state(REF).last_seen):to_be(HERE)
        expect(sync:choice(REF, HERE, true, 30)):to_be("stay")
    end)

    it("a position put while one is on its way is not lost", function()
        local p = service()
        local sync, clock = make(p)
        sync:begin(REF)
        local real = p.push_position
        p.push_position = function(...)
            sync:put(REF, pos(NEXT, 40)) -- the reader turned a page meanwhile
            return real(...)
        end
        sync:put(REF, pos(HERE, 30))
        sync:send(REF)
        clock:advance(1)
        expect(sync:pending(REF).start):to_be(NEXT)
        p.push_position = real
        sync:send(REF)
        clock:advance(1)
        expect(#p.pushes):to_be(2)
        expect(p.pushes[2].start):to_be(NEXT)
        expect(sync:pending(REF)):to_be_nil()
    end)

    it("a finished book says so; a signed-out service gets nothing", function()
        local p = service()
        p.finished = true
        local sync, clock = make(p)
        sync:begin(REF)
        sync:put(REF, pos(HERE))
        sync:send(REF)
        clock:advance(1)
        expect(p.push_ctx.finished):to_be(true)
        p.signed_out = true
        sync:put(REF, pos(NEXT))
        sync:send(REF)
        clock:advance(1)
        expect(#p.pushes):to_be(1)
        expect(sync:pending(REF).start):to_be(NEXT)
    end)

    it("pull asks the service in a job", function()
        local p = service()
        p.server = { start = PHONE, percent = 60 }
        local sync, clock = make(p)
        local got
        sync:pull(REF, function(server)
            got = server
        end)
        clock:advance(1)
        expect(got.start):to_be(PHONE)
        expect(p.ctx.extra.card):to_be("card-01")
    end)

    it("test_old_outbox_with_cfi_still_goes", function()
        local p = service()
        local root = tmp.dir()
        local store = Store.new({ root = root, fs = tmp.fs(), json = Json.new(codec) })
        -- written by v0.6: the point under `cfi`
        store:write("outbox/index.json", { refs = { REF } })
        store:write("outbox/yandex/book-01.json", {
            ref = REF,
            cfi = { start = HERE, end_ = NEXT },
            percent = 17,
            read_at = 5,
            session = "s-old",
            timespent_ms = 4000,
            seq = 1,
        })
        local sync, clock = make(p, root)
        expect(sync:pending(REF).start):to_be(HERE)
        sync:send_all()
        clock:advance(1)
        expect(#p.pushes):to_be(1)
        expect(p.pushes[1].start):to_be(HERE)
        expect(p.pushes[1].end_):to_be(NEXT)
        expect(sync:pending(REF)):to_be_nil()
        expect(sync:state(REF).last_seen):to_be(HERE)
    end)

    it("test_unavailable_book_is_not_sent", function()
        local p = service()
        p.access = "unavailable"
        p.server = { start = PHONE, percent = 60 }
        local sync, clock = make(p)
        sync:begin(REF)
        sync:put(REF, pos(HERE))
        clock:advance(61)
        sync:send(REF)
        local pulled = false
        sync:pull(REF, function()
            pulled = true
        end)
        clock:advance(1)
        expect(p.pulls):to_be(0)
        expect(#p.pushes):to_be(0)
        expect(pulled):to_be(false)
        expect(sync:pending(REF).start):to_be(HERE)
        expect(sync:context(REF).available):to_be(false)
    end)

    it("a new edition: the waiting position takes new points, keeps its percent and time", function()
        local p = service()
        local sync, clock = make(p, nil, nil, { delay = 1000 })
        sync:begin(REF)
        clock:advance(30)
        sync:put(REF, pos(HERE, 41))
        local before = sync:pending(REF)
        expect(sync:rebase(REF, { start = PHONE, end_ = NEXT })):to_be(true)
        local now = sync:pending(REF)
        expect(now.start):to_be(PHONE)
        expect(now.end_):to_be(NEXT)
        expect(now.percent):to_be(41)
        expect(now.read_at):to_be(before.read_at)
        expect(now.timespent_ms):to_be(before.timespent_ms)
        expect(now.seq > before.seq):to_be(true)
        -- nothing waiting: nothing to move
        sync:drop(REF)
        expect(sync:rebase(REF, { start = PHONE })):to_be(false)
    end)

    it("test_available_again_sends", function()
        local p = service()
        p.access = "unavailable"
        local sync, clock, app = make(p)
        sync:begin(REF)
        sync:put(REF, pos(HERE))
        clock:advance(61)
        expect(#p.pushes):to_be(0)
        p.access = "subscription"
        app.events:emit("library_changed")
        clock:advance(1)
        expect(#p.pushes):to_be(1)
        expect(p.pushes[1].start):to_be(HERE)
        expect(sync:context(REF).available):to_be(true)
    end)
end)

-- A book on the device: its description, its parts, the stubs of the build in the reader.
local function book_on_disk(stubs)
    local dir = tmp.dir()
    local fs = tmp.fs()
    local books = Books.new({ app = {}, dir = dir, fs = fs, json = Json.new(codec) })
    local base = books:base(REF)
    local spine = {
        "OEBPS/Text/cover.xhtml",
        "OEBPS/Text/ch 1.xhtml",
        "OEBPS/Text/ch2.xhtml",
        "OEBPS/Images/map.png",
        "OEBPS/Text/ch3.xhtml",
        "OEBPS/Text/ch4.xhtml",
        "OEBPS/Text/ch5.xhtml",
    }
    books:write_json(base .. "/book.json", { format = 1, provider = "yandex", id = "book-01", spine = spine })
    local list = {}
    for i, path in pairs(stubs or {}) do
        list[#list + 1] = { i, path }
    end
    books:write_json(base .. "/epub.json", { stubs = list })
    for i, path in ipairs(spine) do
        if not (stubs or {})[i] and path:match("%.xhtml$") then
            books:save(base, path, fixtures.read("yandex/book-01/" .. path))
        end
    end
    return books
end

describe("Positions", function()
    it("a reader's place in ch3 as the service's CFI, and back", function()
        local books = book_on_disk()
        local cfi = Positions.to_cfi(
            books,
            REF,
            "/body/DocFragment[5]/body/p[2]/text().11",
            "/body/DocFragment[5]/body/p[3]/text()[1].1"
        )
        expect(cfi):to_equal({ start = "/6/10!/2/4/8/1:11", end_ = "/6/10!/2/4/10/1:5" })
        expect(Positions.to_xpointer(books, REF, "/6/10!/2/4/8/1:11")):to_be(
            "/body/DocFragment[5]/body/p[2]/text().11"
        )
    end)

    it("a page ending in a stub ends where it starts", function()
        local books = book_on_disk({ [6] = "OEBPS/Text/ch4.xhtml" })
        local cfi = Positions.to_cfi(
            books,
            REF,
            "/body/DocFragment[5]/body/p[3]/text()[5].0",
            "/body/DocFragment[6]/body/p/text().0"
        )
        expect(cfi):to_equal({ start = "/6/10!/2/4/10/7:0", end_ = "/6/10!/2/4/10/7:0" })
    end)

    it("test_stub_chapter_not_sent", function()
        local books = book_on_disk({ [5] = "OEBPS/Text/ch3.xhtml" })
        expect(Positions.to_cfi(books, REF, "/body/DocFragment[5]/body/p/text().3")):to_be_nil()
        -- a CFI into a chapter still on its way: the start of that chapter
        expect(Positions.to_xpointer(books, REF, "/6/10!/2/4/8/1:11")):to_be("/body/DocFragment[5]")
    end)

    it("a book of one chapter: crengine writes DocFragment with no index", function()
        local one = {
            meta = function()
                return { spine = { "OEBPS/Text/ch 1.xhtml" } }
            end,
            stubs = function()
                return {}
            end,
            read_part = function(_, _, path)
                return fixtures.read("yandex/book-01/" .. path)
            end,
        }
        local cfi = Positions.to_cfi(one, "yandex:one", "/body/DocFragment/body/p[1]/text().3")
        expect(cfi and cfi.start):to_be("/6/2!/2/4/4/1:3")
    end)

    it("what is not a place in the book is nil", function()
        local books = book_on_disk()
        expect(Positions.to_cfi(books, REF, "/body/DocFragment[40]/body/p/text().0")):to_be_nil()
        expect(Positions.to_cfi(books, REF, "rubbish")):to_be_nil()
        expect(Positions.to_cfi(books, "yandex:other", "/body/DocFragment[5]/body/p[2]/text().1")):to_be_nil()
        expect(Positions.to_xpointer(books, REF, "/6/80!/2/4/8/1:11")):to_be_nil()
        expect(Positions.to_xpointer(books, REF, nil)):to_be_nil()
    end)
end)
