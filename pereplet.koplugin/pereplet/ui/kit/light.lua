-- The light and its warmth as sliders between two icons, for whatever Kindle has them: one
-- widget for «Аа» over a book and for the shade.
local Device = require("device")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")
local Slider = require("pereplet.ui.kit.slider")

local ICONS = (debug.getinfo(1, "S").source:match("^@(.*)/ui/kit/[^/]*$") or ".") .. "/icons"

local Light = {}

local function icon(name, side)
    return ImageWidget:new({
        file = ICONS .. "/" .. name .. ".svg",
        width = side,
        height = side,
        alpha = true,
        is_icon = true,
    })
end

local function slider_row(inner, show_parent, low, high, ratio, set)
    local side = Base.px(30)
    local gap = Base.px(14)
    return HorizontalGroup:new({
        align = "center",
        icon(low, side),
        HorizontalSpan:new({ width = gap }),
        Slider:new({
            width = inner - 2 * side - 2 * gap,
            ratio = ratio,
            show_parent = show_parent,
            on_commit = set,
        }),
        HorizontalSpan:new({ width = gap }),
        icon(high, side),
    })
end

-- inner: the width to fill; show_parent: the widget shown (repaints go to it).
-- -> a VerticalGroup with a row for each, or nil when the Kindle has neither.
function Light.rows(inner, show_parent)
    local has_light, has_warmth = Device:hasFrontlight(), Device:hasNaturalLight()
    if not has_light and not has_warmth then
        return nil
    end
    local powerd = Device:getPowerDevice()
    local group = VerticalGroup:new({ align = "center" })
    if has_light then
        group[#group + 1] = slider_row(
            inner,
            show_parent,
            "sun-dim",
            "sun",
            powerd:frontlightIntensity() / powerd.fl_max,
            function(r)
                powerd:setIntensity(math.floor(r * powerd.fl_max + 0.5))
            end
        )
    end
    if has_warmth then
        if #group > 0 then
            group[#group + 1] = Base.gap(Base.px(8))
        end
        group[#group + 1] = slider_row(
            inner,
            show_parent,
            "snowflake",
            "flame",
            powerd:frontlightWarmth() / 100,
            function(r)
                powerd:setWarmth(math.floor(r * 100 + 0.5))
            end
        )
    end
    return group
end

return Light
