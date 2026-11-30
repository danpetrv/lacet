local Package = require("pereplet.core.fb3.package")
local fixtures = require("support.fixtures")

describe("FB3 package", function()
    it("test_body_from_content_types", function()
        expect(Package.body_path(fixtures.read("litres/book/[Content_Types].xml"))):to_be("fb3/body.xml")
        local moved = [[<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Override PartName="/text/main.xml" ContentType="application/fb3-body+xml"/>
</Types>]]
        expect(Package.body_path(moved)):to_be("text/main.xml")
    end)

    it("from the description's relations when the types do not say", function()
        local rels = fixtures.read("litres/book/fb3/_rels/description.xml.rels"):gsub("body%.xml", "main.xml")
        expect(Package.body_path("<Types/>", rels)):to_be("fb3/main.xml")
    end)

    it("test_body_default", function()
        expect(Package.body_path(nil)):to_be("fb3/body.xml")
        expect(Package.body_path("<Types/>", nil)):to_be("fb3/body.xml")
        -- nothing outside the package
        local evil =
            [[<Types><Override PartName="/../../etc/passwd" ContentType="application/fb3-body+xml"/></Types>]]
        expect(Package.body_path(evil)):to_be("fb3/body.xml")
    end)
end)
