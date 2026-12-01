-- Base64 (RFC 4648): the standard alphabet with padding, and base64url without it.
local Base64 = {}

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local VALUE = {}
for i = 1, 64 do
    VALUE[ALPHABET:byte(i)] = i - 1
end
-- The url alphabet decodes too.
VALUE[("-"):byte()] = 62
VALUE[("_"):byte()] = 63

function Base64.encode(s)
    local out = {}
    for i = 1, #s, 3 do
        local a, b, c = s:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local c1 = math.floor(n / 262144) % 64
        local c2 = math.floor(n / 4096) % 64
        local c3 = math.floor(n / 64) % 64
        local c4 = n % 64
        out[#out + 1] = ALPHABET:sub(c1 + 1, c1 + 1)
            .. ALPHABET:sub(c2 + 1, c2 + 1)
            .. (b and ALPHABET:sub(c3 + 1, c3 + 1) or "=")
            .. (c and ALPHABET:sub(c4 + 1, c4 + 1) or "=")
    end
    return table.concat(out)
end

-- Without padding, "-" and "_" for "+" and "/": safe in URLs (PKCE uses it).
function Base64.url(s)
    return (Base64.encode(s):gsub("=+$", ""):gsub("[+/]", { ["+"] = "-", ["/"] = "_" }))
end

-- Either alphabet, padding optional. Nil for anything else.
function Base64.decode(s)
    if type(s) ~= "string" then
        return nil
    end
    s = s:gsub("=+$", "")
    if #s % 4 == 1 then
        return nil
    end
    local out = {}
    for i = 1, #s, 4 do
        local n, count = 0, 0
        for j = i, math.min(i + 3, #s) do
            local v = VALUE[s:byte(j)]
            if not v then
                return nil
            end
            n = n * 64 + v
            count = count + 1
        end
        for _ = count + 1, 4 do
            n = n * 64
        end
        local a = math.floor(n / 65536) % 256
        local b = math.floor(n / 256) % 256
        local c = n % 256
        if count == 4 then
            out[#out + 1] = string.char(a, b, c)
        elseif count == 3 then
            out[#out + 1] = string.char(a, b)
        else
            out[#out + 1] = string.char(a)
        end
    end
    return table.concat(out)
end

return Base64
