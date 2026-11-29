local Locate = require("pereplet.core.epub.locate")
local Xml = require("pereplet.core.epub.xml")
local fixtures = require("support.fixtures")

local function chapter(name)
    return assert(Xml.parse(fixtures.read("yandex/book-01/OEBPS/Text/" .. name)))
end

-- The text nodes of ch3's paragraphs as crengine names them (seen in KOReader v2026.07.1), with
-- their length in crengine's characters (whitespace runs are one).
local CH3 = {
    { "p[1]/text()[1]", 16 },
    { "p[1]/em/text()", 10 },
    { "p[1]/em/b/text()", 6 },
    { "p[1]/text()[2]", 38 },
    { "p[2]/text()", 55 },
    { "p[3]/text()[1]", 23 },
    { "p[3]/text()[2]", 17 },
    { "p[3]/text()[3]", 18 },
    { "p[3]/span/text()", 5 },
    { "p[3]/text()[4]", 1 },
    { "p[3]/i/text()", 9 },
    { "p[3]/text()[5]", 1 },
}

local function cfi_of(root, xp, offset)
    local steps, raw = Locate.to_cfi(root, xp, offset)
    return steps and (table.concat(steps, "/") .. ":" .. raw) or nil
end

describe("Locate", function()
    it("test_known_cfi", function()
        local ch3 = chapter("ch3.xhtml")
        -- the first letter of a paragraph
        expect(cfi_of(chapter("ch 1.xhtml"), "p[1]/text()", 0)):to_be("2/4/4/1:0")
        expect(cfi_of(ch3, "p[1]/text()[1]", 0)):to_be("2/4/4/1:0")
        -- inside <em><b>
        expect(cfi_of(ch3, "p[1]/em/b/text()", 0)):to_be("2/4/4/2/2/1:0")
        expect(cfi_of(ch3, "p[1]/text()[2]", 2)):to_be("2/4/4/3:2")
        -- the dash right after &nbsp;
        expect(cfi_of(ch3, "p[2]/text()", 11)):to_be("2/4/8/1:11")
        -- after a run of whitespace at the start of a paragraph
        expect(cfi_of(ch3, "p[3]/text()[1]", 1)):to_be("2/4/10/1:5")
        -- after a comment: the same text step, the offset goes on
        expect(cfi_of(ch3, "p[3]/text()[2]", 1)):to_be("2/4/10/1:30")
        -- after <br/>
        expect(cfi_of(ch3, "p[3]/text()[3]", 0)):to_be("2/4/10/3:0")
        expect(cfi_of(ch3, "p[3]/span/text()", 0)):to_be("2/4/10/4/1:0")
        expect(cfi_of(ch3, "p[3]/text()[5]", 0)):to_be("2/4/10/7:0")
    end)

    it("and back: the same known CFIs give crengine's pointers", function()
        local ch3 = chapter("ch3.xhtml")
        local function back(steps, raw)
            local xp, off = Locate.to_xpointer(ch3, steps, raw)
            return xp and (xp .. "." .. off) or nil
        end
        expect(back({ 2, 4, 4, 1 }, 0)):to_be("p[1]/text()[1].0")
        expect(back({ 2, 4, 4, 2, 2, 1 }, 3)):to_be("p[1]/em/b/text().3")
        expect(back({ 2, 4, 8, 1 }, 11)):to_be("p[2]/text().11")
        expect(back({ 2, 4, 10, 1 }, 5)):to_be("p[3]/text()[1].1")
        expect(back({ 2, 4, 10, 1 }, 30)):to_be("p[3]/text()[2].1")
        expect(back({ 2, 4, 10, 3 }, 8)):to_be("p[3]/text()[3].6")
        expect(back({ 2, 4, 10, 4, 1 }, 2)):to_be("p[3]/span/text().2")
    end)

    it("test_roundtrip_same_letter", function()
        local ch3 = chapter("ch3.xhtml")
        local checked = 0
        for _, t in ipairs(CH3) do
            for off = 0, t[2] - 1 do
                local steps, raw = Locate.to_cfi(ch3, t[1], off)
                assert(steps, t[1] .. "." .. off)
                local xp, back = Locate.to_xpointer(ch3, steps, raw)
                expect(xp .. "." .. tostring(back)):to_be(t[1] .. "." .. off)
                checked = checked + 1
            end
        end
        expect(checked):to_be(199)
    end)

    it("test_whitespace_runs", function()
        expect(Locate.collapse("Волна   два", 8)):to_be(6)
        expect(Locate.expand("Волна   два", 6)):to_be(8)
        expect(Locate.expand("Волна   два", 5)):to_be(5)
        expect(Locate.collapse("Волна   два", 6)):to_be(6) -- inside the run: the letter after it
        expect(Locate.collapse("\n    Аким", 5)):to_be(1)
        expect(Locate.expand("\n    Аким", 0)):to_be(0)
        expect(Locate.expand("\n    Аким", 1)):to_be(5)
        expect(Locate.collapse("a&nbsp; b", 3)):to_be(3)
        expect(Locate.expand("ab", 9)):to_be(2)
    end)

    it("test_no_head", function()
        local root = assert(Xml.parse("<html><body><p>ab</p><p>cd</p></body></html>"))
        expect(cfi_of(root, "p[2]/text()", 1)):to_be("2/2/4/1:1")
        local xp, off = Locate.to_xpointer(root, { 2, 2, 4, 1 }, 1)
        expect(xp .. "." .. off):to_be("p[2]/text().1")
    end)

    it("a pointer at a picture or between blocks goes to the next text", function()
        local ch3 = chapter("ch3.xhtml")
        expect(cfi_of(ch3, "div/img", 0)):to_be("2/4/8/1:0")
        expect(cfi_of(ch3, "div", nil)):to_be("2/4/8/1:0")
        local xp, off = Locate.to_xpointer(ch3, { 2, 4, 6, 2 }, nil)
        expect(xp .. "." .. off):to_be("p[2]/text().0")
        xp, off = Locate.to_xpointer(ch3, { 2, 4, 3 }, 0)
        expect(xp .. "." .. off):to_be("p[1]/text()[1].0")
    end)

    it("whitespace before a paragraph's first element is not crengine's", function()
        -- crengine drops a whitespace-only text node that nothing comes before in its parent
        local root = assert(
            Xml.parse(
                "<html><body><p>\n  <em>Курсив</em> хвост один</p>"
                    .. "<p>\n<em>C</em>\n<em>D</em>\n</p></body></html>"
            )
        )
        expect(cfi_of(root, "p[1]/text()", 3)):to_be("2/2/2/3:3")
        local xp, off = Locate.to_xpointer(root, { 2, 2, 2, 3 }, 3)
        expect(xp .. "." .. off):to_be("p[1]/text().3")
        expect(cfi_of(root, "p[2]/text()[1]", 0)):to_be("2/2/4/3:0")
        xp, off = Locate.to_xpointer(root, { 2, 2, 4, 2, 1 }, 0)
        expect(xp .. "." .. off):to_be("p[2]/em[1]/text().0")
    end)

    it("what is not in the chapter's body is nil", function()
        local ch3 = chapter("ch3.xhtml")
        expect(Locate.to_xpointer(ch3, { 2, 2, 2, 1 }, 0)):to_be_nil() -- the <title>
        expect(Locate.to_xpointer(ch3, { 2, 4, 40, 1 }, 0)):to_be_nil()
        expect(Locate.to_xpointer(ch3, { 2, 4, 10, 1 }, 999)):to_be_nil()
        expect(Locate.to_cfi(ch3, "p[9]/text()", 0)):to_be_nil()
        expect(Locate.to_cfi(ch3, "p[1]/text()[7]", 0)):to_be_nil()
        expect(Locate.to_cfi(ch3, "p[1]/text()[1]", 99)):to_be_nil()
        -- after the last text of the chapter there is nothing to go to
        local root = assert(Xml.parse("<html><body><p>x</p><div><img src='a'/></div></body></html>"))
        expect(Locate.to_cfi(root, "div/img", 0)):to_be_nil()
    end)
end)
