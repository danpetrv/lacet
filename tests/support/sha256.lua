-- SHA-256 for tests through the system's sha256sum: the app gets KOReader's ffi/sha2 instead.
local Tmp = require("support.tmp")

return function(bytes)
    local path = os.tmpname()
    Tmp.write(path, bytes)
    local p = io.popen("sha256sum '" .. path .. "'")
    local out = p:read("*l")
    p:close()
    os.remove(path)
    return out:match("^(%x+)")
end
