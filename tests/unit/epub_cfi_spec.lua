local Cfi = require("pereplet.core.epub.cfi")

describe("Cfi", function()
    it("the spine step: /6/N! is the itemref N/2 - 1, counted from zero", function()
        expect(Cfi.parse("/6/62!").spine):to_be(30)
        expect(Cfi.parse("/6/2!/4/1:0").spine):to_be(0)
        expect(Cfi.parse("/6/24!/2/4/2/64/1:560").spine):to_be(11)
    end)

    it("a point", function()
        local c = Cfi.parse("/6/54!/4/2/1:7")
        expect(c.start):to_equal({ steps = { 4, 2, 1 }, offset = 7 })
        expect(c.end_):to_be_nil()
    end)

    it("a range with no common part, as Yandex keeps it on the card", function()
        local c = Cfi.parse("/6/54!,/2/4/2/34/1:7,/2/4/2/38/1:9")
        expect(c.spine):to_be(26)
        expect(c.start):to_equal({ steps = { 2, 4, 2, 34, 1 }, offset = 7 })
        expect(c.end_):to_equal({ steps = { 2, 4, 2, 38, 1 }, offset = 9 })
    end)

    it("a range with a slash after the spine step", function()
        local c = Cfi.parse("/6/8!/,/2/4/1:0,/2/4/3:5")
        expect(c.spine):to_be(3)
        expect(c.start):to_equal({ steps = { 2, 4, 1 }, offset = 0 })
        expect(c.end_):to_equal({ steps = { 2, 4, 3 }, offset = 5 })
    end)

    it("a common part goes in front of both ends", function()
        local c = Cfi.parse("/6/4!/2/4,/2/1:3,/6/1:0")
        expect(c.start):to_equal({ steps = { 2, 4, 2, 1 }, offset = 3 })
        expect(c.end_):to_equal({ steps = { 2, 4, 6, 1 }, offset = 0 })
    end)

    it("assertions in brackets and the epubcfi() wrapper are let through", function()
        local c = Cfi.parse("epubcfi(/6/4[ch1]!/2/4[body01]/2/1:3[,y])")
        expect(c.spine):to_be(1)
        expect(c.start):to_equal({ steps = { 2, 4, 2, 1 }, offset = 3 })
    end)

    it("writes a point and a point range the way Yandex does", function()
        expect(Cfi.point(11, { 2, 4, 2, 64, 1 }, 560)):to_be("/6/24!/2/4/2/64/1:560")
        expect(
            Cfi.range(
                26,
                { steps = { 2, 4, 2, 34, 1 }, offset = 7 },
                { steps = { 2, 4, 2, 38, 1 }, offset = 9 }
            )
        ):to_be("/6/54!,/2/4/2/34/1:7,/2/4/2/38/1:9")
    end)

    it("the start of any form as a point", function()
        expect(Cfi.start("/6/54!,/2/4/2/34/1:7,/2/4/2/38/1:9")):to_be("/6/54!/2/4/2/34/1:7")
        expect(Cfi.start("/6/8!/,/2/4/1:0,/2/4/3:5")):to_be("/6/8!/2/4/1:0")
        expect(Cfi.start("/6/24!/2/4/2/64/1:560")):to_be("/6/24!/2/4/2/64/1:560")
        expect(Cfi.start("rubbish")):to_be_nil()
    end)

    it("two positions are the same place when their starts are, whatever the ends", function()
        expect(Cfi.same_place("/6/54!,/2/4/2/34/1:7,/2/4/2/38/1:9", "/6/54!,/2/4/2/34/1:7,/2/4/2/40/1:0")):to_be(
            true
        )
        expect(Cfi.same_place("/6/54!,/2/4/2/34/1:7,/2/4/2/38/1:9", "/6/54!/2/4/2/34/1:7")):to_be(true)
        expect(Cfi.same_place("/6/54!/2/4/2/34/1:7", "/6/54!/2/4/2/34/1:8")):to_be(false)
        expect(Cfi.same_place("/6/54!/2/4/2/34/1:7", "/6/56!/2/4/2/34/1:7")):to_be(false)
        expect(Cfi.same_place("/6/54!/2/4/2/34/1:7", "/6/54!/2/4/2/36/1:7")):to_be(false)
        expect(Cfi.same_place("/6/54!/2/4/2/34/1:7", nil)):to_be(false)
    end)

    it("rubbish is nil", function()
        for _, s in ipairs({
            "",
            "abc",
            "/6/53!/4/1:0", -- an odd spine step
            "/6/0!/4/1:0",
            "/4/2/1:0", -- no spine
            "/6/54!/4/x/1:0",
            "/6/54!,/2/1:0", -- a range with one end
            "/6/54!/4/1:-1",
        }) do
            expect(Cfi.parse(s)):to_be_nil()
        end
        expect(Cfi.parse(nil)):to_be_nil()
        expect(Cfi.parse(42)):to_be_nil()
    end)
end)
