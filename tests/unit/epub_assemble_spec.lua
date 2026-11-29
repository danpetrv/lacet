local Assemble = require("pereplet.core.epub.assemble")

-- book.json of the test book (as app/books.lua writes it).
local function book()
    return {
        opf = "OEBPS/content.opf",
        ncx = "OEBPS/toc.ncx",
        spine = {
            "OEBPS/Text/cover.xhtml",
            "OEBPS/Text/ch1.xhtml",
            "OEBPS/Images/map.png",
            "OEBPS/Text/ch2.xhtml",
        },
        docs = {
            ["OEBPS/Text/cover.xhtml"] = true,
            ["OEBPS/Text/ch1.xhtml"] = true,
            ["OEBPS/Text/ch2.xhtml"] = true,
        },
        files = {
            "OEBPS/toc.ncx",
            "OEBPS/Styles/s.css",
            "OEBPS/Images/map.png",
            "OEBPS/Text/cover.xhtml",
            "OEBPS/Text/ch1.xhtml",
            "OEBPS/Text/ch2.xhtml",
        },
    }
end

local function names(entries)
    local out = {}
    for i, e in ipairs(entries) do
        out[i] = e.name .. (e.stub and "*" or "")
    end
    return out
end

describe("Assemble", function()
    it("everything there: mimetype first, container, OPF, NCX, then the manifest, no stubs", function()
        local plan = Assemble.plan(book(), function()
            return true
        end)
        expect(names(plan.entries)):to_equal({
            "mimetype",
            "META-INF/container.xml",
            "OEBPS/content.opf",
            "OEBPS/toc.ncx",
            "OEBPS/Styles/s.css",
            "OEBPS/Images/map.png",
            "OEBPS/Text/cover.xhtml",
            "OEBPS/Text/ch1.xhtml",
            "OEBPS/Text/ch2.xhtml",
        })
        expect(plan.entries[1].data):to_be("application/epub+zip")
        expect(plan.entries[3].from):to_be("OEBPS/content.opf")
        expect(plan.stubs):to_equal({})
    end)

    it("a missing chapter is a stub at its place in the spine; a missing picture is left out", function()
        local present = {
            ["OEBPS/Text/cover.xhtml"] = true,
            ["OEBPS/Text/ch1.xhtml"] = true,
            ["OEBPS/Styles/s.css"] = true,
        }
        local plan = Assemble.plan(book(), function(p)
            return present[p]
                or p == "OEBPS/content.opf"
                or p == "META-INF/container.xml"
                or p == "OEBPS/toc.ncx"
        end)
        expect(names(plan.entries)):to_equal({
            "mimetype",
            "META-INF/container.xml",
            "OEBPS/content.opf",
            "OEBPS/toc.ncx",
            "OEBPS/Styles/s.css",
            "OEBPS/Text/cover.xhtml",
            "OEBPS/Text/ch1.xhtml",
            "OEBPS/Text/ch2.xhtml*",
        })
        expect(plan.stubs):to_equal({ [4] = "OEBPS/Text/ch2.xhtml" })
        local stub = plan.entries[#plan.entries].stub
        expect(stub:find("Глава загружается…", 1, true) ~= nil):to_be(true)
        expect(stub:find("<?xml", 1, true)):to_be(1)
    end)

    it("first_text: skips a page with only a picture", function()
        local cover =
            "<html><head><title>Обложка</title></head><body><div><img src='c.png'/></div></body></html>"
        local spaces = "<html><body><p>&nbsp; &#160;</p></body></html>"
        local text = "<html><body><h1>Глава</h1></body></html>"
        expect(Assemble.first_text({ cover, spaces, text })):to_be(3)
        expect(Assemble.first_text({ "<body>Chapter</body>" })):to_be(1)
        expect(Assemble.first_text({ cover, cover })):to_be(1)
        expect(Assemble.first_text({})):to_be(1)
        local classy = "<html><body class='cover page'><img src='c.png'/></body></html>"
        expect(Assemble.first_text({ classy, text })):to_be(2)
    end)
end)
