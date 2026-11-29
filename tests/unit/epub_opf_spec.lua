local Opf = require("pereplet.core.epub.opf")
local fixtures = require("support.fixtures")

describe("Opf", function()
    it("finds the OPF in container.xml, or assumes the usual place", function()
        expect(Opf.rootfile(fixtures.read("yandex/book-01/META-INF/container.xml"))):to_be(
            "OEBPS/content.opf"
        )
        expect(Opf.rootfile("<container/>")):to_be("OEBPS/content.opf")
        expect(Opf.rootfile(nil)):to_be("OEBPS/content.opf")
        expect(Opf.rootfile("<rootfile media-type='x' full-path='book/p.opf'/>")):to_be("book/p.opf")
    end)

    it("reads manifest, spine, NCX and cover of the test book", function()
        local opf = assert(Opf.parse(fixtures.read("yandex/book-01/OEBPS/content.opf"), "OEBPS/content.opf"))
        expect(opf.spine):to_equal({ "cover", "ch1", "ch2", "map", "ch3", "ch4", "ch5" })
        expect(opf.order[1]):to_be("ncx")
        expect(#opf.order):to_be(10)
        expect(opf.items.ch1.path):to_be("OEBPS/Text/ch 1.xhtml")
        expect(opf.items.map.path):to_be("OEBPS/Images/map.png") -- single quotes
        expect(opf.items.ch1.media_type):to_be("application/xhtml+xml")
        expect(opf.ncx):to_be("ncx")
        expect(opf.cover):to_be("cover-image")
        expect(Opf.is_document(opf.items.ch3)):to_be(true)
        expect(Opf.is_document(opf.items.map)):to_be(false)
    end)

    it("EPUB3 cover, entities, any attribute order, and a cover guessed by name", function()
        local opf = assert(Opf.parse(
            [[<package><manifest>
            <item properties="cover-image nav" media-type="image/jpeg" href="i/c&amp;1.jpg" id="c"/>
            <item id="t" href="t.htm" media-type="text/plain"/>
            </manifest><spine><itemref idref="t"/></spine></package>]],
            "x.opf"
        ))
        expect(opf.cover):to_be("c")
        expect(opf.items.c.path):to_be("i/c&1.jpg")
        expect(Opf.is_document(opf.items.t)):to_be(true)
        local guessed = assert(
            Opf.parse(
                [[<package><manifest><item id="i1" href="img/the-cover.jpg" media-type="image/jpeg"/>
            <item id="i2" href="img/other.jpg" media-type="image/jpeg"/></manifest><spine/></package>]],
                "x.opf"
            )
        )
        expect(guessed.cover):to_be("i1")
    end)

    it("items whose href leaves the book are dropped", function()
        local opf =
            assert(Opf.parse(
                [[<package><manifest><item id="a" href="../../evil" media-type="text/css"/>
            <item id="b" href="ok.xhtml" media-type="application/xhtml+xml"/></manifest>
            <spine><itemref idref="a"/><itemref idref="b"/></spine></package>]],
                "OEBPS/x.opf"
            ))
        expect(opf.items.a):to_be_nil()
        expect(opf.order):to_equal({ "b" })
    end)

    it("test_opf_not_xml", function()
        local opf, err = Opf.parse("garbage", "x.opf")
        expect(opf):to_be_nil()
        expect(err.kind):to_be("invalid")
        expect((Opf.parse(nil, "x.opf"))):to_be_nil()
    end)
end)
