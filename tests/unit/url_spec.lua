local Url = require("pereplet.core.url")

describe("Url", function()
    it("percent-encodes all but the unreserved characters", function()
        expect(Url.encode("a-z_0.9~")):to_be("a-z_0.9~")
        expect(Url.encode("lc[state] = да/нет&")):to_be(
            "lc%5Bstate%5D%20%3D%20%D0%B4%D0%B0%2F%D0%BD%D0%B5%D1%82%26"
        )
        expect(Url.encode(12)):to_be("12")
    end)

    it("joins fields in their order, a list of pairs", function()
        expect(Url.form({ { "b", "2" }, { "a", "x y" }, { "lc[state]", "pending" } })):to_be(
            "b=2&a=x%20y&lc%5Bstate%5D=pending"
        )
    end)

    it("a map becomes fields in key order, so the text is stable", function()
        expect(Url.form({ page = 2, per_page = 50 })):to_be("page=2&per_page=50")
        expect(Url.form({})):to_be("")
    end)

    it("booleans are words", function()
        expect(Url.form({ { "public", true }, { "child", false } })):to_be("public=true&child=false")
    end)
end)
