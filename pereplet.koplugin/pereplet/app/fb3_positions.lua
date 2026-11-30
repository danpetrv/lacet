-- A reader's place in a one-file FB3 book (crengine's xpointer) as LitRes's FB3 path, and back,
-- over the book's index (core/fb3/path.lua). A path from the service may be another edition's
-- (LitRes keeps only the current file, a position may be older): if it is not in this book, or
-- its place is far from the service's percent, the percent decides.
local Path = require("pereplet.core.fb3.path")

local Fb3Positions = {}

-- Percentage points between the service's percent and the path's place beyond which the path
-- is not believed. A LitRes percent is about the pages; fonts differ, editions shift by a few.
Fb3Positions.FAR = 15

-- xp: the first character on screen; next_xp: the start of the next page (nil on the last).
-- -> { start, end_ } | nil
function Fb3Positions.to_point(index, xp, next_xp)
    local start = index and Path.from_xpointer(index, xp)
    if not start then
        return nil
    end
    return { start = start, end_ = (next_xp and Path.from_xpointer(index, next_xp)) or start }
end

function Fb3Positions.to_xpointer(index, start)
    return index and Path.to_xpointer(index, start) or nil
end

-- server: { start, percent }; page_ratio_of(xp) -> 0..1, where in the pages a place is.
-- -> { xp } (the path, to the letter) | { percent } | nil
function Fb3Positions.target(index, server, page_ratio_of)
    local xp = Fb3Positions.to_xpointer(index, server.start)
    local percent = type(server.percent) == "number" and server.percent or nil
    if not xp then
        return percent and { percent = percent } or nil
    end
    if percent then
        local ratio = page_ratio_of(xp)
        if ratio and math.abs(percent - ratio * 100) > Fb3Positions.FAR then
            return { percent = percent }
        end
    end
    return { xp = xp }
end

-- The page at `percent` of the book, as an xpointer.
function Fb3Positions.at_percent(doc, percent)
    local pages = doc:getPageCount()
    local page = math.max(1, math.min(pages, math.floor(percent / 100 * pages + 0.5)))
    return doc:getPageXPointer(page)
end

return Fb3Positions
