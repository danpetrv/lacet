local Sleep = require("pereplet.core.sleep")

local function has(list, x)
    for _, v in ipairs(list) do
        if v == x then
            return true
        end
    end
    return false
end

describe("Sleep", function()
    it("the book's cover stretched: the whole screen, no limit, nothing over it", function()
        local k = Sleep.koreader({ screen = "cover", fit = "stretch", cover = "/c/1.full.jpg" })
        expect(k.set.screensaver_type):to_be("document_cover")
        expect(k.set.screensaver_document_cover):to_be("/c/1.full.jpg")
        expect(k.set.screensaver_stretch_images):to_be(true)
        expect(has(k.del, "screensaver_stretch_limit_percentage")):to_be(true)
        expect(k.set.screensaver_show_message):to_be(false)
        expect(k.set.screensaver_img_background):to_be("white")
        expect(k.set.screensaver_delay):to_be("disable")
    end)

    it("the cover whole or filling the screen: KOReader keeps its proportions", function()
        for _, fit in ipairs({ "fit", "fill" }) do
            local k = Sleep.koreader({ screen = "cover", fit = fit, cover = "/c/1.jpg" })
            expect(k.set.screensaver_type):to_be("document_cover")
            expect(k.set.screensaver_document_cover):to_be("/c/1.jpg")
            expect(k.set.screensaver_stretch_images):to_be(false)
        end
    end)

    it("the page itself, Kindle's own screen, or no cover at all: KOReader draws nothing", function()
        for _, c in ipairs({
            { screen = "page", cover = "/c/1.jpg" },
            { screen = "kindle", cover = "/c/1.jpg" },
            { screen = "cover" },
        }) do
            local k = Sleep.koreader(c)
            expect(k.set.screensaver_type):to_be("disable")
            expect(k.set.screensaver_document_cover):to_be_nil()
            expect(k.set.screensaver_show_message):to_be(false)
            expect(k.set.screensaver_delay):to_be("disable")
        end
    end)

    it("an own picture, stretched a little at most; none there, the book's cover", function()
        local k = Sleep.koreader({ screen = "own", fit = "fit", cover = "/c/1.jpg", own = "/u/a.png" })
        expect(k.set.screensaver_type):to_be("document_cover")
        expect(k.set.screensaver_document_cover):to_be("/u/a.png")
        expect(k.set.screensaver_stretch_images):to_be(true)
        expect(k.set.screensaver_stretch_limit_percentage):to_be(8)
        k = Sleep.koreader({ screen = "own", fit = "stretch", cover = "/c/1.jpg" })
        expect(k.set.screensaver_document_cover):to_be("/c/1.jpg")
        expect(k.set.screensaver_stretch_images):to_be(true)
        expect(has(k.del, "screensaver_stretch_limit_percentage")):to_be(true)
    end)

    it("the newest picture in the folder; macOS's ._ files and other files are not pictures", function()
        expect(Sleep.latest({
            { path = "/u/a.jpg", time = 10 },
            { path = "/u/._b.png", time = 50 },
            { path = "/u/c.txt", time = 60 },
            { path = "/u/D.JPEG", time = 20 },
        })):to_be("/u/D.JPEG")
        expect(Sleep.latest({ { path = "/u/._a.jpg", time = 1 } })):to_be_nil()
        expect(Sleep.latest({})):to_be_nil()
        expect(Sleep.latest({ { path = "/u/x.Png", time = 1 } })):to_be("/u/x.Png")
    end)

    it("filling the screen: scaled up until both sides cover it, the window cut as chosen", function()
        -- 600×800 on 1072×1448: the height decides (1.81), the sides are cut evenly.
        local f = Sleep.fill(600, 800, 1072, 1448, "both")
        expect(f.w):to_be(1086)
        expect(f.h):to_be(1448)
        expect(f.x):to_be(7)
        expect(f.y):to_be(0)
        -- A tall one: the width decides; cut top and bottom, only the bottom, only the top.
        f = Sleep.fill(600, 1000, 1072, 1448, "both")
        expect(f.w):to_be(1072)
        expect(f.h):to_be(1787)
        expect(f.x):to_be(0)
        expect(f.y):to_be(169)
        expect(Sleep.fill(600, 1000, 1072, 1448, "bottom").y):to_be(0)
        expect(Sleep.fill(600, 1000, 1072, 1448, "top").y):to_be(339)
        -- A wide one: the sides go.
        f = Sleep.fill(1200, 600, 1072, 1448, "bottom")
        expect(f.h):to_be(1448)
        expect(f.w):to_be(2896)
        expect(f.x):to_be(912)
        expect(f.y):to_be(0)
        -- Exactly the screen's shape: nothing cut, no pixel too many.
        f = Sleep.fill(536, 724, 1072, 1448, "both")
        expect(f.w == 1072 and f.h == 1448 and f.x == 0 and f.y == 0):to_be(true)
    end)

    it("a value not on the list is the default", function()
        expect(Sleep.pick(Sleep.SCREENS, "own", "cover")):to_be("own")
        expect(Sleep.pick(Sleep.SCREENS, "random", "cover")):to_be("cover")
        expect(Sleep.pick(Sleep.FITS, nil, Sleep.DEFAULTS.fit)):to_be("stretch")
        expect(Sleep.pick(Sleep.REFRESH, -1, 6)):to_be(-1)
        expect(Sleep.pick(Sleep.REFRESH, 7, 6)):to_be(6)
    end)

    it("minutes before sleep: the nearest on the list to what KOReader keeps in seconds", function()
        local function m(seconds)
            return Sleep.MINUTES[Sleep.nearest(Sleep.MINUTES, seconds / 60)]
        end
        expect(m(900)):to_be(15)
        expect(m(1000)):to_be(15)
        expect(m(7200)):to_be(60)
        expect(m(60)):to_be(5)
    end)

    it("the choices read as the old app's", function()
        local labels = {}
        for _, s in ipairs(Sleep.SCREENS) do
            labels[#labels + 1] = s.label
        end
        expect(table.concat(labels, "|")):to_be(
            "Обложка книги|Своя картинка|Текущая страница|Заставка Kindle"
        )
        expect(Sleep.REFRESH[5].value):to_be(-1)
        expect(Sleep.REFRESH[6].label):to_be("Никогда")
        expect(Sleep.DEFAULTS.refresh):to_be(6)
    end)
end)
