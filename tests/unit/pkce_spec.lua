local Pkce = require("pereplet.core.pkce")
local sha256 = require("support.sha256")

local function bytes(list)
    local out = {}
    for i, b in ipairs(list) do
        out[i] = string.char(b)
    end
    return table.concat(out)
end

-- RFC 7636, appendix B: the 32 random octets and what they give.
local RFC_OCTETS = bytes({
    116,
    24,
    223,
    180,
    151,
    153,
    224,
    37,
    79,
    250,
    96,
    125,
    216,
    173,
    187,
    186,
    22,
    212,
    37,
    77,
    105,
    214,
    191,
    240,
    91,
    88,
    5,
    88,
    83,
    132,
    141,
    121,
})

describe("Pkce", function()
    it("makes the RFC 7636 appendix B verifier and challenge", function()
        local asked
        local p = Pkce.new({
            sha256 = sha256,
            random = function(n)
                asked = n
                return RFC_OCTETS
            end,
        })
        expect(asked):to_be(32)
        expect(p.verifier):to_be("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        expect(p.challenge):to_be("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    end)

    it("a verifier is 43 url-safe characters", function()
        local n = 0
        local p = Pkce.new({
            sha256 = sha256,
            random = function(len)
                n = n + 1
                return string.rep(string.char(250 + n), len)
            end,
        })
        expect(#p.verifier):to_be(43)
        expect(p.verifier:match("^[A-Za-z0-9_-]+$") ~= nil):to_be(true)
        expect(p.challenge:match("^[A-Za-z0-9_-]+$") ~= nil):to_be(true)
    end)

    it("refuses a random source that gives too little", function()
        expect(function()
            Pkce.new({
                sha256 = sha256,
                random = function()
                    return "short"
                end,
            })
        end):to_fail("random")
    end)
end)
