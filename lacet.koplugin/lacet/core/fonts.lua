-- Which of the device's fonts «Аа» offers for a book, in what order.
local Fonts = {}

-- KOReader's faces for other scripts and for its own interface: never offered for a book.
local INTERFACE = {
    "CJK",
    "Arabic",
    "Bengali",
    "Devanagari",
    "Naskh",
    "Symbol",
    "Dingbats",
    "Mono",
    "Nerd",
    "Nimbus",
}
-- Offered first, in this order, when the device has them; the rest keep the device's order.
local FIRST = { ["Noto Serif"] = 1, ["FreeSerif"] = 2, ["Noto Sans"] = 3, ["FreeSans"] = 4 }

local function for_books(name)
    for _, word in ipairs(INTERFACE) do
        if name:find(word, 1, true) then
            return false
        end
    end
    return true
end

function Fonts.order(faces)
    local ranked, taken = {}, {}
    for i, name in ipairs(faces) do
        if not taken[name] and for_books(name) then
            taken[name] = true
            ranked[#ranked + 1] = { name = name, rank = FIRST[name] or (#FIRST + 100 + i) }
        end
    end
    table.sort(ranked, function(a, b)
        return a.rank < b.rank
    end)
    local names = {}
    for i, r in ipairs(ranked) do
        names[i] = r.name
    end
    return names
end

-- The font `delta` steps from `current`, round; the first one if current is not offered.
function Fonts.step(list, current, delta)
    local n = #list
    if n == 0 then
        return nil
    end
    local at
    for i = 1, n do
        if list[i] == current then
            at = i
        end
    end
    if not at then
        return list[1]
    end
    return list[(at - 1 + delta) % n + 1]
end

-- The dots under the font's name: at most seven, the current one as near the middle as can be.
-- Returns the first and the last font that get a dot.
function Fonts.dots(count, current)
    local most = 7
    if count <= most then
        return 1, count
    end
    local first = math.max(1, math.min(current - 3, count - most + 1))
    return first, first + most - 1
end

return Fonts
