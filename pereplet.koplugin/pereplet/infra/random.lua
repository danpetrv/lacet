-- Random bytes from the kernel, for PKCE verifiers. Kindles run Linux: /dev/urandom is there.
local Random = {}

function Random.bytes(n)
    local f = assert(io.open("/dev/urandom", "rb"))
    local s = f:read(n)
    f:close()
    assert(s and #s == n, "short read from /dev/urandom")
    return s
end

return Random
