-- Percent-encoding (RFC 3986) and query / form bodies.
local Url = {}

function Url.encode(s)
    return (
        tostring(s):gsub("[^%w%-%._~]", function(c)
            return string.format("%%%02X", c:byte())
        end)
    )
end

-- fields: a list of { name, value } (kept in order) or a map (sorted by name).
function Url.form(fields)
    local list = fields
    if fields[1] == nil then
        list = {}
        for k, v in pairs(fields) do
            list[#list + 1] = { k, v }
        end
        table.sort(list, function(a, b)
            return tostring(a[1]) < tostring(b[1])
        end)
    end
    local out = {}
    for i, kv in ipairs(list) do
        out[i] = Url.encode(kv[1]) .. "=" .. Url.encode(tostring(kv[2]))
    end
    return table.concat(out, "&")
end

return Url
