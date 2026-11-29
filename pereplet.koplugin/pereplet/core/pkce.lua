-- PKCE (RFC 7636) with S256: a verifier from 32 random bytes, and the challenge Yandex gets
-- in the sign-in link. The hash and the random source are passed in.
local Base64 = require("pereplet.core.base64")

local Pkce = {}

local function hex_to_bytes(hex)
    return (hex:gsub("%x%x", function(h)
        return string.char(tonumber(h, 16))
    end))
end

-- deps: sha256 = fn(bytes) -> hex digest, random = fn(n) -> n bytes.
function Pkce.new(deps)
    local seed = deps.random(32)
    if type(seed) ~= "string" or #seed < 32 then
        error("pkce: the random source gave too little", 2)
    end
    local verifier = Base64.url(seed:sub(1, 32))
    return {
        verifier = verifier,
        challenge = Base64.url(hex_to_bytes(deps.sha256(verifier))),
    }
end

return Pkce
