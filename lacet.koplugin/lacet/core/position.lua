-- A reading position inside the app: KOReader's xpointer (where the reader is), the percent of
-- the book, the service's form of it (an EPUB CFI range for Yandex: the start is the first
-- character on screen, the end the start of the next page) and when it was taken (unix time).
local Position = {}

function Position.new(t)
    local percent = tonumber(t.percent)
    if percent then
        percent = math.max(0, math.min(100, percent))
    end
    return {
        xpointer = t.xpointer,
        percent = percent,
        cfi = t.cfi and { start = t.cfi.start, end_ = t.cfi.end_ } or nil,
        at = t.at,
    }
end

return Position
