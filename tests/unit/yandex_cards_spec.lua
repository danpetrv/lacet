local Cards = require("pereplet.providers.yandex.cards")

local function card(over)
    local c = {
        uuid = "card-1",
        state = "reading",
        progress = 17,
        accessed_at = 1764400000,
        book = {
            uuid = "book-1",
            title = "Анна Каренина",
            authors = "Лев Толстой",
            authors_objects = { { uuid = "a1", name = "Лев Толстой" } },
            cover = {
                small = "https://api.bookmate.ru/assets/c-small.jpeg",
                large = "https://api.bookmate.ru/assets/c-large.jpeg",
            },
            source_type = "html",
        },
    }
    for k, v in pairs(over or {}) do
        c[k] = v
    end
    return c
end

describe("Yandex cards to books", function()
    it("maps every field", function()
        local b = assert(Cards.to_book(card()))
        expect(b.ref):to_be("yandex:book-1")
        expect(b.provider):to_be("yandex")
        expect(b.id):to_be("book-1")
        expect(b.title):to_be("Анна Каренина")
        expect(b.authors):to_equal({ { name = "Лев Толстой", ref = "yandex:author:a1" } })
        expect(b.cover.url):to_be("https://api.bookmate.ru/assets/c-large.jpeg")
        expect(b.kind):to_be("book")
        expect(b.access):to_be("subscription")
        expect(b.shelf_state):to_be("reading")
        expect(b.progress):to_equal({ percent = 17 })
        expect(b.read_at):to_be(1764400000)
        expect(b.in_library):to_be(true)
        expect(b.extra):to_equal({ card = "card-1" })
    end)

    it("authors from the plain string when there are no objects", function()
        local c = card()
        c.book.authors_objects = nil
        c.book.authors = "Илья Ильф, Евгений Петров"
        expect(assert(Cards.to_book(c)).authors):to_equal({
            { name = "Илья Ильф" },
            { name = "Евгений Петров" },
        })
        c.book.authors = nil
        expect(assert(Cards.to_book(c)).authors):to_equal({})
    end)

    it("the small cover when there is no large one, none when neither", function()
        local c = card()
        c.book.cover = { small = "https://x/s.jpeg" }
        expect(assert(Cards.to_book(c)).cover.url):to_be("https://x/s.jpeg")
        c.book.cover = nil
        expect(assert(Cards.to_book(c)).cover):to_be_nil()
    end)

    it("big covers for the sleep screen, the best first: the original beside each one", function()
        local b = assert(Cards.to_book(card()))
        expect(b.cover.full):to_equal({
            "https://api.bookmate.ru/assets/c-original.jpeg",
            "https://api.bookmate.ru/assets/c-ipad.jpeg",
            "https://api.bookmate.ru/assets/c-large.jpeg",
            "https://api.bookmate.ru/assets/c-small.jpeg",
        })
        local c = card()
        c.book.cover = { small = "https://x/b/s-small.png" }
        expect(assert(Cards.to_book(c)).cover.full):to_equal({
            "https://x/b/s-original.png",
            "https://x/b/s-ipad.png",
            "https://x/b/s-small.png",
        })
        -- A name with no size in it: only what was given.
        c.book.cover = { large = "https://x/plain.jpeg", small = "https://x/plain.jpeg" }
        expect(assert(Cards.to_book(c)).cover.full):to_equal({ "https://x/plain.jpeg" })
    end)

    it("covers as Yandex names them live (2026-12-01): -ipad and -thumb with ?image_hash=", function()
        local c = card()
        local at = "https://api.bookmate.ru/assets/books-covers/9c/67/"
        c.book.cover = {
            large = at .. "ONDR2dl6-ipad.jpeg?image_hash=8fbb",
            small = at .. "ONDR2dl6-thumb.jpeg?image_hash=bb5d",
        }
        local b = assert(Cards.to_book(c))
        expect(b.cover.url):to_be(at .. "ONDR2dl6-ipad.jpeg?image_hash=8fbb")
        expect(b.cover.full):to_equal({
            at .. "ONDR2dl6-original.jpeg",
            at .. "ONDR2dl6-ipad.jpeg?image_hash=8fbb",
            at .. "ONDR2dl6-thumb.jpeg?image_hash=bb5d",
        })
    end)

    it("shelf states", function()
        expect(assert(Cards.to_book(card({ state = "finished", progress = 100 }))).shelf_state):to_be(
            "finished"
        )
        expect(assert(Cards.to_book(card({ state = "pending", progress = 0 }))).shelf_state):to_be("want")
        expect(assert(Cards.to_book(card({ state = "something new", progress = 0 }))).shelf_state):to_be(
            "want"
        )
    end)

    it("pending with progress is reading: begun here, still pending at Yandex", function()
        expect(assert(Cards.to_book(card({ state = "pending", progress = 8 }))).shelf_state):to_be("reading")
    end)

    it("a serial is a serial; its episodes are hidden", function()
        local s = card()
        s.book.source_type = "serial"
        expect(assert(Cards.to_book(s)).kind):to_be("serial")
        local e = card()
        e.book.source_type = "serial_episode"
        e.book.parent_uuid = "book-0"
        local b, err = Cards.to_book(e)
        expect(b):to_be_nil()
        expect(err):to_be_nil()
    end)

    it("progress kept within 0..100, absent when the card has none", function()
        expect(assert(Cards.to_book(card({ progress = 140 }))).progress):to_equal({ percent = 100 })
        expect(assert(Cards.to_book(card({ progress = -3 }))).progress):to_equal({ percent = 0 })
        local c = card()
        c.progress = nil
        c.accessed_at = nil
        local b = assert(Cards.to_book(c))
        expect(b.progress):to_be_nil()
        expect(b.read_at):to_be_nil()
    end)

    it("a card without a book or a title is an error value", function()
        local _, err = Cards.to_book({ uuid = "c" })
        expect(err.kind):to_be("invalid")
        local c = card()
        c.book.title = nil
        local _, err2 = Cards.to_book(c)
        expect(err2.kind):to_be("invalid")
        local _, err3 = Cards.to_book("nonsense")
        expect(err3.kind):to_be("invalid")
    end)
end)
