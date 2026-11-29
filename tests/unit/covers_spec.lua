local Covers = require("pereplet.app.covers")
local Events = require("pereplet.core.events")
local Jobs = require("pereplet.infra.jobs")
local JobsSync = require("pereplet.infra.jobs_sync")
local FakeHttp = require("support.fake_http")
local Clock = require("support.clock")
local tmp = require("support.tmp")

local JPEG = "\255\216\255\224" .. string.rep("j", 100)
local PNG = "\137PNG\r\n\26\n" .. string.rep("p", 100)

local function book(id, url)
    return {
        ref = "yandex:" .. id,
        provider = "yandex",
        id = id,
        title = id,
        cover = url and { url = url } or nil,
    }
end

local function make(routes)
    local clock = Clock.new()
    local app = {
        events = Events.new(),
        jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock }),
    }
    local http = FakeHttp.new(routes)
    local dir = tmp.dir() .. "/covers"
    local covers = Covers.new({ app = app, http = http, dir = dir, fs = tmp.fs() })
    return covers, http, clock, app, dir
end

describe("Covers", function()
    it("test_event_on_ready", function()
        local covers, _, clock, app = make({ ["https://c.test/1.jpeg"] = { 200, JPEG } })
        local ready = {}
        app.events:on("cover_ready", function(ref)
            ready[#ready + 1] = ref
        end)
        local b = book("1", "https://c.test/1.jpeg")
        expect(covers:path(b)):to_be_nil()
        covers:want({ b })
        clock:advance(1)
        expect(ready):to_equal({ "yandex:1" })
        local path = covers:path(b)
        expect(path ~= nil):to_be(true)
        expect(tmp.read(path)):to_be(JPEG)
    end)

    it("a PNG is kept too, as .png", function()
        local covers, _, clock = make({ ["https://c.test/2"] = { 200, PNG } })
        local b = book("2", "https://c.test/2")
        covers:want({ b })
        clock:advance(1)
        expect(covers:path(b):match("%.png$") ~= nil):to_be(true)
    end)

    it("test_cover_rejects_non_image", function()
        local covers, _, clock, app = make({
            ["https://c.test/html"] = { 200, "<html><body>Ошибка</body></html>" },
            ["https://c.test/empty"] = { 200, "" },
            ["https://c.test/404"] = { 404, "not found" },
            ["https://c.test/broken"] = { 200, "\255\216" },
        })
        local ready = 0
        app.events:on("cover_ready", function()
            ready = ready + 1
        end)
        local list = {
            book("h", "https://c.test/html"),
            book("e", "https://c.test/empty"),
            book("n", "https://c.test/404"),
            book("b", "https://c.test/broken"),
            book("x", "https://c.test/offline"),
        }
        covers:want(list)
        clock:advance(1)
        expect(ready):to_be(0)
        for _, b in ipairs(list) do
            expect(covers:path(b)):to_be_nil()
        end
    end)

    it("test_cover_size_limit", function()
        local big = "\255\216\255" .. string.rep("x", 6 * 1024 * 1024)
        local covers, http, clock = make({ ["https://c.test/big"] = { 200, big } })
        local b = book("big", "https://c.test/big")
        covers:want({ b })
        clock:advance(1)
        expect(http:last().max_bytes):to_be(6 * 1024 * 1024)
        expect(covers:path(b)):to_be_nil()
    end)

    it("test_downloaded_once", function()
        local covers, http, clock = make({ ["https://c.test/1.jpeg"] = { 200, JPEG } })
        local b = book("1", "https://c.test/1.jpeg")
        covers:want({ b, b })
        covers:want({ b })
        clock:advance(1)
        covers:want({ b })
        clock:advance(1)
        expect(#http.calls):to_be(1)
        -- A cover that failed is not asked for again in this run either.
        local bad, bhttp, bclock = make({ ["https://c.test/x"] = { 500, "" } })
        local x = book("x", "https://c.test/x")
        bad:want({ x })
        bclock:advance(1)
        bad:want({ x })
        bclock:advance(1)
        expect(#bhttp.calls):to_be(1)
    end)

    it("two at a time", function()
        local routes = {}
        local list = {}
        for i = 1, 5 do
            routes["https://c.test/" .. i] = { 200, JPEG }
            list[i] = book(tostring(i), "https://c.test/" .. i)
        end
        local covers, http, clock = make(routes)
        local seen_max = 0
        local real = covers.start
        covers.start = function(self, b)
            real(self, b)
            seen_max = math.max(seen_max, self.active)
        end
        covers:want(list)
        clock:advance(5)
        expect(#http.calls):to_be(5)
        expect(seen_max <= 2):to_be(true)
    end)

    it("books without a cover, or with odd ids, do no harm", function()
        local covers, http, clock = make({ ["https://c.test/s"] = { 200, JPEG } })
        local odd = book("../../etc/passwd", "https://c.test/s")
        covers:want({ book("none"), odd })
        clock:advance(1)
        expect(#http.calls):to_be(1)
        local path = covers:path(odd)
        expect(path:find("..", 1, true)):to_be_nil()
    end)

    it("a cover missed for lack of network is asked for again once the network is back", function()
        local covers, http, clock, app = make({ ["https://c.test/bad"] = { 500, "" } })
        local b = book("1", "https://c.test/1.jpeg") -- no route: a network error
        local bad = book("2", "https://c.test/bad")
        covers:want({ b, bad })
        clock:advance(1)
        covers:want({ b, bad })
        clock:advance(1)
        expect(#http.calls):to_be(2)
        http.routes["https://c.test/1.jpeg"] = { 200, JPEG }
        app.events:emit("network")
        covers:want({ b, bad })
        clock:advance(1)
        expect(#http.calls):to_be(3)
        expect(covers:path(b) ~= nil):to_be(true)
        -- Waking up counts too.
        local c2, h2, clock2, app2 = make({})
        c2:want({ b })
        clock2:advance(1)
        app2.events:emit("resume")
        c2:want({ b })
        clock2:advance(1)
        expect(#h2.calls):to_be(2)
    end)
end)
