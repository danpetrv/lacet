-- A panel pressed to the top or the bottom edge of the screen, white, with a line on its
-- inner edge (the side that faces the page).
local Blitbuffer = require("ffi/blitbuffer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local LineWidget = require("ui/widget/linewidget")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")

local Sheet = {}

-- opts: width, edge ("top" | "bottom"), content.
function Sheet.new(opts)
    local line =
        LineWidget:new({ dimen = Geom:new({ w = opts.width, h = Base.px(1) }), background = Base.GREY })
    local body = FrameContainer:new({
        width = opts.width,
        bordersize = 0,
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        opts.content,
    })
    local group = VerticalGroup:new({ align = "left" })
    if opts.edge == "bottom" then
        group[1], group[2] = line, body
    else
        group[1], group[2] = body, line
    end
    return FrameContainer:new({
        bordersize = 0,
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        group,
    })
end

return Sheet
