local Shelves = require("pereplet.core.shelves")

local function b(id, state, read_at)
    return { ref = "p:" .. id, id = id, title = "T" .. id, shelf_state = state, read_at = read_at }
end

local function ids(list)
    local out = {}
    for i, x in ipairs(list) do
        out[i] = x.id
    end
    return out
end

describe("Shelves", function()
    it("Читаю: books being read, the latest first", function()
        local s = Shelves.of({
            b("1", "reading", 10),
            b("2", "want", 50),
            b("3", "reading", 30),
            b("4", "finished", 40),
        })
        expect(ids(s.reading)):to_equal({ "3", "1" })
    end)

    it("Все книги: every book, the latest read first, never read at the end", function()
        local s = Shelves.of({
            b("1", "reading", 10),
            b("2", "want"),
            b("3", "reading", 30),
            b("4", "finished", 40),
        })
        expect(ids(s.all)):to_equal({ "4", "3", "1", "2" })
    end)

    it("Прочитанные: the finished ones", function()
        local s = Shelves.of({ b("1", "finished", 10), b("2", "want"), b("3", "finished", 30) })
        expect(ids(s.finished)):to_equal({ "3", "1" })
    end)

    it("the same time or none: by title, so the order does not jump", function()
        local s = Shelves.of({ b("2", "want"), b("1", "want"), b("3", "want", 5) })
        expect(ids(s.all)):to_equal({ "3", "1", "2" })
    end)

    it("no books, empty shelves", function()
        expect(Shelves.of({})):to_equal({ reading = {}, all = {}, finished = {} })
    end)

    it("does not reorder the list it was given", function()
        local list = { b("1", "want", 1), b("2", "want", 2) }
        Shelves.of(list)
        expect(ids(list)):to_equal({ "1", "2" })
    end)
end)
