-- The app window: the current screen above the bottom tabs, over the whole screen.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local TabBar = require("pereplet.ui.kit.tabbar")

local TABS = {
    { id = "library", text = "Библиотека" },
    { id = "showcase", text = "Витрины" },
    { id = "search", text = "Поиск" },
    { id = "settings", text = "Настройки" },
}

local Shell = InputContainer:extend({
    app = nil,
    screens = nil, -- id -> { title, build(ctx, width, height) }
    current = "library",
    covers_fullscreen = true, -- nothing under it needs painting
    on_close_app = nil,
})

function Shell:init()
    local screen = Device.screen
    self.dimen = Geom:new({ x = 0, y = 0, w = screen:getWidth(), h = screen:getHeight() })
    self:build()
end

function Shell:build()
    local w, h = self.dimen.w, self.dimen.h
    self.tabbar = TabBar:new({
        tabs = TABS,
        selected = self.current,
        width = w,
        show_parent = self,
        on_select = function(id)
            self:show(id)
        end,
    })
    local tabs_h = self.tabbar:getSize().h
    local screen = self.screens[self.current]
    local body = screen.build({ app = self.app, shell = self }, w, h - tabs_h)
    self[1] = FrameContainer:new({
        dimen = self.dimen:copy(),
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = 0,
        VerticalGroup:new({
            align = "left",
            FrameContainer:new({
                bordersize = 0,
                padding = 0,
                width = w,
                height = h - tabs_h,
                body,
            }),
            self.tabbar,
        }),
    })
end

function Shell:show(id)
    if not self.screens[id] then
        return
    end
    self.current = id
    self:build()
    UIManager:setDirty(self, "ui")
end

function Shell:title()
    return self.screens[self.current].title
end

function Shell:close_app()
    if self.on_close_app then
        self.on_close_app()
    end
end

-- The Back key on Kindles with buttons, or a stray close: stay in the app.
function Shell:onClose()
    return true
end

return Shell
