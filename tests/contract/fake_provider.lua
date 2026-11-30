-- A provider kept in memory: proves the contract can be met, and stands in for real ones in tests.
local Book = require("pereplet.core.book")
local Catalog = require("pereplet.core.catalog")
local Err = require("pereplet.core.err")

local Fake = {}

function Fake.new(opts)
    opts = opts or {}
    local id = opts.id or "fake"
    local books = {}
    for i, title in ipairs(opts.titles or { "Первая", "Вторая", "Третья" }) do
        books[i] = assert(Book.new({ provider = id, id = tostring(i), title = title, access = "free" }))
    end
    local state = opts.signed_in == false and "signed_out" or "signed_in"
    local positions = {}
    local page = opts.page or 2

    local p = { id = id, title = opts.title or "Fake", badge = opts.badge or "F" }

    function p.account()
        return {
            state = function()
                return state
            end,
        }
    end

    -- Cursor is the index of the first item of the page.
    function p.library(cursor)
        local from = cursor or 1
        local items = {}
        for i = from, math.min(from + page - 1, #books) do
            items[#items + 1] = books[i]
        end
        local nxt = from + page <= #books and from + page or nil
        return { items = items, next = nxt }
    end

    function p.search(query)
        local items = {}
        for _, b in ipairs(books) do
            if b.title:find(query, 1, true) then
                items[#items + 1] = b
            end
        end
        items[#items + 1] =
            assert(Catalog.link({ kind = "author", provider = id, id = "a1", title = "Автор" }))
        return { items = items, total = #items }
    end

    function p.showcase()
        return { sections = { { id = "all", title = "Всё", items = books } } }
    end

    function p.book(book_id)
        local b = books[tonumber(book_id)]
        if not b then
            return nil, Err.new("not_found", "fake: no book " .. tostring(book_id))
        end
        return {
            book = b,
            annotation = "О книге.",
            authors = { { id = "a1", name = "Автор" } },
            readable = true,
        }
    end

    function p.open(book_id)
        return { kind = "file", url = "https://example.invalid/" .. book_id .. ".epub" }
    end

    function p.pull_position(book_id)
        local pos = positions[book_id]
        return pos and { start = pos.start, percent = pos.percent } or nil
    end

    function p.push_position(book_id, position)
        positions[book_id] = position
        return true
    end

    p.capabilities = { showcase = true }
    return p
end

return Fake
