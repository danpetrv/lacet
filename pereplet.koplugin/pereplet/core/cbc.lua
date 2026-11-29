-- AES-CBC decryption on top of a block decryption (ECB) that is passed in, with PKCS#7
-- padding checked strictly. Yandex sends a book's description as the IV followed by the
-- ciphertext.
local Err = require("pereplet.core.err")
local bit = require("bit")

local Cbc = {}

local function invalid(what)
    return nil, Err.new("invalid", "cbc: " .. what)
end

-- ecb_decrypt(key, blocks) -> the blocks decrypted one by one, nothing removed.
function Cbc.decrypt(ecb_decrypt, key, data)
    if type(data) ~= "string" or #data < 32 or #data % 16 ~= 0 then
        return invalid("length " .. tostring(data and #data))
    end
    local cipher = data:sub(17)
    local plain = ecb_decrypt(key, cipher)
    if type(plain) ~= "string" or #plain ~= #cipher then
        return invalid("block decryption failed")
    end
    -- Each block is XORed with the ciphertext block before it (the IV for the first).
    local out, bxor, byte, char = {}, bit.bxor, string.byte, string.char
    for i = 1, #plain do
        out[i] = char(bxor(byte(plain, i), byte(data, i)))
    end
    local text = table.concat(out)
    local n = byte(text, #text)
    if n < 1 or n > 16 then
        return invalid("padding")
    end
    for i = #text - n + 1, #text do
        if byte(text, i) ~= n then
            return invalid("padding")
        end
    end
    return text:sub(1, #text - n)
end

return Cbc
