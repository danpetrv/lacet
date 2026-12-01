-- The app window: the status strip (the time, Wi-Fi, the battery: as over a book, and as in the
-- old app), the current screen, the bottom tabs; over the whole screen.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local TopContainer = require("ui/widget/container/topcontainer")

local Status = require("lacet.ui.kit.status")
local TabBar = require("lacet.ui.kit.tabbar")

local TABS = {
    { id = "library", text = "Библиотека" },
    { id = "showcase", text = "Витрины" },
    { id = "search", text = "Поиск" },
    { id = "settings", text = "Настройки" },
}

-- A screen: { title, build(ctx, width, height), listens = { event = true } }. Each tab has its
-- own stack: a list opened from the library sits on the library tab until «‹».
local Shell = InputContainer:extend({
    app = nil,
    screens = nil, -- id -> screen
    current = "library",
    covers_fullscreen = true, -- nothing under it needs painting
    on_close_app = nil,
})

-- What the app announces that may change what a screen shows.
local EVENTS = {
    "library_changed",
    "cover_ready",
    "signed_out",
    "library_failed",
    "account_changed",
    "book_whole",
    "search_changed",
    "showcase_changed",
}

function Shell:init()
    local screen = Device.screen
    self.dimen = Geom:new({ x = 0, y = 0, w = screen:getWidth(), h = screen:getHeight() })
    self.stacks = {}
    for _, name in ipairs(EVENTS) do
        self.app.events:on(name, function()
            local top = self:top()
            if top.listens and top.listens[name] then
                self:refresh_soon()
            end
        end)
    end
    -- A session that ended by itself is news the person must hear, whatever screen is up.
    self.app.events:on("signed_out", function(id)
        local p = self.app.providers:get(id)
        self:notify(
            (p and p.title or id)
                .. ": сессия истекла. Войдите снова в Настройках"
        )
    end)
    self:build()
end

function Shell:notify(text)
    self.last_notice = text
    UIManager:show(Notification:new({ text = text }))
end

function Shell:top()
    local stack = self.stacks[self.current]
    return stack and stack[#stack] or self.screens[self.current]
end

-- Several events in a row (covers arriving) give one repaint.
function Shell:refresh_soon()
    if self.refresh_pending then
        return
    end
    self.refresh_pending = true
    UIManager:scheduleIn(0.3, function()
        self.refresh_pending = false
        self:refresh()
    end)
end

function Shell:refresh()
    self:build()
    if UIManager:isWidgetShown(self) then
        UIManager:setDirty(self, "ui")
    end
end

-- The screen on top is about to give way (a search line open over it closes).
function Shell:leave()
    local top = self:top()
    if top and top.on_leave then
        top.on_leave()
    end
end

-- Opens a screen over the current one, on this tab.
function Shell:push(screen)
    self:leave()
    local stack = self.stacks[self.current] or {}
    stack[#stack + 1] = screen
    self.stacks[self.current] = stack
    self:refresh()
end

function Shell:pop()
    local stack = self.stacks[self.current]
    if stack and #stack > 0 then
        self:leave()
        table.remove(stack)
        self:refresh()
    end
end

function Shell:build()
    local w, h = self.dimen.w, self.dimen.h
    self.tabbar = TabBar:new({
        tabs = TABS,
        selected = self.current,
        width = w,
        show_parent = self,
        on_select = function(id)
            self:select(id)
        end,
    })
    local tabs_h = self.tabbar:getSize().h
    local status = Status:new({ width = w, owner = self })
    local body_h = h - tabs_h - Status.height()
    local body = self:top().build({ app = self.app, shell = self }, w, body_h)
    -- The screen's area has a fixed size: a short screen must not pull the tabs up and leave
    -- what was painted before showing under it.
    self[1] = FrameContainer:new({
        width = w,
        height = h,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = 0,
        VerticalGroup:new({
            align = "left",
            status,
            TopContainer:new({ dimen = Geom:new({ w = w, h = body_h }), body }),
            self.tabbar,
        }),
    })
end

-- Shown (again): when a book opens the window is closed, and KOReader frees what it showed (a
-- TextBoxWidget its picture); the same window shown again must not paint what was freed.
function Shell:onShow()
    self:build()
end

-- A tap on a tab: that tab, from its first screen.
function Shell:show(id)
    if not self.screens[id] then
        return
    end
    self:leave()
    self.current = id
    self.stacks[id] = nil
    self:refresh()
end

-- A tap on a tab: show it, and let its screen do what it does when chosen (the search line opens
-- with the keyboard).
function Shell:select(id)
    self:show(id)
    local top = self.screens[id]
    if self.current == id and top and top.on_select then
        top.on_select({ app = self.app, shell = self })
    end
end

function Shell:title()
    return self:top().title
end

function Shell:close_app()
    if self.on_close_app then
        self.on_close_app()
    end
end

-- The Back key on Kindles with buttons, or a stray close: one screen back, never out of the app.
function Shell:onClose()
    self:pop()
    return true
end

return Shell
