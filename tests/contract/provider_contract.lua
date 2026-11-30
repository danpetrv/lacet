-- What every provider must do. Each provider's spec calls this with a function that makes
-- a fresh, signed-in provider (backed by recorded answers or a mock server).
-- opts.positions = false: the provider does not keep positions yet.
-- opts.ctx(book): what the app knows of a book for its positions ({ extra, state, finished }).
-- opts.position: a point in the provider's own form (an EPUB CFI by default).
local Book = require("pereplet.core.book")
local Err = require("pereplet.core.err")
local Provider = require("pereplet.core.provider")

return function(make_provider, opts)
    opts = opts or {}
    it("has every required field", function()
        local ok, missing = Provider.check(make_provider())
        expect(ok):to_be(true)
        expect(missing):to_be_nil()
    end)

    it("declares only known capabilities", function()
        local known = {}
        for _, c in ipairs(Provider.CAPABILITIES) do
            known[c] = true
        end
        for c in pairs(make_provider().capabilities or {}) do
            expect(known[c] and c):to_be(c)
        end
    end)

    it("pages the library with a cursor, items are its own valid books", function()
        local p = make_provider()
        local seen, cursor, pages = {}, nil, 0
        repeat
            local res, err = p.library(cursor)
            expect(err):to_be_nil()
            expect(type(res.items)):to_be("table")
            for _, b in ipairs(res.items) do
                expect(b.provider):to_be(p.id)
                expect(b.ref):to_be(Book.ref(p.id, b.id))
                expect(seen[b.ref]):to_be_nil()
                seen[b.ref] = true
            end
            cursor, pages = res.next, pages + 1
        until not cursor or pages > 100
        expect(pages <= 100):to_be(true)
    end)

    it("search answers with books or an error value, never throws", function()
        local p = make_provider()
        local ok, res, err = pcall(p.search, "а")
        expect(ok):to_be(true)
        if res then
            expect(type(res.items)):to_be("table")
        else
            expect(Err.is(err)):to_be(true)
        end
    end)

    if opts.positions == false then
        return
    end

    it("keeps a pushed position", function()
        local p = make_provider()
        local first = p.library().items[1]
        local ctx = opts.ctx and opts.ctx(first) or { extra = first.extra }
        local position = {
            percent = 42,
            start = opts.position or "/6/4!/2/4/2/1:0",
            end_ = opts.position or "/6/4!/2/4/4/1:0",
            read_at = 1764500000,
            session = "1f0c2a4e-1b2c-4d3e-8f40-5a6b7c8d9e0f",
            timespent_ms = 30000,
        }
        expect(p.push_position(first.id, position, ctx)):to_be(true)
        local got = assert(p.pull_position(first.id, ctx))
        expect(got.percent):to_be(42)
        expect(got.start):to_be(opts.position or "/6/4!/2/4/2/1:0")
    end)
end
