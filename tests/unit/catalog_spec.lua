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

describe("Catalog.plain", function()
    it("paragraphs become blank lines, tags go, entities are letters", function()
        local s = Catalog.plain(
            "<p>Пьесы: «Сад»,&nbsp;«Три&nbsp;сестры».</p>\n<p>С <em>комментариями</em> &amp; письмами.</p>"
        )
        expect(s):to_be(
            "Пьесы: «Сад»,\194\160«Три\194\160сестры».\n\nС комментариями & письмами."
        )
    end)

    it("br is a line break, runs of spaces are one", function()
        expect(Catalog.plain("Раз<br/>два   три\n\tчетыре")):to_be(
            "Раз\nдва три четыре"
        )
    end)

    it("numeric entities and the usual named ones", function()
        expect(Catalog.plain("&#171;А&#187; &#x2014; &laquo;Б&raquo; &mdash; &lt;В&gt; &quot;Г&quot;")):to_be(
            '«А» — «Б» — <В> "Г"'
        )
    end)

    it("plain text keeps its lines (Yandex's annotations, live 2026-12-01)", function()
        local s = Catalog.plain(
            "— Как\194\160фамилия знахаря?  Забыл…\n— Кобылин?\n\n\n\nКонец "
        )
        expect(s):to_be(
            "— Как\194\160фамилия знахаря? Забыл…\n— Кобылин?\n\nКонец"
        )
    end)

    it("nothing for nothing", function()
        expect(Catalog.plain(nil)):to_be_nil()
        expect(Catalog.plain("  <p> </p> ")):to_be_nil()
    end)
end)

describe("Catalog.count", function()
    it("russian plural forms", function()
        local function c(n)
            return Catalog.count(n, "книга", "книги", "книг")
        end
        expect(c(1)):to_be("1 книга")
        expect(c(3)):to_be("3 книги")
        expect(c(5)):to_be("5 книг")
        expect(c(11)):to_be("11 книг")
        expect(c(14)):to_be("14 книг")
        expect(c(21)):to_be("21 книга")
        expect(c(22)):to_be("22 книги")
        expect(c(112)):to_be("112 книг")
    end)
end)
