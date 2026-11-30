-- A list that goes page by page: a heading with «‹» back and the count, rows that fit the
-- height, and «‹ 1 / 5 ›» at the bottom (a swipe turns the page too).
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local Size = require("ui/size")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local Base = require("pereplet.ui.kit.base")

local List = InputContainer:extend({
    title = nil,
    items = nil,
    page = 1,
    width = nil,
    height = nil,
    row_h = nil,
    row = nil, -- function(item, width, height) -> widget
    on_back = nil,
    on_page = nil, -- function(n)
    empty_text = "Здесь пока пусто",
    count = nil, -- the number after the title: #items by default, false for none
})

function List:pages()
    return math.max(1, math.ceil(#self.items / self.per_page))
end

function List:init()
    local w, pad = self.width, Base.px(24)
    local inner = w - 2 * pad
    local heading = HorizontalGroup:new({ align = "center" })
    if self.on_back then
        heading[#heading + 1] = Base.tap(Base.text("‹", 34, { bold = true }), self.on_back)
        heading[#heading + 1] = HorizontalSpan:new({ width = Base.px(16) })
    end
    local count = self.count
    if count == nil then
        count = #self.items
    end
    local title = count and (self.title .. " · " .. count) or self.title
    heading[#heading + 1] = Base.text(title, 24, { bold = true, max_width = inner - Base.px(60) })
    local head = FrameContainer:new({ bordersize = 0, padding = pad, padding_bottom = Base.px(12), heading })
    local foot_h = Base.px(64)
    local rows_h = self.height - head:getSize().h - foot_h - Size.line.medium
    self.per_page = math.max(1, math.floor(rows_h / self.row_h))
    self.page = math.max(1, math.min(self.page, self:pages()))

    local rows = VerticalGroup:new({ align = "left" })
    local first = (self.page - 1) * self.per_page + 1
    for i = first, math.min(first + self.per_page - 1, #self.items) do
        rows[#rows + 1] = self.row(self.items[i], inner, self.row_h)
    end
    if #self.items == 0 then
        rows[1] = CenterContainer:new({
            dimen = Geom:new({ w = inner, h = self.row_h }),
            Base.text(self.empty_text, 18, { color = Base.GREY }),
        })
    end
    local used = rows:getSize().h
    local footer = HorizontalGroup:new({ align = "center" })
    local arrow = function(text, enabled, to)
        local t = Base.text(text, 30, { bold = true, color = not enabled and Base.LIGHT or nil })
        if not enabled then
            return t
        end
        return Base.tap(t, function()
            self:go(to)
        end)
    end
    footer[1] = arrow("‹", self.page > 1, self.page - 1)
    footer[2] = HorizontalSpan:new({ width = Base.px(40) })
    footer[3] = Base.text(self.page .. " / " .. self:pages(), 18)
    footer[4] = HorizontalSpan:new({ width = Base.px(40) })
    footer[5] = arrow("›", self.page < self:pages(), self.page + 1)

    self.dimen = Geom:new({ w = w, h = self.height })
    self[1] = VerticalGroup:new({
        align = "left",
        head,
        FrameContainer:new({ bordersize = 0, padding = 0, padding_left = pad, rows }),
        VerticalSpan:new({ width = math.max(0, rows_h - used) }),
        LineWidget:new({ dimen = Geom:new({ w = w, h = Size.line.medium }) }),
        CenterContainer:new({ dimen = Geom:new({ w = w, h = foot_h }), footer }),
    })
    self.ges_events = {
        SwipeList = {
            GestureRange:new({
                ges = "swipe",
                range = function()
                    return self.dimen
                end,
            }),
        },
    }
end

function List:go(n)
    if n >= 1 and n <= self:pages() and n ~= self.page and self.on_page then
        self.on_page(n)
    end
end

function List:onSwipeList(_, ges)
    if ges.direction == "west" then
        self:go(self.page + 1)
    elseif ges.direction == "east" then
        self:go(self.page - 1)
    end
    return true
end

return List
