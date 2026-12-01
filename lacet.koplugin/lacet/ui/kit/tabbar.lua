-- The bottom tabs: Библиотека · Витрины · Поиск · Настройки, an icon over a caption.
-- The selected one is black and bold, the others grey.
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local ICONS = (debug.getinfo(1, "S").source:match("^@(.*)/ui/kit/[^/]*$") or ".") .. "/icons"

local Cell = InputContainer:extend({
    tab = nil,
    selected = false,
    width = nil,
    callback = nil,
})

function Cell:init()
    local screen = Device.screen
    local side = screen:scaleBySize(30)
    local icon = ImageWidget:new({
        file = ICONS .. "/tab." .. self.tab.id .. (self.selected and "" or ".idle") .. ".svg",
        width = side,
        height = side,
        alpha = true,
        is_icon = true,
    })
    local caption = TextWidget:new({
        text = self.tab.text,
        face = Font:getFace("cfont", 14),
        bold = self.selected,
        fgcolor = self.selected and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
    })
    local content = VerticalGroup:new({
        VerticalSpan:new({ width = Size.padding.default }),
        icon,
        VerticalSpan:new({ width = Size.padding.small }),
        caption,
        VerticalSpan:new({ width = Size.padding.default }),
    })
    self.dimen = Geom:new({ w = self.width, h = content:getSize().h })
    self[1] = CenterContainer:new({ dimen = self.dimen:copy(), content })
    self.ges_events = {
        TapTab = {
            GestureRange:new({
                ges = "tap",
                range = function()
                    return self.dimen
                end,
            }),
        },
    }
end

function Cell:onTapTab()
    if self.callback then
        self.callback()
    end
    return true
end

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
        row[#row + 1] = Cell:new({
            tab = tab,
            selected = tab.id == self.selected,
            width = cell,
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
