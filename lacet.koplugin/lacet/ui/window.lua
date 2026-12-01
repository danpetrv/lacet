-- An app's screen over the book (the settings from the reader's «≡»): the status strip, «‹»,
-- and the screen, on the whole screen. It gives the screen what the app window gives it
-- (push, pop, refresh, show, close_app), so the same screens work here.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local TopContainer = require("ui/widget/container/topcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("lacet.ui.kit.base")
local IconButton = require("lacet.ui.kit.iconbutton")
local Status = require("lacet.ui.kit.status")

local Window = InputContainer:extend({
    name = "LacetWindow",
    covers_fullscreen = true,
    app = nil,
    screen = nil,
})

local EVENTS = { "library_changed", "signed_out", "account_changed" }

function Window:init()
    local screen = Device.screen
    self.dimen = Geom:new({ x = 0, y = 0, w = screen:getWidth(), h = screen:getHeight() })
    self.stack = { self.screen }
    self.tokens = {}
    for _, name in ipairs(EVENTS) do
        self.tokens[#self.tokens + 1] = self.app.events:on(name, function()
            local top = self:top()
            if top.listens and top.listens[name] then
                self:refresh()
            end
        end)
    end
    self:build()
end

function Window:top()
    return self.stack[#self.stack]
end

function Window:title()
    return self:top().title
end

function Window:build()
    local w, h = self.dimen.w, self.dimen.h
    local back = IconButton:new({
        name = "chevron-left",
        size = Base.px(36),
        callback = function()
            self:pop()
        end,
    })
    local head = VerticalGroup:new({
        align = "left",
        Status:new({ width = w, owner = self }),
        FrameContainer:new({ bordersize = 0, padding = 0, padding_left = Base.px(8), back }),
    })
    local head_h = head:getSize().h
    head:resetLayout()
    local body = self:top().build({ app = self.app, shell = self }, w, h - head_h)
    head[#head + 1] = TopContainer:new({ dimen = Geom:new({ w = w, h = h - head_h }), body })
    self[1] = FrameContainer:new({
        width = w,
        height = h,
        bordersize = 0,
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        head,
    })
end

function Window:refresh()
    self:build()
    UIManager:setDirty(self, "ui")
end

function Window:push(screen)
    self.stack[#self.stack + 1] = screen
    self:refresh()
end

-- «‹»: one screen back; from the first one, back to the book.
function Window:pop()
    if #self.stack > 1 then
        table.remove(self.stack)
        self:refresh()
    else
        self:close()
    end
end

-- A screen asking for a tab of the app (after signing in, say): back to the book.
function Window:show()
    self:close()
end

-- The power button over a book: the book is closed first, so KOReader keeps its place and notes.
function Window:close_app()
    self:close()
    local view = self.app.reading_view
    if view and view.ui and view.ui.document then
        view.ui:onClose()
    end
    if self.app.shell then
        self.app.shell:close_app()
    end
end

function Window:close()
    for _, token in ipairs(self.tokens) do
        self.app.events:off(token)
    end
    self.tokens = {}
    UIManager:close(self, "ui")
end

function Window:onClose()
    self:pop()
    return true
end

return Window
