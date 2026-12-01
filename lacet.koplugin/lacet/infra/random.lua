-- Random bytes from the kernel, for PKCE verifiers and ids. Kindles run Linux: /dev/urandom is there.
local Random = {}

function Random.bytes(n)
    local f = assert(io.open("/dev/urandom", "rb"))
    local s = f:read(n)
    f:close()
    assert(s and #s == n, "short read from /dev/urandom")
    return s
end

-- A random (version 4) UUID, "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".
function Random.uuid4()
    local b = { Random.bytes(16):byte(1, 16) }
    b[7] = b[7] % 16 + 0x40
    b[9] = b[9] % 64 + 0x80
    local hex = {}
    for i, x in ipairs(b) do
        hex[i] = string.format("%02x", x)
    end
    local s = table.concat(hex)
    return s:sub(1, 8)
        .. "-"
        .. s:sub(9, 12)
        .. "-"
        .. s:sub(13, 16)
        .. "-"
        .. s:sub(17, 20)
        .. "-"
        .. s:sub(21)
end

return Random
