local Json = require("lacet.core.json")
local Path = require("lacet.core.fb3.path")
local codec = require("support.json")
local fixtures = require("support.fixtures")

-- The fixture book has the shape of the books the rule was learnt on (title, sections inside
-- sections, an epigraph and a subtitle before the paragraphs, notes at the end); its chapter 6
-- has a paragraph of each kind of markup. The crengine pointers were checked in KOReader
-- v2026.07.1 on this very file.
local function index()
    return assert(Path.index(fixtures.read("litres/book/fb3/body.xml")))
end

local BODY = "/FictionBook/body[1]/"
local CH6 = BODY .. "section[4]/section[3]/"

describe("Fb3 path", function()
    it("test_paragraph_start", function()
        expect(Path.to_xpointer(index(), "/1/5/3/41/1.0")):to_be(
            BODY .. "section[4]/section[2]/p[38]/text().0"
        )
    end)

    it("test_letter_offset", function()
        expect(Path.to_xpointer(index(), "/1/5/3/82/1.55")):to_be(
            BODY .. "section[4]/section[2]/p[79]/text().55"
        )
    end)

    it("test_nested_sections", function()
        expect(Path.to_xpointer(index(), "/1/4/2/4/20/1.0")):to_be(
            BODY .. "section[3]/section/section[3]/p[19]/text().0"
        )
    end)

    it("test_inline_markup_roundtrip", function()
        local idx = index()
        -- The phone counts every node but whitespace-only text; crengine counts text among text
        -- and elements among the same tag (a footnote is an <a> there).
        local cases = {
            -- text, footnote, text: the text after the footnote
            { "/1/5/4/2/3.5", CH6 .. "p[1]/text()[2].5" },
            { "/1/5/4/2/2/1.0", CH6 .. "p[1]/a/text().0" },
            -- a paragraph all in italics, set off by whitespace
            { "/1/5/4/3/1/1.10", CH6 .. "p[2]/em/text().10" },
            -- a drop letter, then text
            { "/1/5/4/4/1/1.0", CH6 .. "p[3]/strong/text().0" },
            { "/1/5/4/4/2.3", CH6 .. "p[3]/text().3" },
            -- text, em, text, strong, text
            { "/1/5/4/5/3.1", CH6 .. "p[4]/text()[2].1" },
            { "/1/5/4/5/5.2", CH6 .. "p[4]/text()[3].2" },
            -- a line break
            { "/1/5/4/6/3.0", CH6 .. "p[5]/text()[2].0" },
        }
        for _, c in ipairs(cases) do
            expect(Path.to_xpointer(idx, c[1])):to_be(c[2])
            expect(Path.from_xpointer(idx, c[2])):to_be(c[1])
        end
    end)

    it("test_cyrillic_offset_counts_chars", function()
        local idx = index()
        -- «Абзац 38. Старый смотритель…»: 116 letters, 210 bytes.
        expect(Path.to_xpointer(idx, "/1/5/3/41/1.115")):to_be(
            BODY .. "section[4]/section[2]/p[38]/text().115"
        )
        expect(Path.to_xpointer(idx, "/1/5/3/41/1.150")):to_be_nil()
        expect(Path.from_xpointer(idx, BODY .. "section[4]/section[2]/p[38]/text().150")):to_be_nil()
    end)

    it("test_path_out_of_tree", function()
        local idx = index()
        expect(Path.to_xpointer(idx, "/1/5/3/200/1.0")):to_be_nil()
        expect(Path.to_xpointer(idx, "/1/5/3/41/2.0")):to_be_nil()
        expect(Path.to_xpointer(idx, "/1/5/3/41/1.999")):to_be_nil()
        expect(Path.to_xpointer(idx, "/1/9/1.0")):to_be_nil()
        expect(Path.to_xpointer(idx, "/2/5/1.0")):to_be_nil()
        expect(Path.to_xpointer(idx, "nonsense")):to_be_nil()
        expect(Path.to_xpointer(idx, nil)):to_be_nil()
        -- the notes: crengine moves them into a second body; not a place to read from
        expect(Path.to_xpointer(idx, "/1/6/2/1/1.0")):to_be_nil()
        expect(Path.from_xpointer(idx, "/FictionBook/body[2]/section/p/text().0")):to_be_nil()
        expect(Path.from_xpointer(idx, BODY .. "section[9]/p/text().0")):to_be_nil()
    end)

    it("test_roundtrip_every_p", function()
        local idx = index()
        local n = 0
        for _, path in ipairs(Path.texts(idx)) do
            for _, offset in ipairs({ 0, 3 }) do
                local p = path .. "." .. offset
                local xp = Path.to_xpointer(idx, p)
                if xp then
                    n = n + 1
                    expect(Path.from_xpointer(idx, xp)):to_be(p)
                end
            end
        end
        expect(n > 250):to_be(true)
    end)

    it("test_index_is_json", function()
        local json = Json.new(codec)
        local back = assert(json:decode(assert(json:encode(index()))))
        expect(Path.to_xpointer(back, "/1/5/4/2/3.5")):to_be(CH6 .. "p[1]/text()[2].5")
        expect(Path.from_xpointer(back, CH6 .. "p[2]/em/text().10")):to_be("/1/5/4/3/1/1.10")
    end)

    it("crengine's own forms: [1] written or not", function()
        local idx = index()
        expect(Path.from_xpointer(idx, "/FictionBook/body/section[4]/section[2]/p[38]/text().7")):to_be(
            "/1/5/3/41/1.7"
        )
        expect(Path.from_xpointer(idx, CH6 .. "p[2]/em[1]/text()[1].10")):to_be("/1/5/4/3/1/1.10")
    end)

    it("a place crengine has but the phone does not count goes to the next letter", function()
        local idx = index()
        -- the space crengine keeps after the italic paragraph's <em>
        expect(Path.from_xpointer(idx, CH6 .. "p[2]/text().0")):to_be("/1/5/4/4/1/1.0")
        -- a picture's paragraph, no offset: the text after it
        expect(Path.from_xpointer(idx, CH6 .. "div/p")):to_be("/1/5/4/8/1.0")
        -- an element: its first letter
        expect(Path.from_xpointer(idx, BODY .. "section[4]/section[2]/p[38]")):to_be("/1/5/3/41/1.0")
    end)

    it("parse", function()
        expect(Path.parse("/1/5/3/82/1.55")):to_equal({ steps = { 1, 5, 3, 82 }, node = 1, offset = 55 })
        expect(Path.parse("/1/5/3/82")):to_be_nil()
        expect(Path.parse("1/5.3")):to_be_nil()
        expect(Path.parse("/1/x/1.0")):to_be_nil()
    end)

    it("index: not XML -> Err", function()
        local idx, err = Path.index("<fb3-body><p>broken</fb3-body>")
        expect(idx):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)
end)

-- LitRes counts every character as written; crengine makes each whitespace run one space.
describe("Fb3 path over whitespace runs", function()
    local BODY_WS = '<fb3-body xmlns="http://www.fictionbook.org/FictionBook3/body">'
        .. "<section><p>\n  Текст  с  пробелами</p></section></fb3-body>"

    it("an offset after a run is crengine's collapsed one, and back", function()
        local ix = assert(Path.index(BODY_WS))
        expect(ix.v):to_be(Path.VERSION)
        expect(Path.to_xpointer(ix, "/1/1/1/1.6")):to_be("/FictionBook/body/section/p/text().4")
        expect(Path.from_xpointer(ix, "/FictionBook/body/section/p/text().4")):to_be("/1/1/1/1.6")
        -- the end of the text: raw 22 characters, 18 for crengine
        expect(Path.to_xpointer(ix, "/1/1/1/1.22")):to_be("/FictionBook/body/section/p/text().18")
    end)

    it("text without runs keeps no raw copy", function()
        local ix = assert(Path.index(fixtures.read("litres/book/fb3/body.xml")))
        local function walk(el)
            for _, c in ipairs(el.k or {}) do
                expect(c.r):to_be_nil()
                walk(c)
            end
        end
        walk(ix)
    end)
end)
