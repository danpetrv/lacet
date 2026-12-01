-- AES-256 block decryption with KOReader's libcrypto (ffi/crypto). Only ECB is declared there,
-- so the app's CBC (core/cbc.lua) is built on this.
local Aes = {}

function Aes.ecb_decrypt(key, blocks)
    local ffi = require("ffi")
    local crypto = require("ffi/crypto")
    local out, len = crypto.evp_decrypt(crypto.get_aes_ecb_cipher(#key), blocks, key, nil)
    if out == nil then
        return nil
    end
    return ffi.string(out, len)
end

return Aes
