-- A screen that is not built yet: its title and «Скоро». Step 1 has four of these.
local Font = require("ui/font")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local CenterContainer = require("ui/widget/container/centercontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local FrameContainer = require("ui/widget/container/framecontainer")
local OverlapGroup = require("ui/widget/overlapgroup")

local Placeholder = {}

-- title: the screen's heading; header_extra: an optional widget on the right of the heading;
-- footnote: an optional line under «Скоро».
function Placeholder.build(title, width, height, header_extra, footnote)
    local heading = TextWidget:new({ text = title, face = Font:getFace("tfont", 28), bold = true })
    local header = OverlapGroup:new({
        dimen = Geom:new({ w = width - 2 * Size.padding.large, h = heading:getSize().h }),
        heading,
    })
    if header_extra then
        header_extra.overlap_align = "right"
        header[#header + 1] = header_extra
    end
    local body_h = height - heading:getSize().h - 2 * Size.padding.large
    return VerticalGroup:new({
        align = "left",
        FrameContainer:new({ bordersize = 0, padding = Size.padding.large, header }),
        CenterContainer:new({
            dimen = Geom:new({ w = width, h = math.max(body_h - Size.padding.large, 0) }),
            VerticalGroup:new({
                TextWidget:new({ text = "Скоро", face = Font:getFace("cfont", 20) }),
                VerticalSpan:new({ width = Size.span.vertical_large }),
                footnote and TextWidget:new({ text = footnote, face = Font:getFace("cfont", 16) }) or nil,
            }),
        }),
    })
end

return Placeholder
