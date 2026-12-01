-- Paths inside an EPUB: an href is relative to the file that names it (the OPF, a chapter),
-- percent-encoded, may carry a #fragment. Anything that would leave the book is refused.
local Paths = {}

local function unescape(s)
    return (s:gsub("%%(%x%x)", function(h)
        return string.char(tonumber(h, 16))
    end))
end

-- from: the path of the file the href is written in. Returns the path inside the book, or nil.
function Paths.resolve(from, href)
    if type(href) ~= "string" then
        return nil
    end
    href = href:gsub("#.*$", "")
    if href == "" or href:match("^%a[%w+.-]*:") then
        return nil
    end
    href = unescape(href)
    if href:sub(1, 1) == "/" or href:find("%c") then
        return nil
    end
    local parts = {}
    local dir = from and from:match("^(.*)/") or ""
    for part in (dir .. "/" .. href):gmatch("[^/]+") do
        if part == ".." then
            if #parts == 0 then
                return nil
            end
            parts[#parts] = nil
        elseif part ~= "." then
            parts[#parts + 1] = part
        end
    end
    if #parts == 0 then
        return nil
    end
    return table.concat(parts, "/")
end

-- The name a part is stored under on the device: what FAT32 refuses in a file name (and "%"
-- itself, to keep it one to one) as %XX.
function Paths.storage(path)
    return (
        path:gsub('[%%:%?%*"<>|\\]', function(c)
            return string.format("%%%02X", c:byte())
        end)
    )
end

return Paths
