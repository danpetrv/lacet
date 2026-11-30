local Pages = require("pereplet.core.pages")

describe("Pages", function()
    it("rows go onto pages of the given height, in order", function()
        expect(Pages.split({ 40, 40, 40, 40, 40 }, 100)):to_equal({ { 1, 2 }, { 3, 4 }, { 5 } })
        expect(Pages.split({ 40, 40 }, 100)):to_equal({ { 1, 2 } })
        expect(Pages.split({}, 100)):to_equal({ {} })
    end)

    it("a heading never ends a page: it goes over with the row after it", function()
        -- 1 row, 2 heading, 3 row: the heading would fit, its row would not.
        expect(Pages.split({ 50, 20, 50 }, 80, { [2] = true })):to_equal({ { 1 }, { 2, 3 } })
    end)

    it("a section going on to the next page has its heading again at the top", function()
        -- 1 heading, 2 row, 3 row, 4 heading, 5 row, 6 row: the second section breaks after 5.
        local sticky = { [1] = true, [4] = true }
        expect(Pages.split({ 20, 40, 40, 20, 40, 40 }, 120, sticky)):to_equal({ { 1, 2, 3 }, { 4, 5, 6 } })
        expect(Pages.split({ 20, 30, 20, 40, 40 }, 120, { [1] = true, [3] = true })):to_equal({
            { 1, 2, 3, 4 },
            { 3, 5 },
        })
        -- A page that begins with a heading of its own takes no other.
        expect(Pages.split({ 20, 90, 20, 40 }, 120, { [1] = true, [3] = true })):to_equal({
            { 1, 2 },
            { 3, 4 },
        })
    end)

    it("a row taller than a page has a page of its own", function()
        expect(Pages.split({ 30, 150, 30 }, 100)):to_equal({ { 1 }, { 2 }, { 3 } })
    end)

    it("the page shown stays within the pages there are", function()
        expect(Pages.clamp(5, 3)):to_be(3)
        expect(Pages.clamp(0, 3)):to_be(1)
        expect(Pages.clamp(nil, 3)):to_be(1)
        expect(Pages.clamp(2, 3)):to_be(2)
    end)
end)
