local Xml = require("pereplet.core.epub.xml")
local fixtures = require("support.fixtures")

local function ch3()
    return assert(Xml.parse(fixtures.read("yandex/book-01/OEBPS/Text/ch3.xhtml")))
end

local function tags(list)
    local out = {}
    for _, n in ipairs(list) do
        out[#out + 1] = n.tag
    end
    return out
end

describe("Xml", function()
    it("the chapter is a tree: html with head and body, the body's blocks in order", function()
        local root = ch3()
        expect(tags(Xml.elements(root))):to_equal({ "html" })
        local html = Xml.elements(root)[1]
        expect(tags(Xml.elements(html))):to_equal({ "head", "body" })
        local body = Xml.body(root)
        expect(body.tag):to_be("body")
        expect(tags(Xml.elements(body))):to_equal({ "h1", "p", "div", "p", "p", "p" })
    end)

    it("nested inline elements keep their text in place", function()
        local p = Xml.elements(Xml.body(ch3()))[2]
        expect(p.children[1].text):to_be("Огонь маяка был ")
        local em = p.children[2]
        expect(em.tag):to_be("em")
        expect(em.children[1].text):to_be("не просто ")
        expect(em.children[2].tag):to_be("b")
        expect(em.children[2].children[1].text):to_be("светом")
        expect(p.children[3].text):to_be(", а обещанием: здесь берег, здесь дом.")
    end)

    it("void elements and <x/> have no children", function()
        local body = Xml.body(ch3())
        local div = Xml.elements(body)[3]
        local img = Xml.elements(div)[1]
        expect(img.tag):to_be("img")
        expect(#img.children):to_be(0)
        local last = Xml.elements(body)[5]
        expect(tags(Xml.elements(last))):to_equal({ "br", "span", "i" })
        expect(#Xml.elements(last)[1].children):to_be(0)
        local loose = assert(Xml.parse("<html><body><p>a<br>b<img src='x'>c</p></body></html>"))
        expect(tags(Xml.elements(Xml.elements(Xml.body(loose))[1]))):to_equal({ "br", "img" })
        local closed = assert(Xml.parse("<html><body><p>a<br></br>b</p></body></html>"))
        expect(#Xml.elements(Xml.elements(Xml.body(closed))[1])):to_be(1)
    end)

    it("a comment is not a node: the text on both sides stays two text nodes", function()
        local last = Xml.elements(Xml.body(ch3()))[5]
        expect(last.children[1].text):to_be("\n    Аким   записал в журнал:")
        expect(last.children[2].text):to_be(" «Ветер северный.")
        expect(last.children[3].tag):to_be("br")
        local root = assert(
            Xml.parse(
                "<?xml version='1.0'?><!DOCTYPE html><!-- top --><html><body><p>x<!-- a > b -->y</p></body></html>"
            )
        )
        local p = Xml.elements(Xml.body(root))[1]
        expect(#p.children):to_be(2)
        expect(p.children[1].text .. p.children[2].text):to_be("xy")
    end)

    it("entities stay in the text as written", function()
        local p = Xml.elements(Xml.body(ch3()))[4]
        expect(p.children[1].text):to_be(
            "Цена масла&nbsp;— три рубля за ведро &amp; ещё немного терпения."
        )
    end)

    it("test_chars_count_entities_as_one", function()
        local p = Xml.elements(Xml.body(ch3()))[4]
        -- &nbsp; and &amp; are one each: 55, as crengine counts it.
        expect(p.children[1].chars):to_be(55)
        expect(Xml.chars("a&#160;b&#x41;&lt;")):to_be(5)
        expect(Xml.chars("ё😀 \n")):to_be(4)
        expect(Xml.units("a&amp;ё")):to_equal({ "a", "&amp;", "ё" })
    end)

    it("an attribute value may hold > and quotes of the other kind", function()
        local root = assert(Xml.parse([[<html><body><p title='a > "b"' class="x">t</p></body></html>]]))
        local p = Xml.elements(Xml.body(root))[1]
        expect(p.children[1].text):to_be("t")
    end)

    it("CDATA is text", function()
        local root = assert(Xml.parse("<html><body><p><![CDATA[a<b]]></p></body></html>"))
        local p = Xml.elements(Xml.body(root))[1]
        expect(p.children[1].text):to_be("a<b")
        expect(p.children[1].chars):to_be(3)
    end)

    it("a body without html around it is still found", function()
        local root = assert(Xml.parse("<body><p>x</p></body>"))
        expect(Xml.body(root).tag):to_be("body")
        expect(Xml.body(assert(Xml.parse("<html><p>x</p></html>")))):to_be_nil()
    end)

    it("an unclosed tag or garbage is an error", function()
        local tree, err = Xml.parse("<html><body><p>x</body></html>")
        expect(tree):to_be_nil()
        expect(err.kind):to_be("invalid")
        expect((Xml.parse("<html><body><p>x"))):to_be_nil()
        expect((Xml.parse("just words"))):to_be_nil()
        expect((Xml.parse("<html><body><p x='1>x</p></body></html>"))):to_be_nil()
        expect((Xml.parse("<html><!-- never closed</html>"))):to_be_nil()
        expect((Xml.parse(nil))):to_be_nil()
    end)
end)
