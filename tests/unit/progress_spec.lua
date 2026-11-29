local Progress = require("pereplet.core.progress")

local function both(format, info, long)
    local left, right = Progress.text(format, info, long)
    return { left, right }
end

describe("Progress", function()
    local info = { ratio = 0.16, page = 5, pages = 120, chapter_left = 3 }

    it("every format, short and long", function()
        expect(both("percent", info)):to_equal({ "16%" })
        expect(both("percent", info, true)):to_equal({ "16% от всей книги" })
        expect(both("page", info)):to_equal({ "5" })
        expect(both("page", info, true)):to_equal({ "Страница 5" })
        expect(both("page_of", info)):to_equal({ "5 из 120" })
        expect(both("chapter", info)):to_equal({ "До конца главы: 3 стр.", "16%" })
        expect(both("book", info)):to_equal({ "До конца книги: 115 стр.", "16%" })
    end)

    it("without pages (stubs) or a chapter count: the percent", function()
        local bare = { ratio = 0.5 }
        for _, f in ipairs(Progress.FORMATS) do
            expect(both(f, bare)):to_equal({ "50%" })
        end
        expect(both("chapter", { ratio = 0.5, page = 1, pages = 2 })):to_equal({ "50%" })
    end)

    it("the percent is rounded down; the last page is 100%", function()
        expect(Progress.text("percent", { ratio = 0.996 })):to_be("99%")
        expect(Progress.text("percent", { ratio = 1 })):to_be("100%")
        expect(Progress.text("percent", { ratio = 0 })):to_be("0%")
    end)

    it("next goes round", function()
        expect(Progress.next("percent")):to_be("page")
        expect(Progress.next("book")):to_be("percent")
        expect(Progress.next("nonsense")):to_be("percent")
    end)

    it("test_place_with_stubs", function()
        expect(Progress.place({ page = 30, pages = 120 })):to_be(0.25)
        -- With stubs pages say little: chapters count.
        expect(Progress.place({ page = 30, pages = 40, fragment = 3, fragments = 9, stubs = true })):to_be(
            2 / 9
        )
        expect(Progress.place({ pages = 0 })):to_be(0)
    end)
end)
