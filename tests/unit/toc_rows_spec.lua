local TocRows = require("pereplet.core.toc_rows")

local function toc()
    return {
        { title = "Лю Цысинь. Темный лес", page = 3, depth = 1 },
        { title = "Предисловие переводчика", page = 7, depth = 2 },
        { title = "Пролог", page = 12, depth = 1 },
        { title = "Часть I", page = 37, depth = 1 },
        { title = "Глубоко", page = 40, depth = 6 },
        { title = "Часть II", page = 426, depth = 1 },
    }
end

describe("TocRows", function()
    it("test_toc_rows: depth at most 4, the current one is the last begun", function()
        local rows = TocRows.of(toc(), 100, "Книга")
        expect(#rows):to_be(6)
        expect(rows[2].depth):to_be(2)
        expect(rows[5].depth):to_be(4)
        local current = {}
        for i, r in ipairs(rows) do
            if r.current then
                current[#current + 1] = i
            end
        end
        expect(current):to_equal({ 5 })
        expect(rows[1]):to_equal({
            title = "Лю Цысинь. Темный лес",
            page = 3,
            depth = 1,
            current = false,
            index = 1,
        })
    end)

    it("before the first entry nothing is current; on its page it is", function()
        local rows = TocRows.of(toc(), 1, "Книга")
        for _, r in ipairs(rows) do
            expect(r.current):to_be(false)
        end
        expect(TocRows.of(toc(), 3, "Книга")[1].current):to_be(true)
    end)

    it("an empty table of contents: one row, the book itself", function()
        expect(TocRows.of({}, 5, "Маяк")):to_equal({
            { title = "Маяк", page = 1, depth = 1, current = true, index = 0 },
        })
        expect(TocRows.of(nil, 5, "Маяк")[1].title):to_be("Маяк")
    end)

    it("the list page that holds the current row", function()
        local rows = TocRows.of(toc(), 430, "Книга")
        expect(TocRows.page_of(rows, 4)):to_be(2)
        expect(TocRows.page_of(rows, 10)):to_be(1)
        expect(TocRows.page_of(TocRows.of(toc(), 1, "Книга"), 4)):to_be(1)
    end)

    it("an entry without a title shows a dash", function()
        expect(TocRows.of({ { title = "  ", page = 1, depth = 1 } }, 1, "Книга")[1].title):to_be("–")
    end)
end)
