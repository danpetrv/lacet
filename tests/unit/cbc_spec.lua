local Cbc = require("pereplet.core.cbc")
local aes = require("support.aes")

local KEY = string.rep("k", 16) .. string.rep("\200", 16)
local IV = "0123456789abcdef"

describe("Cbc", function()
    it("test_roundtrip", function()
        for _, n in ipairs({ 0, 15, 16, 17, 1000 }) do
            local plain = string.rep("Ё", math.floor(n / 2)) .. string.rep("x", n % 2)
            local data = IV .. aes.cbc_encrypt(KEY, IV, plain)
            expect(Cbc.decrypt(aes.ecb_decrypt, KEY, data)):to_be(plain)
        end
    end)

    it("test_bad_padding", function()
        -- A last block whose padding is wrong, made by encrypting raw blocks (no padding added).
        local function raw(block)
            local data = IV .. aes.cbc_encrypt(KEY, IV, block)
            return data:sub(1, 32) -- the first (and only) block of the raw text
        end
        for _, block in ipairs({
            string.rep("a", 15) .. "\0",
            string.rep("a", 15) .. "\17",
            string.rep("a", 13) .. "\2\3\3",
        }) do
            local res, err = Cbc.decrypt(aes.ecb_decrypt, KEY, raw(block))
            expect(res):to_be_nil()
            expect(err.kind):to_be("invalid")
        end
    end)

    it("test_bad_length", function()
        for _, data in ipairs({ "", string.rep("x", 16), string.rep("x", 31), string.rep("x", 33) }) do
            local res, err = Cbc.decrypt(aes.ecb_decrypt, KEY, data)
            expect(res):to_be_nil()
            expect(err.kind):to_be("invalid")
        end
    end)
end)
