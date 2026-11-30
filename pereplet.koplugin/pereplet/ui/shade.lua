-- The shade: a swipe down on any screen of the app (the library, a book, the settings) pulls it
-- over the top of the screen. The status strip; round tiles with a caption — airplane mode,
-- Wi-Fi, the dark theme (black when on), «Синхр.» and «Все настройки» (these two close the shade
-- first); then the light and its warmth. A tap or a swipe below it puts it away.
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Event = require("ui/event")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local Base = require("pereplet.ui.kit.base")
local Light = require("pereplet.ui.kit.light")
local Sheet = require("pereplet.ui.kit.sheet")
local Status = require("pereplet.ui.kit.status")

local ICONS = (debug.getinfo(1, "S").source:match("^@(.*)/ui/[^/]*$") or ".") .. "/icons"

-- A round tile: a black ring with a black icon; when on, a black disc with a white icon.
local Circle = WidgetContainer:extend({ size = 0, icon = nil, on = false })

function Circle:init()
    self.dimen = Geom:new({ w = self.size, h = self.size })
    self.icon_size = math.floor(self.size * 0.45)
    self.image = ImageWidget:new({
        file = ICONS .. "/" .. self.icon .. ".svg",
        width = self.icon_size,
        height = self.icon_size,
        alpha = true,
        -- Black and white: the dark theme inverts it with the screen, not once more.
        is_icon = true,
    })
end

function Circle:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local r = math.floor(self.size / 2)
    local s = self.icon_size
    local ix, iy = x + math.floor((self.size - s) / 2), y + math.floor((self.size - s) / 2)
    if self.on then
        bb:paintCircle(x + r, y + r, r, Blitbuffer.COLOR_BLACK)
        -- The icon is drawn black on white and the square turned over: white on black.
        bb:paintRect(ix, iy, s, s, Blitbuffer.COLOR_WHITE)
        self.image:paintTo(bb, ix, iy)
        bb:invertRect(ix, iy, s, s)
    else
        bb:paintCircle(x + r, y + r, r, Blitbuffer.COLOR_BLACK, Base.px(2))
        self.image:paintTo(bb, ix, iy)
    end
end

function Circle:free()
    self.image:free()
end

local Shade = InputContainer:extend({
    name = "PerepletShade",
    -- No shade over the shade.
    no_shade = true,
    app = nil,
    radio = nil,
    actions = nil, -- { sync = fn, settings = fn }
})

function Shade:init()
    local screen = Device.screen
    self.dimen = Geom:new({ x = 0, y = 0, w = screen:getWidth(), h = screen:getHeight() })
    local everywhere = function()
        return self.dimen
    end
    self.ges_events = {
        TapAround = { GestureRange:new({ ges = "tap", range = everywhere }) },
        SwipeAround = { GestureRange:new({ ges = "swipe", range = everywhere }) },
    }
    self:build()
end

-- The tiles, each { id, label, icon, on }.
function Shade:tiles()
    return {
        { id = "airplane", label = "Авиарежим", icon = "plane", on = self.radio:airplane() },
        { id = "wifi", label = "Wi‑Fi", icon = "wifi", on = self.radio:wifi() },
        {
            id = "dark",
            label = "Тёмная тема",
            icon = "moon",
            on = G_reader_settings:isTrue("night_mode"),
        },
        { id = "sync", label = "Синхр.", icon = "refresh-cw", on = false },
        { id = "settings", label = "Все настройки", icon = "tab.settings", on = false },
    }
end

function Shade:build()
    local W = self.dimen.w
    local pad = Base.px(16)
    local inner = W - 2 * pad
    local cell = math.floor(inner / 5)
    local row = HorizontalGroup:new({ align = "top" })
    self.state = {}
    for _, t in ipairs(self:tiles()) do
        self.state[t.id] = t.on
        local tile = VerticalGroup:new({
            align = "center",
            Circle:new({ size = Base.px(64), icon = t.icon, on = t.on }),
            Base.gap(Base.px(8)),
            Base.text(t.label, 14, { max_width = cell - Base.px(4) }),
        })
        row[#row + 1] = Base.tap(
            CenterContainer:new({ dimen = Geom:new({ w = cell, h = tile:getSize().h }), tile }),
            function()
                self:tap(t.id)
            end
        )
    end
    local content = VerticalGroup:new({
        align = "center",
        Status:new({ width = inner }),
        Base.gap(Base.px(16)),
        row,
    })
    local light = Light.rows(inner, self)
    if light then
        content[#content + 1] = Base.gap(Base.px(20))
        content[#content + 1] = light
    end
    content[#content + 1] = Base.gap(Base.px(12))
    local sheet = Sheet.new({
        width = W,
        edge = "top",
        content = FrameContainer:new({ bordersize = 0, padding = pad, padding_top = Base.px(4), content }),
    })
    self.area = Geom:new({ x = 0, y = 0, w = W, h = sheet:getSize().h })
    self[1] = OverlapGroup:new({ dimen = self.dimen:copy(), allow_mirroring = false, sheet })
end

function Shade:rebuild()
    local before = self.area
    self:build()
    UIManager:setDirty("all", "ui", before:combine(self.area))
end

function Shade:tap(id)
    local after = function()
        if UIManager:isWidgetShown(self) then
            self:rebuild()
        end
    end
    if id == "airplane" then
        self.radio:set_airplane(not self.state.airplane, after)
        self:rebuild()
    elseif id == "wifi" then
        self.radio:set_wifi(not self.state.wifi, after)
        self:rebuild()
    elseif id == "dark" then
        -- As KOReader's own menu does it: whoever is under us inverts the screen.
        UIManager:broadcastEvent(Event:new("ToggleNightMode"))
        self:rebuild()
    elseif self.actions and self.actions[id] then
        self:close()
        self.actions[id]()
    end
end

function Shade:onShow()
    UIManager:setDirty(self, "ui", self.area)
end

function Shade:close()
    UIManager:close(self, "ui", self.area)
end

function Shade:onTapAround(_, ges)
    if not ges.pos:intersectWith(self.area) then
        self:close()
    end
    return true
end

function Shade:onSwipeAround(_, ges)
    if ges.direction == "north" or not ges.pos:intersectWith(self.area) then
        self:close()
    end
    return true
end

function Shade:onNetworkConnected()
    self:rebuild()
end

function Shade:onNetworkDisconnected()
    self:rebuild()
end

-- Taking the swipe down before any screen does ---------------------------------------------

local opener

local function topmost()
    local stack = UIManager._window_stack
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if not w.toast then
            return w
        end
    end
    return nil
end

-- Whether an event is a swipe down that should bring the shade: not while asleep, not over
-- itself (or another widget that says no_shade), not while the keyboard is up (its keys take
-- swipes for their other letters).
function Shade.wants(event)
    if not opener or event.handler ~= "onGesture" then
        return false
    end
    local ges = event.args and event.args[1]
    if type(ges) ~= "table" or ges.ges ~= "swipe" or ges.direction ~= "south" then
        return false
    end
    if Device.screen_saver_mode then
        return false
    end
    local top = topmost()
    if not top or top.no_shade then
        return false
    end
    for _, entry in ipairs(UIManager._window_stack) do
        if entry.widget.name == "VirtualKeyboard" then
            return false
        end
    end
    return true
end

-- Shows the shade; returns it.
function Shade.open()
    return opener and opener()
end

-- Once per run, in app mode. actions: { sync = fn, settings = fn }; radio: platform/radio.
function Shade.install(app, actions, radio)
    if opener then
        return
    end
    opener = function()
        local shade = Shade:new({ app = app, actions = actions, radio = radio })
        UIManager:show(shade)
        return shade
    end
    local send = UIManager.sendEvent
    UIManager.sendEvent = function(um, event)
        if Shade.wants(event) then
            Shade.open()
            return true
        end
        return send(um, event)
    end
end

return Shade
