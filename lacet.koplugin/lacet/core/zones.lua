-- Where a tap on the page does what, as fractions of the screen. The list is in order of
-- precedence: an earlier zone wins where two overlap. Pixels (the progress line's height, the
-- corner's side) are turned into fractions of this screen, so the list is made again when the
-- screen turns.
local Zones = {}

local function zone(id, action, x, y, w, h)
    return { id = id, action = action, x = x, y = y, w = w, h = h }
end

-- at: { w, h (pixels), footer_h (pixels), mode = "sides" | "top_bottom" }
function Zones.layout(at)
    local corner = 0.1 * at.w
    local list = {
        zone("bookmark", "bookmark", 0.9, 0, 0.1, corner / at.h),
        zone("progress", "progress", 0, 1 - at.footer_h / at.h, 1, at.footer_h / at.h),
        zone("top", "panels", 0, 0, 1, 0.2),
    }
    if at.mode == "top_bottom" then
        list[#list + 1] = zone("back", "back", 0, 0, 1, 0.5)
        list[#list + 1] = zone("forward", "forward", 0, 0.5, 1, 0.5)
    else
        list[#list + 1] = zone("middle", "panels", 1 / 3, 0, 1 / 3, 1)
        list[#list + 1] = zone("back", "back", 0, 0, 1 / 3, 1)
        list[#list + 1] = zone("forward", "forward", 2 / 3, 0, 1 / 3, 1)
    end
    return list
end

return Zones
