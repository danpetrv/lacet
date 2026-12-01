-- The strip at the top of the reading panels and the app's own screens over a book: the time
-- on the left, Wi-Fi and the battery on the right. It reads them each time it is painted; while
-- its window (owner) is on the screen, it is painted again at each new minute.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local ImageWidget = require("ui/widget/imagewidget")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local Base = require("lacet.ui.kit.base")

local ICONS = (debug.getinfo(1, "S").source:match("^@(.*)/ui/kit/[^/]*$") or ".") .. "/icons"

local Status = WidgetContainer:extend({ width = nil, owner = nil })

-- Strips painted and not yet seen gone: the minute's repaint goes to them.
local live = setmetatable({}, { __mode = "k" })
local ticking = false

-- Repaints the strips whose window is on the screen; forgets the others. Returns how many.
function Status.tick_now()
    local n = 0
    for s in pairs(live) do
        if s.owner and UIManager:isWidgetShown(s.owner) then
            UIManager:setDirty(s.owner, "ui", s.dimen)
            n = n + 1
        else
            live[s] = nil
        end
    end
    return n
end

local function schedule()
    if ticking then
        return
    end
    ticking = true
    -- At the next minute, when the clock changes.
    UIManager:scheduleIn(60 - tonumber(os.date("%S")), function()
        ticking = false
        if Status.tick_now() > 0 then
            schedule()
        end
    end)
end

function Status.height()
    return Base.px(28)
end

function Status:init()
    self.dimen = Geom:new({ x = 0, y = 0, w = self.width, h = Status.height() })
end

local function battery()
    local ok, powerd = pcall(function()
        return Device:getPowerDevice()
    end)
    if not ok or not powerd or not powerd.getCapacity then
        return nil
    end
    return powerd:getCapacity(), powerd.isCharging and powerd:isCharging()
end

local function wifi_on()
    local ok, on = pcall(function()
        return require("ui/network/manager"):isWifiOn()
    end)
    return ok and on
end

-- A battery on its side, as the Kindle draws it; returns its width.
local function paint_battery(bb, right, middle, level, charging)
    local w, h = Base.px(24), Base.px(12)
    local nub_w, nub_h, line = Base.px(2), Base.px(6), Base.px(1)
    local black = Blitbuffer.COLOR_BLACK
    local x, y = right - nub_w - w, middle - math.floor(h / 2)
    bb:paintRect(x + w, middle - math.floor(nub_h / 2), nub_w, nub_h, black)
    bb:paintBorder(x, y, w, h, line, black)
    local inner = w - 4 * line
    local fill = math.floor(inner * math.max(0, math.min(100, level)) / 100)
    if fill > 0 then
        bb:paintRect(x + 2 * line, y + 2 * line, fill, h - 4 * line, black)
    end
    if charging then
        bb:paintRect(x + math.floor(w / 2) - line, y - line, 2 * line, h + 2 * line, Blitbuffer.COLOR_WHITE)
    end
    return w + nub_w
end

function Status:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    if self.owner then
        live[self] = true
        schedule()
    end
    local pad = Base.px(16)
    local middle = y + math.floor(self.dimen.h / 2)
    local time = Base.text(os.date("%H:%M"), 13)
    local th = time:getSize().h
    time:paintTo(bb, x + pad, middle - math.floor(th / 2))
    time:free()
    local right = x + self.width - pad
    local level, charging = battery()
    if level then
        right = right - paint_battery(bb, right, middle, level, charging) - Base.px(6)
        local pct = Base.text(level .. "%", 13)
        local size = pct:getSize()
        right = right - size.w
        pct:paintTo(bb, right, middle - math.floor(size.h / 2))
        pct:free()
        right = right - Base.px(10)
    end
    if wifi_on() then
        local side = Base.px(16)
        local icon = ImageWidget:new({
            file = ICONS .. "/wifi.svg",
            width = side,
            height = side,
            alpha = true,
            is_icon = true,
        })
        icon:paintTo(bb, right - side, middle - math.floor(side / 2))
        icon:free()
    end
end

return Status
