local Covers = require("lacet.app.covers")
local Events = require("lacet.core.events")
local Jobs = require("lacet.infra.jobs")
local JobsSync = require("lacet.infra.jobs_sync")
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

local function make(routes, scale)
    local clock = Clock.new()
    local app = {
        events = Events.new(),
        jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock }),
    }
    local http = FakeHttp.new(routes)
    local dir = tmp.dir() .. "/covers"
    local covers = Covers.new({ app = app, http = http, dir = dir, fs = tmp.fs(), scale = scale })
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
    it("the big cover for sleep: the first URL that gives a picture, kept as .full", function()
        local covers, http, clock = make({
            ["https://c.test/b-original.jpeg"] = { 404, "not found" },
            ["https://c.test/b-ipad.jpeg"] = { 200, PNG },
            ["https://c.test/b-large.jpeg"] = { 200, JPEG },
        })
        local b = book("b", "https://c.test/b-large.jpeg")
        b.cover.full =
            { "https://c.test/b-original.jpeg", "https://c.test/b-ipad.jpeg", "https://c.test/b-large.jpeg" }
        expect(covers:full_path(b)):to_be_nil()
        local got, gerr
        covers:fetch_full(b, function(path, err)
            got, gerr = path, err
        end)
        clock:advance(1)
        expect(gerr):to_be_nil()
        expect(got:match("/yandex/b%.full%.png$") ~= nil):to_be(true)
        expect(covers:full_path(b)):to_be(got)
        expect(tmp.read(got)):to_be(PNG)
        expect(#http.calls):to_be(2)
        -- The small cover is another file.
        expect(covers:path(b)):to_be_nil()
    end)

    it("the big cover without network: a network error and no file", function()
        local covers, _, clock = make({})
        local b = book("o", "https://c.test/o-large.jpeg")
        b.cover.full = { "https://c.test/o-original.jpeg", "https://c.test/o-large.jpeg" }
        local got, gerr = "unset", nil
        covers:fetch_full(b, function(path, err)
            got, gerr = path, err
        end)
        clock:advance(1)
        expect(got):to_be_nil()
        expect(gerr.kind):to_be("network")
        expect(covers:full_path(b)):to_be_nil()
    end)

    it("the big cover is fetched once: callers wait for the same job, then it is on disk", function()
        local covers, http, clock = make({ ["https://c.test/w-original.jpeg"] = { 200, JPEG } })
        local b = book("w", "https://c.test/w-large.jpeg")
        b.cover.full = { "https://c.test/w-original.jpeg" }
        local got = {}
        local function cb(path)
            got[#got + 1] = path
        end
        covers:fetch_full(b, cb)
        covers:fetch_full(b, cb)
        clock:advance(1)
        expect(#got):to_be(2)
        expect(got[1] ~= nil and got[1] == got[2]):to_be(true)
        expect(#http.calls):to_be(1)
        covers:fetch_full(b, cb)
        expect(#got):to_be(3)
        expect(got[3]):to_be(got[1])
        expect(#http.calls):to_be(1)
    end)

    it("a copy scaled to the cell, made once per size", function()
        local made = {}
        local covers, _, clock = make({ ["https://c.test/1.jpeg"] = { 200, JPEG } }, function(src, dst, w, h)
            made[#made + 1] = w .. "x" .. h
            tmp.write(dst, "SCALED " .. src)
            return true
        end)
        local b = book("1", "https://c.test/1.jpeg")
        expect(covers:sized(b, 120, 180)):to_be_nil() -- not here yet
        covers:want({ b })
        clock:advance(1)
        local path = covers:sized(b, 120, 180)
        expect(path:match("1%.120x180%.png$") ~= nil):to_be(true)
        expect(tmp.read(path):find("SCALED", 1, true) ~= nil):to_be(true)
        expect(covers:sized(b, 120, 180)):to_be(path)
        covers:sized(b, 90, 135)
        expect(made):to_equal({ "120x180", "90x135" })
        expect(covers:path(b):match("1%.jpg$") ~= nil):to_be(true) -- the copies are not the cover
    end)

    it("a copy that cannot be made: nil, the cover is drawn as it is", function()
        local covers, _, clock = make({ ["https://c.test/1.jpeg"] = { 200, JPEG } }, function()
            return nil, "cannot decode"
        end)
        local b = book("1", "https://c.test/1.jpeg")
        covers:want({ b })
        clock:advance(1)
        expect(covers:sized(b, 120, 180)):to_be_nil()
    end)

    it("a picture too big in pixels is dropped", function()
        local function u16(n)
            return string.char(math.floor(n / 256) % 256, n % 256)
        end
        local huge = "\255\216\255\192" .. u16(17) .. "\8" .. u16(10) .. u16(5000) .. string.rep("j", 100)
        local covers, _, clock = make({ ["https://c.test/huge"] = { 200, huge } })
        local b = book("huge", "https://c.test/huge")
        covers:want({ b })
        clock:advance(1)
        expect(covers:path(b)):to_be_nil()
        expect(covers.known[b.ref]):to_be("failed")
    end)
end)
