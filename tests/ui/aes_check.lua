-- Run with KOReader's luajit from its directory, with the plugin on package.path:
--   cd <koreader> && ./luajit <repo>/tests/ui/aes_check.lua <repo>/pereplet.koplugin
-- infra/aes.lua over KOReader's own libcrypto: a NIST vector, then a whole CBC message.
local plugin = arg[1]
package.path = plugin .. "/?.lua;common/?.lua;frontend/?.lua;" .. package.path
package.cpath = "common/?.so;" .. package.cpath
require("ffi/loadlib")

local Aes = require("pereplet.infra.aes")
local Cbc = require("pereplet.core.cbc")

local function bytes(hex)
    return (hex:gsub("%x%x", function(h)
        return string.char(tonumber(h, 16))
    end))
end

local KEY = bytes("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
local fails = 0
local function check(what, got, want)
    if got == want then
        print("ok   " .. what)
    else
        print("FAIL " .. what .. ": " .. tostring(got))
        fails = fails + 1
    end
end

-- NIST SP 800-38A, F.1.6 ECB-AES256.Decrypt, block 1.
check(
    "ECB-AES256 NIST block",
    Aes.ecb_decrypt(KEY, bytes("f3eed1bdb5d2a03c064b5a7e3db181f8")),
    bytes("6bc1bee22e409f96e93d7e117393172a")
)
-- The same key, IV 00..0f: a message made with `openssl enc -aes-256-cbc`.
local message = bytes("000102030405060708090a0b0c0d0e0f")
    .. bytes(
        "67fab6f1ba46b8481aa79bf04427728c3fdc03b0a5e756410aa4cabb19816057a67598e8237528ee0e787b05e432d65b"
    )
check("CBC message", Cbc.decrypt(Aes.ecb_decrypt, KEY, message), "Переплёт: AES в KOReader")

print(fails == 0 and "aes_check: all passed" or ("aes_check: " .. fails .. " failed"))
os.exit(fails == 0 and 0 or 1)
