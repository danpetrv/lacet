-- The bottom tabs: Библиотека · Витрины · Поиск · Настройки. The selected one is bold.
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local LineWidget = require("ui/widget/linewidget")
local Size = require("ui/size")
local VerticalGroup = require("ui/widget/verticalgroup")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local TabBar = WidgetContainer:extend({
    tabs = nil, -- { { id = "library", text = "Библиотека" }, ... }
    selected = nil,
    width = nil,
    on_select = nil, -- function(id)
    show_parent = nil,
})

function TabBar:init()
    local row = HorizontalGroup:new({})
    local cell = math.floor(self.width / #self.tabs)
    for _, tab in ipairs(self.tabs) do
        local selected = tab.id == self.selected
        row[#row + 1] = Button:new({
            text = tab.text,
            width = cell,
            bordersize = 0,
            margin = 0,
            padding = Size.padding.large,
            text_font_bold = selected,
            text_font_size = 16,
            fgcolor = selected and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
            show_parent = self.show_parent,
            callback = function()
                if self.on_select then
                    self.on_select(tab.id)
                end
            end,
        })
    end
    self[1] = VerticalGroup:new({
        LineWidget:new({ dimen = Geom:new({ w = self.width, h = Size.line.medium }) }),
        row,
    })
end

function TabBar:labels()
    local out = {}
    for i, tab in ipairs(self.tabs) do
        out[i] = tab.text
    end
    return out
end

return TabBar
