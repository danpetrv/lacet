local PlatformSleep = require("pereplet.platform.sleep")

-- KOReader's settings, as far as sleep needs them.
local function settings(init)
    local s = { data = init or {} }
    function s:readSetting(k)
        return self.data[k]
    end
    function s:saveSetting(k, v)
        self.data[k] = v
    end
    function s:delSetting(k)
        self.data[k] = nil
    end
    return s
end

-- A device whose supportsScreensaver lives on its class, as KOReader's Kindle has it.
local function device(into)
    local Class = {}
    Class.__index = Class
    function Class:supportsScreensaver()
        return true
    end
    local seen = {}
    function Class:intoScreenSaver()
        seen[#seen + 1] = "into:" .. tostring(self:supportsScreensaver())
        if into then
            into()
        end
    end
    function Class:outofScreenSaver()
        seen[#seen + 1] = "out:" .. tostring(self:supportsScreensaver())
    end
    return setmetatable({}, Class), seen
end

describe("PlatformSleep", function()
    it("Kindle's own sleep screen: KOReader is told it has none, only while that is wanted", function()
        local wanted = false
        local d, seen = device()
        PlatformSleep.kindle_wrap(d, function()
            return wanted
        end)
        d:intoScreenSaver()
        d:outofScreenSaver()
        wanted = true
        d:intoScreenSaver()
        -- What was decided going to sleep holds waking up.
        wanted = false
        d:outofScreenSaver()
        -- And the other way round.
        d:intoScreenSaver()
        wanted = true
        d:outofScreenSaver()
        expect(seen):to_equal({ "into:true", "out:true", "into:false", "out:false", "into:true", "out:true" })
        expect(d:supportsScreensaver()):to_be(true)
        expect(rawget(d, "supportsScreensaver")):to_be_nil()
    end)

    it("the device's answer comes back even when KOReader's call fails, and the error goes on", function()
        local d = device(function()
            error("boom")
        end)
        PlatformSleep.kindle_wrap(d, function()
            return true
        end)
        local ok, err = pcall(d.intoScreenSaver, d)
        expect(ok):to_be(false)
        expect(tostring(err):find("boom", 1, true) ~= nil):to_be(true)
        expect(d:supportsScreensaver()):to_be(true)
        expect(rawget(d, "supportsScreensaver")):to_be_nil()
    end)

    it("a choice that cannot be read does not stop the sleep: KOReader's own way then", function()
        local d, seen = device()
        PlatformSleep.kindle_wrap(d, function()
            error("settings broken")
        end)
        d:intoScreenSaver()
        d:outofScreenSaver()
        expect(seen):to_equal({ "into:true", "out:true" })
    end)

    it("apply writes KOReader's keys for the choice and removes the ones it must not have", function()
        local s = settings({ screensaver_stretch_limit_percentage = 20, screensaver_show_message = true })
        PlatformSleep.apply(s, { screen = "cover", fit = "stretch", cover = "/c/1.jpg" })
        expect(s.data.screensaver_type):to_be("document_cover")
        expect(s.data.screensaver_document_cover):to_be("/c/1.jpg")
        expect(s.data.screensaver_stretch_images):to_be(true)
        expect(s.data.screensaver_stretch_limit_percentage):to_be_nil()
        expect(s.data.screensaver_show_message):to_be(false)
        PlatformSleep.apply(s, { screen = "page", cover = "/c/1.jpg" })
        expect(s.data.screensaver_type):to_be("disable")
    end)

    it("the choice from our settings: unknown values are defaults, a cover gone from disk is none", function()
        local files = { ["/c/1.jpg"] = true }
        local fs = {
            exists = function(_, p)
                return files[p] == true
            end,
        }
        local c = PlatformSleep.choice(
            settings({ pereplet_last_cover = "/c/1.jpg", pereplet_sleep_screen = "x" }),
            fs
        )
        expect(c.screen):to_be("cover")
        expect(c.fit):to_be("stretch")
        expect(c.crop):to_be("both")
        expect(c.cover):to_be("/c/1.jpg")
        c = PlatformSleep.choice(
            settings({ pereplet_last_cover = "/c/2.jpg", pereplet_sleep_cover_fit = "fill" }),
            fs
        )
        expect(c.cover):to_be_nil()
        expect(c.fit):to_be("fill")
    end)

    it("a book opened: its big cover if it is here, else the small one, and the big one fetched", function()
        local s = settings()
        local fetched, done = 0, {}
        local covers = {
            full = nil,
            full_path = function(self)
                return self.full
            end,
            path = function(_, b)
                return "/c/" .. b.id .. ".jpg"
            end,
            fetch_full = function(_, b, cb)
                fetched = fetched + 1
                done[b.id] = cb
            end,
        }
        local online = false
        local sleep = PlatformSleep.new({
            app = { covers = covers },
            settings = s,
            online = function()
                return online
            end,
        })
        local book = { ref = "yandex:b", provider = "yandex", id = "b" }
        sleep:book_opened(book)
        expect(s.data.pereplet_last_cover):to_be("/c/b.jpg")
        expect(fetched):to_be(0)
        online = true
        sleep:book_opened(book)
        expect(fetched):to_be(1)
        done.b("/c/b.full.jpg")
        expect(s.data.pereplet_last_cover):to_be("/c/b.full.jpg")
        -- Another book opened before the big cover came: that one stays.
        sleep:book_opened(book)
        sleep:book_opened({ ref = "yandex:o", provider = "yandex", id = "o" })
        done.b("/c/b.full.jpg")
        expect(s.data.pereplet_last_cover):to_be("/c/o.jpg")
        -- No big cover to be had: the small one stays.
        done.o(nil, { kind = "server" })
        expect(s.data.pereplet_last_cover):to_be("/c/o.jpg")
        covers.full = "/c/b.full.png"
        sleep:book_opened(book)
        expect(s.data.pereplet_last_cover):to_be("/c/b.full.png")
    end)
end)
