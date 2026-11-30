local Fb3Positions = require("pereplet.app.fb3_positions")
local Path = require("pereplet.core.fb3.path")
local Positions = require("pereplet.app.positions")
local fixtures = require("support.fixtures")

local CH5 = "/FictionBook/body[1]/section[4]/section[2]/"

local function index()
    return assert(Path.index(fixtures.read("litres/book/fb3/body.xml")))
end

-- What app/positions needs of app/books for a one-file book.
local function books(idx)
    return {
        meta = function()
            return { format = "file", provider = "litres", id = "9001", version = 90011, ext = "fb3" }
        end,
        index = function()
            return idx
        end,
    }
end

describe("FB3 positions", function()
    it("test_fb3_point_from_xpointer", function()
        local p = Positions.for_book(books(index()), "litres:9001")
        expect(p.to_point(CH5 .. "p[38]/text().5", CH5 .. "p[40]/text().12")):to_equal({
            start = "/1/5/3/41/1.5",
            end_ = "/1/5/3/43/1.12",
        })
        -- the last page: no next one
        expect(p.to_point(CH5 .. "p[38]/text().5", nil)):to_equal({
            start = "/1/5/3/41/1.5",
            end_ = "/1/5/3/41/1.5",
        })
        -- in the notes, or nowhere
        expect(p.to_point("/FictionBook/body[2]/section/p/text().0", nil)):to_be_nil()
        expect(p.to_point("rubbish", nil)):to_be_nil()
    end)

    it("test_fb3_xpointer_from_point", function()
        local p = Positions.for_book(books(index()), "litres:9001")
        expect(p.to_xpointer("/1/5/3/82/1.55")):to_be(CH5 .. "p[79]/text().55")
        expect(p.to_xpointer("/1/5/3/999/1.0")):to_be_nil()
    end)

    it("test_far_percent_goes_by_percent", function()
        local idx = index()
        -- the path's place is at 40% of the pages
        local ratio = function()
            return 0.40
        end
        -- close enough: the path, to the letter
        expect(Fb3Positions.target(idx, { start = "/1/5/3/82/1.55", percent = 52 }, ratio)):to_equal({
            xp = CH5 .. "p[79]/text().55",
        })
        -- more than 15 points apart: another edition's path; the percent
        expect(Fb3Positions.target(idx, { start = "/1/5/3/82/1.55", percent = 77.8 }, ratio)):to_equal({
            percent = 77.8,
        })
        -- a path that is not in this book
        expect(Fb3Positions.target(idx, { start = "/1/5/3/999/1.0", percent = 30 }, ratio)):to_equal({
            percent = 30,
        })
        -- no percent to check against: the path
        expect(Fb3Positions.target(idx, { start = "/1/5/3/82/1.55" }, ratio)):to_equal({
            xp = CH5 .. "p[79]/text().55",
        })
        -- nothing usable
        expect(Fb3Positions.target(idx, { start = "/1/5/3/999/1.0" }, ratio)):to_be_nil()
        expect(Fb3Positions.target(nil, { start = "/1/5/3/82/1.55", percent = 3 }, ratio)):to_equal({
            percent = 3,
        })
    end)

    it("there: a place in the reader for the service's position", function()
        local idx = index()
        local doc = {
            getPageCount = function()
                return 200
            end,
            getPageFromXPointer = function(_, xp)
                return xp == CH5 .. "p[79]/text().55" and 80 or 1
            end,
            getPageXPointer = function(_, page)
                return "page:" .. page
            end,
            isXPointerInDocument = function()
                return true
            end,
        }
        local p = Positions.for_book(books(idx), "litres:9001")
        expect(p.there({ start = "/1/5/3/82/1.55", percent = 40 }, doc)):to_be(CH5 .. "p[79]/text().55")
        expect(p.there({ start = "/1/5/3/82/1.55", percent = 77.8 }, doc)):to_be("page:156")
        expect(p.there({ start = "/1/5/3/999/1.0", percent = 0 }, doc)):to_be("page:1")
        expect(p.there({ start = "/1/5/3/999/1.0" }, doc)):to_be_nil()
    end)

    it("a path the index has but crengine's document does not: the percent", function()
        local doc = {
            getPageCount = function()
                return 200
            end,
            getPageFromXPointer = function()
                return 80
            end,
            getPageXPointer = function(_, page)
                return "page:" .. page
            end,
            isXPointerInDocument = function()
                return false
            end,
        }
        local p = Positions.for_book(books(index()), "litres:9001")
        expect(p.there({ start = "/1/5/3/82/1.55", percent = 40 }, doc)):to_be("page:80")
        expect(p.there({ start = "/1/5/3/82/1.55" }, doc)):to_be_nil()
    end)

    it("a book with no index yet gives no points", function()
        local p = Positions.for_book(books(nil), "litres:9001")
        expect(p.to_point(CH5 .. "p[38]/text().5")):to_be_nil()
        expect(p.to_xpointer("/1/5/3/82/1.55")):to_be_nil()
    end)
end)
