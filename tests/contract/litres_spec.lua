local Client = require("pereplet.providers.litres.client")
local Credentials = require("pereplet.infra.credentials")
local FakeHttp = require("support.fake_http")
local Json = require("pereplet.core.json")
local Litres = require("pereplet.providers.litres.init")
local Store = require("pereplet.infra.store")
local codec = require("support.json")
local contract = require("contract.provider_contract")
local fixtures = require("support.fixtures")
local tmp = require("support.tmp")

local API = "https://api.litres.ru/foundation/api"
local SITE = "https://www.litres.ru"
local json = Json.new(codec)

local function ok(data)
    return {
        status = 200,
        body = assert(json:encode({ status = 200, payload = { data = data } })),
        headers = {},
    }
end

-- The same, as a FakeHttp route.
local function route(data)
    return { 200, ok(data).body }
end

-- LitRes's positions as the live API keeps them (2026-11-30): a POST needs id, version and
-- created_at; the version is the server's plus one, else 409 with the server's position; the
-- same place twice is 400 "doubled"; the server keeps its own id.
local function positions(http, server)
    http.posted = {}
    for id, _ in pairs(server) do
        http.routes[API .. "/users/me/arts/" .. id .. "/fb3/autobookmark"] = function(req)
            local now = server[id]
            if req.method == "GET" then
                return ok(now)
            end
            local body = assert(json:decode(req.body))
            http.posted[#http.posted + 1] = body
            local missing = {}
            for _, k in ipairs({ "id", "version", "created_at" }) do
                if body[k] == nil then
                    missing[#missing + 1] = k
                end
            end
            if #missing > 0 then
                return { status = 422, body = '{"status":422,"error":{"type":"ParamValidationError"}}' }
            end
            if body.version ~= (now.version or 0) + 1 then
                return {
                    status = 409,
                    body = assert(json:encode({
                        error = { type = "AutoBookmarkConflictVersion" },
                        payload = { data = now },
                    })),
                }
            end
            if body.xpointer == now.xpointer then
                return {
                    status = 400,
                    body = '{"status":400,"error":{"type":"BadEndpointUsage",'
                        .. '"title":"Endpoint was used in the wrong way",'
                        .. '"detail":"Auto bookmark for art 9001 for user 1 is doubled"}}',
                }
            end
            server[id] = {
                id = now.id or body.id,
                version = body.version,
                xpointer = body.xpointer,
                percent = body.percent,
                created_at = body.created_at,
                device_name = body.device_name,
                is_epub = body.is_epub,
            }
            return ok(server[id])
        end
    end
end

local function make(opts)
    opts = opts or {}
    local store = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = json })
    local credentials = Credentials.new({ store = store })
    if opts.signed_in ~= false then
        credentials:set("litres", { sid = "sid-1", login = "reader@example.com", password = "pw" })
    end
    local http = FakeHttp.new({
        [API .. "/users/me"] = { 200, fixtures.read("litres/me.json") },
        [API .. "/users/me/arts/in-progress?limit=50"] = { 200, fixtures.read("litres/in-progress-1.json") },
        [API .. "/users/me/arts/in-progress?limit=50&after=PmR0OjIwMjYtMTEtMjc%3D"] = {
            200,
            fixtures.read("litres/in-progress-2.json"),
        },
        [API .. "/users/me/arts?limit=50"] = { 200, fixtures.read("litres/arts.json") },
        [API .. "/users/me/arts/finished?limit=50"] = { 200, fixtures.read("litres/finished.json") },
        [API .. "/wishlist/arts?limit=50"] = { 200, fixtures.read("litres/wishlist.json") },
        [API .. "/arts/9001"] = route({ id = 9001, art_type = 0, release_file_id = 90012, my_art_status = 0 }),
        [SITE .. "/download_book_subscr/9001/90011/book.fb3"] = { 200, "FB3-90011" },
        [SITE .. "/download_book_subscr/9001/90012/book.fb3"] = { 200, "FB3-90012" },
        [SITE .. "/download_book/9004/90041/book.fb3"] = { 200, "FB3-90041" },
    })
    positions(http, opts.positions or {
        ["9001"] = {
            id = "a597a9e0-7ad8-4eef-8ef7-54fb543338d7",
            version = 3,
            xpointer = "/1/5/3/82/1.55",
            percent = 3.0,
            created_at = "2026-11-30T14:24:53+00:00",
            device_name = "iPhone 17",
            is_epub = false,
        },
    })
    local client = Client.new({ http = http, json = json, credentials = credentials })
    local n = 0
    local p = Litres.new({
        client = client,
        credentials = credentials,
        uuid = function()
            n = n + 1
            return string.format("00000000-0000-4000-8000-%012d", n)
        end,
    })
    return p, http, credentials
end

local function everything(p)
    local all, cursor = {}, nil
    repeat
        local res = assert(p.library(cursor))
        for _, b in ipairs(res.items) do
            all[#all + 1] = b
        end
        cursor = res.next
    until not cursor
    return all
end

describe("the LitRes provider meets the contract", function()
    contract(function()
        return (make())
    end, {
        ctx = function(book)
            return { extra = book.extra }
        end,
        position = "/1/5/3/41/1.0",
    })
end)

describe("LitRes provider", function()
    it("is Литрес, badge Л", function()
        local p = make()
        expect(p.id):to_be("litres")
        expect(p.title):to_be("Литрес")
        expect(p.title_genitive):to_be("Литреса")
        expect(p.badge):to_be("Л")
    end)

    it("test_three_lists_one_book_once", function()
        local p, http = make()
        local books = everything(p)
        local ids, by_id = {}, {}
        for _, b in ipairs(books) do
            ids[#ids + 1] = b.id
            by_id[b.id] = b
        end
        -- no audio (9002), no PDF (9003); the bought one read now (9004) once, from «Читаю»
        expect(ids):to_equal({ "9001", "9004", "9005", "9007", "9006", "9103" })
        expect(by_id["9004"].shelf_state):to_be("reading")
        expect(by_id["9004"].access):to_be("owned")
        expect(by_id["9005"].access):to_be("unavailable")
        expect(by_id["9005"].extra.reason):to_be("left_subscription")
        expect(by_id["9006"].shelf_state):to_be("finished")
        expect(by_id["9001"].extra.release_file_id):to_be(90011)
        -- the subscription, once per pass
        local me = 0
        for _, c in ipairs(http.calls) do
            if c.url == API .. "/users/me" then
                me = me + 1
            end
        end
        expect(me):to_be(1)
    end)

    it(
        "test_deferred_list_in_library: the wishlist's text books are «хочу прочитать»",
        function()
            local p = make()
            local by_id = {}
            for _, b in ipairs(everything(p)) do
                by_id[b.id] = b
            end
            expect(by_id["9103"].shelf_state):to_be("want")
            expect(by_id["9103"].in_library):to_be(true)
            expect(by_id["9001"].shelf_state):to_be("reading") -- read now: «Читаю» wins
            expect(by_id["9202"]):to_be_nil() -- audio
        end
    )

    it(
        "a deferred book the subscription does not give is «только покупка», not «left the subscription»",
        function()
            local p, http = make()
            local list = assert(json:decode(fixtures.read("litres/wishlist.json")))
            list.payload.data[#list.payload.data + 1] = {
                id = 9108,
                title = "Отложенная за деньги",
                art_type = 0,
                my_art_status = 0,
                is_available_with_subscription = false,
                art_subscription_status_for_user = "no_subscription",
                is_liked = true,
            }
            http.routes[API .. "/wishlist/arts?limit=50"] = { 200, assert(json:encode(list)) }
            local by_id = {}
            for _, b in ipairs(everything(p)) do
                by_id[b.id] = b
            end
            expect(by_id["9108"].shelf_state):to_be("want")
            expect(by_id["9108"].access):to_be("purchase_only")
            expect(by_id["9108"].extra.reason):to_be_nil()
        end
    )

    it("the catalog: search kinds, a showcase, «Отложить»", function()
        local p = make()
        expect(p.capabilities.search_kinds):to_be(true)
        expect(p.capabilities.showcase):to_be(true)
        expect(p.capabilities.add_to_library):to_be(true)
        for _, m in ipairs({ "showcase", "section", "author_books", "series_books", "take", "want" }) do
            expect(type(p[m])):to_be("function")
        end
    end)

    it("the subscription ended: every book not bought is not to be had", function()
        local p, http = make()
        http.routes[API .. "/users/me"] = route({ id = 1, subscription = { is_active = false } })
        local by_id = {}
        for _, b in ipairs(everything(p)) do
            by_id[b.id] = b
        end
        expect(by_id["9004"].access):to_be("owned")
        expect(by_id["9005"].extra.reason):to_be("subscription_ended")
    end)

    it("test_open_is_a_file", function()
        local p, http = make()
        local src = assert(p.open("9001", { release_file_id = 90011 }))
        expect(src.kind):to_be("file")
        expect(src.format):to_be("fb3")
        expect(src.version):to_be(90011)
        expect(src.fetch()):to_be("FB3-90011")
        expect(http:last().url):to_be(SITE .. "/download_book_subscr/9001/90011/book.fb3")
        expect(http:last().headers["cookie"]):to_be("SID=sid-1")
        -- a bought book comes from another address
        src = assert(p.open("9004", { release_file_id = 90041, owned = true }))
        expect(src.fetch()):to_be("FB3-90041")
        -- nothing known of the book: its card says which file is current
        src = assert(p.open("9001"))
        expect(src.fetch()):to_be("FB3-90012")
        expect(src.version):to_be(90012)
    end)

    it("test_position_roundtrip", function()
        local p, http = make()
        local got = assert(p.pull_position("9001", {}))
        expect(got.start):to_be("/1/5/3/82/1.55")
        expect(got.percent):to_be(3)
        expect(got.accessed_at):to_be(1796048693)
        expect(p.push_position("9001", {
            start = "/1/5/3/90/1.0",
            end_ = "/1/5/3/95/1.12",
            percent = 4,
            read_at = 1796050000,
        }, {})):to_be(true)
        expect(http.posted[1]):to_equal({
            -- the server's own id: it keeps it whatever comes
            id = "a597a9e0-7ad8-4eef-8ef7-54fb543338d7",
            version = 4,
            created_at = "2026-11-30T14:46:40+00:00",
            xpointer = "/1/5/3/90/1.0",
            percent = 4,
            is_epub = false,
            device_name = "Kindle",
        })
        got = assert(p.pull_position("9001", {}))
        expect(got.start):to_be("/1/5/3/90/1.0")
    end)

    it("the phone wrote meanwhile: ours does not go over it", function()
        local p, http = make()
        assert(p.pull_position("9001", {}))
        -- the phone moves on after we read
        http.routes[API .. "/users/me/arts/9001/fb3/autobookmark"]({
            method = "POST",
            body = assert(json:encode({
                id = "x",
                version = 4,
                created_at = "2026-11-30T15:00:00+00:00",
                xpointer = "/1/6/1/1.0",
                percent = 9,
            })),
        })
        local done, err = p.push_position(
            "9001",
            { start = "/1/6/2/1.0", percent = 10, read_at = 1796050000 },
            {}
        )
        expect(done):to_be_nil()
        expect(err.status):to_be(409)
        expect(#http.posted):to_be(2)
        expect(assert(p.pull_position("9001", {})).start):to_be("/1/6/1/1.0")
        -- read again, ours goes on top
        expect(p.push_position("9001", { start = "/1/6/2/1.0", percent = 10, read_at = 1796050000 }, {})):to_be(
            true
        )
        expect(http.posted[3].version):to_be(5)
    end)

    it("another misuse of the endpoint is a failure, not «the same place»", function()
        local p, http = make()
        http.routes[API .. "/users/me/arts/9001/fb3/autobookmark"] = function(req)
            if req.method == "GET" then
                return ok({ id = "a", version = 3, xpointer = "/1/5/3/82/1.55" })
            end
            return {
                status = 400,
                body = '{"status":400,"error":{"type":"BadEndpointUsage","title":"Endpoint was used in the wrong way"}}',
            }
        end
        local done, err = p.push_position(
            "9001",
            { start = "/1/6/1/1.0", percent = 5, read_at = 1796050000 },
            {}
        )
        expect(done):to_be_nil()
        expect(err.status):to_be(400)
    end)

    it("the same place again is no failure", function()
        local p = make()
        expect(p.push_position("9001", { start = "/1/5/3/82/1.55", percent = 3, read_at = 1796050000 }, {})):to_be(
            true
        )
    end)

    it("a book with no position yet: none, and the first one goes", function()
        local p, http = make({
            positions = {
                ["9007"] = { id = "b-1", created_at = "2020-09-16T06:43:04+00:00", percent = 1 },
            },
        })
        local got = assert(p.pull_position("9007", {}))
        expect(got.start):to_be_nil()
        expect(p.push_position("9007", { start = "/1/2/1.0", percent = 1, read_at = 1796050000 }, {})):to_be(
            true
        )
        expect(http.posted[1].version):to_be(1)
        expect(http.posted[1].id):to_be("b-1")
        -- never read anywhere: 404, and the first position brings its own id
        http.routes[API .. "/users/me/arts/9008/fb3/autobookmark"] = function(req)
            if req.method == "GET" then
                return { status = 404, body = '{"status":404,"error":{}}' }
            end
            http.posted[#http.posted + 1] = assert(json:decode(req.body))
            return ok({})
        end
        got = assert(p.pull_position("9008", {}))
        expect(got.start):to_be_nil()
        expect(p.push_position("9008", { start = "/1/2/1.0", percent = 1, read_at = 1796050000 }, {})):to_be(
            true
        )
        expect(http.posted[2].id):to_be("00000000-0000-4000-8000-000000000001")
        expect(http.posted[2].version):to_be(1)
    end)

    it("account: signed out, sign in, expired, sign out", function()
        local p, http, credentials = make({ signed_in = false })
        local acc = p.account()
        expect(acc:state()):to_be("signed_out")
        http.routes["POST " .. API .. "/auth/login-available"] =
            { 200, '{"status":200,"payload":{"data":{}}}', { ["request-session-id"] = "anon" } }
        http.routes["POST " .. API .. "/auth/login"] =
            { 200, '{"status":200,"payload":{"data":{"sid":"s-9"}}}' }
        expect(acc:sign_in("reader@example.com", "pw")):to_be(true)
        expect(acc:state()):to_be("signed_in")
        expect(acc:login()):to_be("reader@example.com")
        credentials:set("litres", { expired = true, login = "reader@example.com" })
        expect(acc:state()):to_be("expired")
        expect(acc:login()):to_be("reader@example.com")
        acc:sign_out()
        expect(acc:state()):to_be("signed_out")
        expect(credentials:get("litres")):to_be_nil()
    end)

    it("test_no_purchase_requests", function()
        local p, http = make()
        local Url = require("pereplet.core.url")
        local q = Url.encode("сад")
        http.routes[API .. "/search?q=" .. q .. "&types=text_book&limit=20&offset=0&only_litres_subscription_arts=true"] =
            { 200, fixtures.read("litres/search-sub.json") }
        http.routes[API .. "/search?q=" .. q .. "&types=text_book&limit=1&offset=0"] =
            { 200, fixtures.read("litres/search-all.json") }
        http.routes[API .. "/search?q=" .. q .. "&types=text_book&limit=20&offset=0"] =
            { 200, fixtures.read("litres/search-all.json") }
        http.routes[API .. "/arts/personal-recommendations?limit=20"] =
            { 200, fixtures.read("litres/recommended.json") }
        http.routes[API .. "/arts?o=new&only_litres_subscription_arts=true&limit=20"] =
            { 200, fixtures.read("litres/showcase-new.json") }
        http.routes[API .. "/arts?o=popular&only_litres_subscription_arts=true&limit=20"] =
            { 200, fixtures.read("litres/showcase-popular.json") }
        http.routes[API .. "/arts/9101"] = { 200, fixtures.read("litres/art-9101.json") }
        http.routes["PUT " .. API .. "/wishlist/arts/9101"] = { 204, "" }
        assert(p.search("сад"))
        assert(p.search("сад", "purchase_only"))
        assert(p.showcase())
        assert(p.book("9101"))
        assert(p.take("9101"))
        assert(p.want("9101"))
        everything(p)
        assert(p.open("9001", { release_file_id = 90011 }).fetch())
        assert(p.pull_position("9001", {}))
        p.push_position("9001", { start = "/1/6/1/1.0", percent = 5, read_at = 1796050000 }, {})
        for _, c in ipairs(http.calls) do
            expect(c.url:find("purchase", 1, true)):to_be_nil()
        end
        -- and none in the code ("purchase_only" is how a book is had, not a request)
        for _, f in ipairs({ "init", "client", "arts", "catalog" }) do
            local src =
                assert(io.open("pereplet.koplugin/pereplet/providers/litres/" .. f .. ".lua")):read("*a")
            expect(src:gsub("purchase_only", ""):find("purchase", 1, true)):to_be_nil()
        end
    end)
end)
