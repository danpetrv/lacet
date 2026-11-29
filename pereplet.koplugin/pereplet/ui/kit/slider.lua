-- A slider: a thick black line up to the knob, a light one after it, a round knob. A drag that
-- begins on it is its own until the finger lifts, wherever the finger goes; so are a quick swipe
-- along it and a press held before the drag. on_commit(ratio) comes when the finger lifts.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")

local Base = require("pereplet.ui.kit.base")

local Slider = InputContainer:extend({
    width = nil,
    ratio = 0,
    on_commit = nil,
    on_change = nil,
})

function Slider:init()
    self.knob = Base.px(30)
    self.dimen = Geom:new({ x = 0, y = 0, w = self.width, h = self.knob + Base.px(16) })
    local mine = function()
        return self.dimen
    end
    local anywhere = function()
        return Geom:new({ x = 0, y = 0, w = Device.screen:getWidth(), h = Device.screen:getHeight() })
    end
    self.ges_events = {
        SliderTouch = { GestureRange:new({ ges = "touch", range = mine }) },
        SliderTap = { GestureRange:new({ ges = "tap", range = mine }) },
        SliderSwipe = { GestureRange:new({ ges = "swipe", range = mine }) },
        SliderPan = { GestureRange:new({ ges = "pan", range = anywhere }) },
        SliderHoldPan = { GestureRange:new({ ges = "hold_pan", range = anywhere }) },
        SliderPanRelease = { GestureRange:new({ ges = "pan_release", range = anywhere }) },
        SliderHoldRelease = { GestureRange:new({ ges = "hold_release", range = anywhere }) },
    }
end

function Slider:getSize()
    return self.dimen
end

function Slider:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local r = math.floor(self.knob / 2)
    local track = self.width - self.knob
    local mid = y + math.floor(self.dimen.h / 2)
    local line = Base.px(6)
    local at = x + r + math.floor(track * self.ratio)
    bb:paintRect(x + r, mid - math.floor(line / 2), track, line, Blitbuffer.COLOR_LIGHT_GRAY)
    bb:paintRect(x + r, mid - math.floor(line / 2), at - x - r, line, Blitbuffer.COLOR_BLACK)
    bb:paintCircle(at, mid, r, Blitbuffer.COLOR_BLACK)
end

function Slider:follow(x)
    local r = math.floor(self.knob / 2)
    self.ratio = math.max(0, math.min(1, (x - self.dimen.x - r) / math.max(1, self.width - self.knob)))
    if self.on_change then
        self.on_change(self.ratio)
    end
    UIManager:setDirty(self.show_parent or self, "ui", self.dimen)
end

function Slider:commit()
    self.held = false
    if self.on_commit then
        self.on_commit(self.ratio)
    end
    return true
end

function Slider:onSliderTouch(_, ges)
    self.held = true
    self:follow(ges.pos.x)
    return true
end

function Slider:onSliderTap(_, ges)
    self:follow(ges.pos.x)
    return self:commit()
end

-- A quick swipe is a whole drag: it ends where the finger left the screen.
function Slider:onSliderSwipe(_, ges)
    local along = ({ east = 1, west = -1 })[ges.direction]
    if not along then
        return false
    end
    self:follow(ges.pos.x + along * (ges.distance or 0))
    return self:commit()
end

function Slider:onSliderPan(_, ges)
    if not self.held then
        return false
    end
    self:follow(ges.pos.x)
    return true
end

Slider.onSliderHoldPan = Slider.onSliderPan

function Slider:onSliderPanRelease(_, ges)
    if not self.held then
        return false
    end
    self:follow(ges.pos.x)
    return self:commit()
end

Slider.onSliderHoldRelease = Slider.onSliderPanRelease

return Slider
