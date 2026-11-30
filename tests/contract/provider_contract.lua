-- What every provider must do. Each provider's spec calls this with a function that makes
-- a fresh, signed-in provider (backed by recorded answers or a mock server).
-- opts.positions = false: the provider does not keep positions yet.
-- opts.ctx(book): what the app knows of a book for its positions ({ extra, state, finished }).
-- opts.position: a point in the provider's own form (an EPUB CFI by default).
local Book = require("pereplet.core.book")
local Catalog = require("pereplet.core.catalog")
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

    -- A list page: items are this provider's books or links, next is a cursor or nil.
    local function a_page(p, res)
        expect(type(res.items)):to_be("table")
        for _, x in ipairs(res.items) do
            expect(x.provider):to_be(p.id)
            if Catalog.is_link(x) then
                expect(x.ref):to_be(p.id .. ":" .. x.kind .. ":" .. x.id)
            else
                expect(x.ref):to_be(Book.ref(p.id, x.id))
            end
        end
        expect(res.total == nil or type(res.total) == "number"):to_be(true)
        expect(res.others == nil or res.others == true or type(res.others) == "number"):to_be(true)
    end

    it("search answers with books and links or an error value, never throws", function()
        local p = make_provider()
        local ok, res, err = pcall(p.search, "а")
        expect(ok):to_be(true)
        if res then
            a_page(p, res)
        else
            expect(Err.is(err)):to_be(true)
        end
    end)

    it("showcase answers with sections of books or an error value, never throws", function()
        local p = make_provider()
        if not Provider.can(p, "showcase") then
            expect(p.showcase == nil or type(p.showcase) == "function"):to_be(true)
            return
        end
        local ok, res, err = pcall(p.showcase)
        expect(ok):to_be(true)
        if not res then
            expect(Err.is(err)):to_be(true)
            return
        end
        expect(type(res.sections)):to_be("table")
        for _, s in ipairs(res.sections) do
            expect(type(s.id)):to_be("string")
            expect(type(s.title)):to_be("string")
            a_page(p, s)
            for _, b in ipairs(s.items) do
                expect(Catalog.is_link(b)):to_be(false)
            end
        end
        expect(res.note == nil or type(res.note) == "string"):to_be(true)
    end)

    it("book answers with the card's details or an error value, never throws", function()
        local p = make_provider()
        local first = p.library().items[1]
        local ok, d, err = pcall(p.book, first.id)
        expect(ok):to_be(true)
        if not d then
            expect(Err.is(err)):to_be(true)
            return
        end
        expect(d.book.ref):to_be(Book.ref(p.id, first.id))
        expect(type(d.readable)):to_be("boolean")
        expect(d.annotation == nil or type(d.annotation) == "string"):to_be(true)
        expect(type(d.authors)):to_be("table")
        for _, a in ipairs(d.authors) do
            expect(type(a.id)):to_be("string")
            expect(type(a.name)):to_be("string")
        end
        expect(d.series == nil or type(d.series.id) == "string"):to_be(true)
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
