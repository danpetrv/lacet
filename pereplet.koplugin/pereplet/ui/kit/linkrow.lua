-- An author, a series or a serial in a list: a framed letter where a cover would be, the name,
-- and what it is («Автор · 14 произведений»).
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")

local LinkRow = {}

-- The first letter of a UTF-8 string.
local function initial(s)
    return (s or "?"):match("^[%z\1-\127\194-\244][\128-\191]*") or "?"
end

-- opts: link, width, height, on_tap(link).
function LinkRow.new(opts)
    local link, w, h = opts.link, opts.width, opts.height
    local box_h = h - Base.px(16)
    local box_w = math.floor(box_h * 2 / 3)
    local gap = Base.px(16)
    local text_w = w - box_w - gap
    local box = FrameContainer:new({
        bordersize = Base.px(1),
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new({
            dimen = Geom:new({ w = box_w - 2 * Base.px(1), h = box_h - 2 * Base.px(1) }),
            Base.text(initial(link.title), math.floor(box_w * 0.4), { bold = true, color = Base.GREY }),
        }),
    })
    local lines = VerticalGroup:new({
        align = "left",
        Base.text(link.title, 18, { bold = true, max_width = text_w }),
    })
    if link.subtitle then
        lines[#lines + 1] = Base.gap(Base.px(4))
        lines[#lines + 1] = Base.text(link.subtitle, 15, { color = Base.GREY, max_width = text_w })
    end
    local row = LeftContainer:new({
        dimen = Geom:new({ w = w, h = h }),
        HorizontalGroup:new({ align = "center", box, HorizontalSpan:new({ width = gap }), lines }),
    })
    return Base.tap(row, function()
        opts.on_tap(link)
    end)
end

return LinkRow
