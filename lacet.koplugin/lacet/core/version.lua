-- Versions "major.minor.patch", compared as numbers.
local Version = {}

function Version.parse(s)
    if type(s) ~= "string" then
        return nil
    end
    local a, b, c = s:match("^(%d+)%.(%d+)%.(%d+)$")
    if not a then
        return nil
    end
    return { tonumber(a), tonumber(b), tonumber(c) }
end

-- -1, 0 or 1; nil if either side does not parse.
function Version.compare(a, b)
    local x, y = Version.parse(a), Version.parse(b)
    if not x or not y then
        return nil
    end
    for i = 1, 3 do
        if x[i] ~= y[i] then
            return x[i] > y[i] and 1 or -1
        end
    end
    return 0
end

function Version.newer(a, b)
    return Version.compare(a, b) == 1
end

return Version
