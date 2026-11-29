local Version = require("pereplet.core.version")

describe("Version", function()
    it("parses three numbers", function()
        expect(Version.parse("1.2.3")):to_equal({ 1, 2, 3 })
        expect(Version.parse("0.10.0")):to_equal({ 0, 10, 0 })
    end)

    it("rejects anything else", function()
        for _, s in ipairs({ "1.2", "1.2.3.4", "v1.2.3", "1.2.x", "", "1..3" }) do
            expect(Version.parse(s)):to_be_nil()
        end
        expect(Version.parse(nil)):to_be_nil()
    end)

    it("version numeric not lexical", function()
        expect(Version.newer("1.10.0", "1.9.0")):to_be(true)
        expect(Version.newer("1.9.0", "1.10.0")):to_be(false)
        expect(Version.compare("2.0.0", "1.99.99")):to_be(1)
        expect(Version.compare("1.2.3", "1.2.3")):to_be(0)
        expect(Version.compare("1.2.3", "1.2.4")):to_be(-1)
    end)

    it("treats an unparsable version as never newer", function()
        expect(Version.newer("dev", "1.0.0")):to_be(false)
        expect(Version.newer("1.0.0", "dev")):to_be(false)
    end)
end)
