-- JSON behind one small border: the codec (rapidjson on the device) is passed in, and its
-- failures come back as Err values instead of exceptions.
local Err = require("pereplet.core.err")

local Json = {}
Json.__index = Json

-- codec: encode / decode, and `null`, the value it decodes JSON null to (rapidjson.null), if any.
function Json.new(codec)
    return setmetatable({ codec = codec, null = codec.null }, Json)
end

function Json:encode(t)
    local ok, s, msg = pcall(self.codec.encode, t)
    if not ok or type(s) ~= "string" then
        return nil, Err.new("invalid", "cannot encode: " .. tostring(ok and msg or s))
    end
    return s
end

function Json:decode(s)
    local ok, v, msg = pcall(self.codec.decode, s)
    if not ok or (v == nil and msg ~= nil) then
        return nil, Err.new("invalid", "cannot decode: " .. tostring(ok and msg or v))
    end
    return v
end

return Json
