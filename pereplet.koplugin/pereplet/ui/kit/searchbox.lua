-- The search line while it is typed in: shown right over the line the screen draws, with
-- KOReader's keyboard under it. «Найти» or Enter searches; a tap anywhere but the keyboard and
-- the line leaves it. The keyboard comes up Russian, and its globe switches Russian ⇄ English.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputText = require("ui/widget/inputtext")
local LeftContainer = require("ui/widget/container/leftcontainer")
local RightContainer = require("ui/widget/container/rightcontainer")
local UIManager = require("ui/uimanager")

local Base = require("pereplet.ui.kit.base")

local SearchBox = InputContainer:extend({
    is_always_active = true, -- the keyboard lies over the rest and passes on the taps it leaves
    text = "",
    hint = "",
    y = 0, -- where the line is on the screen
    x = 0, -- its left edge
    width = 0, -- of the line with «Найти»
    height = 0, -- of the line
    on_find = nil, -- function(text)
    on_close = nil,
})

SearchBox.LINE_H = 44
SearchBox.ICON = 26
SearchBox.FIND = "Найти"

-- The line's look, typed in or not: a rounded box with the magnifier, then «Найти» in bold.
-- inner: what goes after the magnifier; border: its width. -> the row, the box's width.
function SearchBox.row(inner_fn, width, height, border, color)
    local find = Base.text(SearchBox.FIND, 17, { bold = true })
    local find_w = find:getSize().w + Base.px(16)
    local box_w = width - find_w
    local icon = Base.px(SearchBox.ICON)
    local before, after = Base.px(12), Base.px(10)
    local inner_w = box_w - 2 * border - before - icon - after - Base.px(8)
    local box = FrameContainer:new({
        bordersize = border,
        radius = math.floor(height / 2),
        color = color or Blitbuffer.COLOR_BLACK,
        padding = 0,
        LeftContainer:new({
            dimen = Geom:new({ w = box_w - 2 * border, h = height - 2 * border }),
            HorizontalGroup:new({
                align = "center",
                HorizontalSpan:new({ width = before }),
                Base.icon("search", icon),
                HorizontalSpan:new({ width = after }),
                inner_fn(inner_w),
            }),
        }),
    })
    local find_box = RightContainer:new({ dimen = Geom:new({ w = find_w, h = height }), find })
    return box, find_box
end

-- Settings KOReader's keyboard reads: Russian first (the books are mostly Russian), and the
-- globe goes between Russian and English unless the person chose their own layouts.
local function russian_keyboard()
    local s = rawget(_G, "G_reader_settings")
    if not s then
        return
    end
    if #(s:readSetting("keyboard_layouts") or {}) == 0 then
        s:saveSetting("keyboard_layouts", { "ru", "en" })
    end
    s:saveSetting("keyboard_layout", "ru")
end

function SearchBox:init()
    -- Before the line: its keyboard is made with it, in the layout set now.
    russian_keyboard()
    local face = Font:getFace("cfont", 18)
    local box, find_box = SearchBox.row(function(w)
        self.input = InputText:new({
            parent = self,
            text = self.text,
            hint = self.hint,
            face = face,
            width = w,
            -- one line, in the middle of the box; longer text scrolls inside it
            height = math.floor(1.3 * face.size + 0.5),
            scroll = true,
            padding = 0,
            margin = 0,
            bordersize = 0,
            enter_callback = function()
                self:find()
            end,
        })
        return self.input
    end, self.width, self.height, Base.px(2))
    self.find_button = Base.tap(find_box, function()
        self:find()
    end)
    self.dimen = Geom:new({ x = self.x, y = self.y, w = self.width, h = self.height })
    self[1] = FrameContainer:new({
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = 0,
        HorizontalGroup:new({ align = "center", box, self.find_button }),
    })
    local screen = Device.screen
    self.ges_events = {
        TapAway = {
            GestureRange:new({
                ges = "tap",
                range = Geom:new({ x = 0, y = 0, w = screen:getWidth(), h = screen:getHeight() }),
            }),
        },
    }
end

function SearchBox:open()
    UIManager:show(self, "ui", self.dimen, self.x, self.y)
    self.input:onShowKeyboard()
end

function SearchBox:getText()
    return self.input:getText()
end

-- Enter answers a moment late: the line may be gone by then.
function SearchBox:find()
    if self.closed then
        return
    end
    local text = self:getText():match("^%s*(.-)%s*$")
    if text == "" then
        return -- nothing to look for: go on typing
    end
    self:dismiss()
    UIManager:nextTick(function()
        self.on_find(text)
    end)
end

function SearchBox:dismiss()
    if self.closed then
        return
    end
    self.closed = true
    -- First the keyboard: closing the line frees it, and it would stay on the screen.
    self.input:onCloseKeyboard()
    UIManager:close(self, "ui")
    if self.on_close then
        self.on_close()
    end
end

-- A tap that neither the line nor «Найти» took: on the keyboard it is between the keys,
-- anywhere else it leaves the search.
function SearchBox:onTapAway(_, ges)
    local keyboard = self.input.keyboard
    if
        keyboard
        and keyboard.dimen
        and keyboard:isVisible()
        and not ges.pos:notIntersectWith(keyboard.dimen)
    then
        return true
    end
    self:dismiss()
    return true
end

function SearchBox:onCloseWidget()
    if not self.closed then
        self.closed = true
        self.input:onCloseKeyboard()
    end
end

-- InputText asks this of its parent on a device with a D-pad.
function SearchBox:getFocusableWidgetXY() end

return SearchBox
