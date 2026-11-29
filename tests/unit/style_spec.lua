local Style = require("pereplet.reader.style")

describe("Style", function()
    it("closest: the index of the nearest value", function()
        expect(Style.closest({ 100, 115, 130 }, 118)):to_be(2)
        expect(Style.closest({ 100, 115, 130 }, 90)):to_be(1)
        expect(Style.closest({ 10, 20, 35 }, 50)):to_be(3)
    end)

    it("a book's alignment: the chosen tweak on, every other alignment tweak off, the rest kept", function()
        local doc = { some_other = true, text_align_all_left = true }
        expect(Style.with_alignment(doc, "justify")):to_equal({
            some_other = true,
            text_align_most_justify = true,
            text_align_all_justify = false,
            text_align_most_left = false,
            text_align_all_left = false,
        })
        expect(Style.with_alignment(nil, "book")):to_equal({
            text_align_most_justify = false,
            text_align_all_justify = false,
            text_align_most_left = false,
            text_align_all_left = false,
        })
    end)

    it("which alignment a book has, from what is on in it", function()
        local on = function(set)
            return function(id)
                return set[id] == true
            end
        end
        expect(Style.alignment_of(on({ text_align_most_justify = true }))):to_be("justify")
        expect(Style.alignment_of(on({ text_align_all_left = true }))):to_be("left")
        expect(Style.alignment_of(on({}))):to_be("book")
    end)
end)
