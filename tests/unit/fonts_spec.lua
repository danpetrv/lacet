local Fonts = require("pereplet.core.fonts")

describe("Fonts", function()
    it("the usual book faces first, then the reader's own; KOReader's interface ones left out", function()
        local faces = {
            "Droid Sans Mono",
            "FreeSans",
            "Noto Sans CJK SC",
            "Noto Sans",
            "Noto Serif",
            "Charis SIL",
            "Noto Naskh Arabic",
            "Symbols Nerd Font",
            "Noto Sans Bengali UI",
            "Noto Serif",
        }
        expect(Fonts.order(faces)):to_equal({ "Noto Serif", "Noto Sans", "FreeSans", "Charis SIL" })
    end)

    it("nothing but interface faces: none", function()
        expect(Fonts.order({ "Noto Sans CJK SC" })):to_equal({})
        expect(Fonts.order({})):to_equal({})
    end)

    it("the next and the previous one, round", function()
        local list = { "A", "B", "C" }
        expect(Fonts.step(list, "B", 1)):to_be("C")
        expect(Fonts.step(list, "C", 1)):to_be("A")
        expect(Fonts.step(list, "A", -1)):to_be("C")
        expect(Fonts.step(list, "Unknown", 1)):to_be("A")
        expect(Fonts.step({}, "A", 1)):to_be_nil()
    end)

    it("at most seven dots, the current one among them", function()
        expect({ Fonts.dots(3, 2) }):to_equal({ 1, 3 })
        expect({ Fonts.dots(20, 1) }):to_equal({ 1, 7 })
        expect({ Fonts.dots(20, 10) }):to_equal({ 7, 13 })
        expect({ Fonts.dots(20, 20) }):to_equal({ 14, 20 })
    end)
end)
