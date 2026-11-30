local Catalog = require("pereplet.core.catalog")
local Book = require("pereplet.core.book")
local Err = require("pereplet.core.err")

describe("Catalog.link", function()
    it("test_link_ref: joins provider, kind and id", function()
        local l = assert(Catalog.link({
            kind = "author",
            provider = "yandex",
            id = "a1",
            title = "Лю Цысинь",
            subtitle = "Автор · 14 произведений",
            cover = { url = "https://example.invalid/a1.jpg" },
        }))
        expect(l.ref):to_be("yandex:author:a1")
        expect(l.kind):to_be("author")
        expect(l.title):to_be("Лю Цысинь")
        expect(l.subtitle):to_be("Автор · 14 произведений")
        expect(l.cover.url):to_be("https://example.invalid/a1.jpg")
    end)

    it("test_link_requires_title: no title, no link", function()
        local l, err = Catalog.link({ kind = "series", provider = "yandex", id = "s1" })
        expect(l):to_be_nil()
        expect(Err.is(err)):to_be(true)
        expect(err.kind):to_be("invalid")
        l = Catalog.link({ kind = "series", provider = "yandex", id = "s1", title = "" })
        expect(l):to_be_nil()
    end)

    it("knows only authors, series and serials", function()
        local l, err = Catalog.link({ kind = "shelf", provider = "yandex", id = "x", title = "Полка" })
        expect(l):to_be_nil()
        expect(err.kind):to_be("invalid")
        for _, kind in ipairs({ "author", "series", "serial" }) do
            expect(Catalog.link({ kind = kind, provider = "yandex", id = "x", title = "T" }).kind):to_be(kind)
        end
    end)

    it("needs a provider and an id", function()
        expect(Catalog.link({ kind = "author", id = "x", title = "T" })):to_be_nil()
        expect(Catalog.link({ kind = "author", provider = "yandex", title = "T" })):to_be_nil()
    end)

    it("is_link tells links from books", function()
        local l = assert(Catalog.link({ kind = "serial", provider = "yandex", id = "x", title = "T" }))
        local b = assert(Book.new({ provider = "yandex", id = "b", title = "Книга" }))
        expect(Catalog.is_link(l)):to_be(true)
        expect(Catalog.is_link(b)):to_be(false)
        expect(Catalog.is_link(nil)):to_be(false)
        expect(Catalog.is_link("yandex:author:x")):to_be(false)
    end)
end)
