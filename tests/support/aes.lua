-- AES-256 for tests through the system's openssl: the app gets KOReader's ffi/crypto instead.
local Tmp = require("support.tmp")

local M = {}

local function hex(s)
    return (s:gsub(".", function(c)
        return string.format("%02x", c:byte())
    end))
end

local function run(args, input)
    local inp, out = os.tmpname(), os.tmpname()
    Tmp.write(inp, input)
    assert(os.execute("openssl enc " .. args .. " -in '" .. inp .. "' -out '" .. out .. "' 2>/dev/null") == 0)
    local data = Tmp.read(out)
    os.remove(inp)
    os.remove(out)
    return data
end

-- Raw AES-256 block decryption, no padding removed (what the app's Aes.ecb_decrypt does).
function M.ecb_decrypt(key, blocks)
    return run("-d -aes-256-ecb -nopad -K " .. hex(key), blocks)
end

-- AES-256-CBC with PKCS#7: what Yandex sends is iv .. this.
function M.cbc_encrypt(key, iv, plain)
    return run("-e -aes-256-cbc -K " .. hex(key) .. " -iv " .. hex(iv), plain)
end

return M
