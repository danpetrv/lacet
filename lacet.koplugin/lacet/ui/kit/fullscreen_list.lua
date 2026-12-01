-- A list on the whole screen, as the old app's table of contents and notes: the status strip,
-- «‹» and the title in the middle, rows parted by thin lines, «‹ 1 / N ›» when they do not fit.
-- A swipe turns the page. Subclasses give rows (a list) and row(i, width, height).
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("lacet.ui.kit.base")
local IconButton = require("lacet.ui.kit.iconbutton")
local Status = require("lacet.ui.kit.status")

local FullscreenList = InputContainer:extend({
    covers_fullscreen = true,
    title = "",
    rows = nil,
    row_h = 66, -- unscaled
    empty_text = "",
    page = 1,
})

local BAR_H, PAGER_H = 60, 60

function FullscreenList:init()
    local screen = Device.screen
    self.dimen = Geom:new({ x = 0, y = 0, w = screen:getWidth(), h = screen:getHeight() })
    self.rows = self.rows or {}
    self.per_page = math.max(
        1,
        math.floor(
            (self.dimen.h - Status.height() - Base.px(BAR_H + PAGER_H)) / (Base.px(self.row_h) + Base.px(1))
        )
    )
    self.ges_events = {
        Swipe = {
            GestureRange:new({
                ges = "swipe",
                range = function()
                    return self.dimen
                end,
            }),
        },
    }
    self:build()
end

function FullscreenList:pages()
    return math.max(1, math.ceil(#self.rows / self.per_page))
end

local function line(w)
    return LineWidget:new({ dimen = Geom:new({ w = w, h = Base.px(1) }), background = Base.LIGHT })
end

function FullscreenList:build()
    local W, H = self.dimen.w, self.dimen.h
    self.page = math.max(1, math.min(self.page, self:pages()))
    local bar_h = Base.px(BAR_H)
    local back = IconButton:new({
        name = "chevron-left",
        size = Base.px(36),
        callback = function()
            self:close()
        end,
    })
    local body = VerticalGroup:new({
        align = "left",
        Status:new({ width = W, owner = self }),
        OverlapGroup:new({
            dimen = Geom:new({ w = W, h = bar_h }),
            CenterContainer:new({
                dimen = Geom:new({ w = W, h = bar_h }),
                Base.text(self.title, 20, { bold = true }),
            }),
            LeftContainer:new({
                dimen = Geom:new({ w = W, h = bar_h }),
                FrameContainer:new({ bordersize = 0, padding = 0, padding_left = Base.px(8), back }),
            }),
        }),
        line(W),
    })
    local row_h = Base.px(self.row_h)
    local first = (self.page - 1) * self.per_page + 1
    local last = math.min(first + self.per_page - 1, #self.rows)
    for i = first, last do
        body[#body + 1] = VerticalGroup:new({ align = "left", self:row(i, W, row_h), line(W) })
    end
    if #self.rows == 0 then
        body[#body + 1] = CenterContainer:new({
            dimen = Geom:new({ w = W, h = row_h * 2 }),
            Base.text(self.empty_text, 17, { color = Base.GREY }),
        })
    end
    if self:pages() > 1 then
        local pager_h = Base.px(PAGER_H)
        local used = Status.height() + bar_h + Base.px(1) + (last - first + 1) * (row_h + Base.px(1))
        body[#body + 1] = Base.gap(math.max(0, H - used - pager_h))
        local function arrow(name, to)
            return IconButton:new({
                name = name,
                size = Base.px(32),
                callback = function()
                    self:go(to)
                end,
            })
        end
        body[#body + 1] = CenterContainer:new({
            dimen = Geom:new({ w = W, h = pager_h }),
            HorizontalGroup:new({
                align = "center",
                arrow("chevron-left", self.page - 1),
                HorizontalSpan:new({ width = Base.px(60) }),
                Base.text(self.page .. " / " .. self:pages(), 17),
                HorizontalSpan:new({ width = Base.px(60) }),
                arrow("chevron-right", self.page + 1),
            }),
        })
    end
    self[1] = FrameContainer:new({
        width = W,
        height = H,
        bordersize = 0,
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        body,
    })
end

function FullscreenList:refresh()
    self:build()
    UIManager:setDirty(self, "ui")
end

function FullscreenList:go(page)
    if page >= 1 and page <= self:pages() and page ~= self.page then
        self.page = page
        self:refresh()
    end
end

function FullscreenList:onSwipe(_, ges)
    if ges.direction == "west" then
        self:go(self.page + 1)
    elseif ges.direction == "east" then
        self:go(self.page - 1)
    end
    return true
end

function FullscreenList:close()
    UIManager:close(self, "ui")
end

function FullscreenList:onClose()
    self:close()
    return true
end

return FullscreenList
