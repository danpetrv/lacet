-- Small helpers every screen uses: sizes scaled to the screen, a line of text, a gap, and a
-- wrapper that makes any widget tappable.
local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")
local VerticalSpan = require("ui/widget/verticalspan")

local Base = {}

Base.GREY = Blitbuffer.COLOR_DARK_GRAY
Base.LIGHT = Blitbuffer.COLOR_LIGHT_GRAY

function Base.px(n)
    return Screen:scaleBySize(n)
end

-- A font size for text `px` pixels high: KOReader scales a font's size by the screen's density
-- itself, so a size taken from pixels is scaled back first.
function Base.font_size(px)
    return math.max(6, math.floor(px * 100 / Screen:scaleBySize(100) + 0.5))
end

-- opts: bold, color, max_width, face ("cfont" by default).
function Base.text(s, size, opts)
    opts = opts or {}
    return TextWidget:new({
        text = s,
        face = Font:getFace(opts.face or "cfont", size),
        bold = opts.bold,
        fgcolor = opts.color or Blitbuffer.COLOR_BLACK,
        max_width = opts.max_width,
    })
end

local ICONS = (debug.getinfo(1, "S").source:match("^@(.*)/ui/kit/[^/]*$") or ".") .. "/icons"

-- An icon of the app's own set (pereplet/icons/<name>.svg), side px, black on white.
function Base.icon(name, side)
    return require("ui/widget/imagewidget"):new({
        file = ICONS .. "/" .. name .. ".svg",
        width = side,
        height = side,
        alpha = true,
        is_icon = true,
    })
end

function Base.gap(h)
    return VerticalSpan:new({ width = h })
end

local Tap = InputContainer:extend({ callback = nil, hold = nil })

function Tap:init()
    local size = self[1]:getSize()
    self.dimen = Geom:new({ w = size.w, h = size.h })
    self.ges_events = {
        TapIt = {
            GestureRange:new({
                ges = "tap",
                range = function()
                    return self.dimen
                end,
            }),
        },
    }
end

function Tap:onTapIt()
    if self.callback then
        self.callback()
    end
    return true
end

-- The widget, answering a tap with callback().
function Base.tap(widget, callback)
    return Tap:new({ widget, callback = callback })
end

return Base
