local Base64 = require("pereplet.core.base64")

-- RFC 4648, section 10.
local VECTORS = {
    { "", "" },
    { "f", "Zg==" },
    { "fo", "Zm8=" },
    { "foo", "Zm9v" },
    { "foob", "Zm9vYg==" },
    { "fooba", "Zm9vYmE=" },
    { "foobar", "Zm9vYmFy" },
}

describe("Base64", function()
    it("encodes the RFC 4648 vectors", function()
        for _, v in ipairs(VECTORS) do
            expect(Base64.encode(v[1])):to_be(v[2])
        end
    end)

    it("decodes the RFC 4648 vectors", function()
        for _, v in ipairs(VECTORS) do
            expect(Base64.decode(v[2])):to_be(v[1])
        end
    end)

    it("round-trips every byte value", function()
        local all = {}
        for i = 0, 255 do
            all[#all + 1] = string.char(i)
        end
        local s = table.concat(all)
        expect(Base64.decode(Base64.encode(s))):to_be(s)
    end)

    it("decodes without padding and the url alphabet too", function()
        expect(Base64.decode("Zm9vYg")):to_be("foob")
        expect(Base64.decode(Base64.url("\251\255\190"))):to_be("\251\255\190")
    end)

    it("refuses what is not base64", function()
        expect(Base64.decode("Zm9v!")):to_be_nil()
        expect(Base64.decode("Z")):to_be_nil()
        expect(Base64.decode(nil)):to_be_nil()
    end)

    it("url: no padding, - and _ instead of + and /", function()
        expect(Base64.encode("\251\255\190")):to_be("+/++")
        expect(Base64.url("\251\255\190")):to_be("-_--")
        expect(Base64.url("f")):to_be("Zg")
    end)
end)
