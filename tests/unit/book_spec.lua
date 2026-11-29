local Book = require("pereplet.core.book")
local Err = require("pereplet.core.err")

describe("Book refs", function()
    it("joins provider and id", function()
        expect(Book.ref("litres", "24427853")):to_be("litres:24427853")
    end)

    it("splits at the first colon, so ids may contain colons", function()
        local p, id = Book.parse_ref("yandex:abc:def")
        expect(p):to_be("yandex")
        expect(id):to_be("abc:def")
    end)

    it("parse ref rejects no colon", function()
        expect(Book.parse_ref("litres")):to_be_nil()
        expect(Book.parse_ref(":123")):to_be_nil()
        expect(Book.parse_ref("litres:")):to_be_nil()
        expect(Book.parse_ref(nil)):to_be_nil()
    end)
end)

describe("Book.new", function()
    local function valid()
        return {
            provider = "litres",
            id = "1",
            title = "Задача трех тел",
            kind = "book",
            access = "subscription",
        }
    end

    it("builds a book with its ref", function()
        local b = assert(Book.new(valid()))
        expect(b.ref):to_be("litres:1")
        expect(b.title):to_be("Задача трех тел")
        expect(b.authors):to_equal({})
        expect(b.in_library):to_be(false)
        expect(b.downloaded):to_be(false)
        expect(b.read_at):to_be_nil()
    end)

    it("keeps when it was last read and whether it is on the device", function()
        local f = valid()
        f.read_at, f.downloaded = 1764400000, true
        local b = assert(Book.new(f))
        expect(b.read_at):to_be(1764400000)
        expect(b.downloaded):to_be(true)
        f.read_at = "yesterday"
        local bad, err = Book.new(f)
        expect(bad):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)

    it("defaults kind to book", function()
        local f = valid()
        f.kind = nil
        expect(assert(Book.new(f)).kind):to_be("book")
    end)

    it("requires provider, id and title", function()
        for _, k in ipairs({ "provider", "id", "title" }) do
            local f = valid()
            f[k] = nil
            local b, err = Book.new(f)
            expect(b):to_be_nil()
            expect(Err.is(err)):to_be(true)
            expect(err.kind):to_be("invalid")
            expect(err.detail:find(k, 1, true) ~= nil):to_be(true)
        end
    end)

    it("book rejects unknown access", function()
        local f = valid()
        f.access = "rented"
        local b, err = Book.new(f)
        expect(b):to_be_nil()
        expect(err.detail:find("access", 1, true) ~= nil):to_be(true)
    end)

    it("rejects unknown kind and shelf state", function()
        local f = valid()
        f.kind = "audiobook"
        expect((Book.new(f))):to_be_nil()
        f = valid()
        f.shelf_state = "later"
        expect((Book.new(f))):to_be_nil()
    end)

    it("accepts every allowed access and shelf state", function()
        for _, a in ipairs({ "subscription", "owned", "purchase_only", "free", "unavailable" }) do
            local f = valid()
            f.access = a
            expect((Book.new(f))):to_be_truthy()
        end
        for _, s in ipairs({ "reading", "want", "finished" }) do
            local f = valid()
            f.shelf_state = s
            expect((Book.new(f))):to_be_truthy()
        end
    end)

    it("refuses a provider name with a colon, which would break refs", function()
        local f = valid()
        f.provider = "a:b"
        expect((Book.new(f))):to_be_nil()
    end)
end)
