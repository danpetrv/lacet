-- «Аа», as in the old app (and the phone): a panel at the bottom with the page visible above it.
-- First page: the light and its warmth (if the Kindle has them), the font in its own face with a
-- dot for each font (a tap on the left or right half goes to the previous or next one), «− | +»
-- for the size, three line spacings, three margins, «ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ». Second page:
-- alignment, hyphenation, page turns, the screen's turn; «НАЗАД», KOReader's own panel and menu.
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local Base = require("pereplet.ui.kit.base")
local Fonts = require("pereplet.core.fonts")
local Sheet = require("pereplet.ui.kit.sheet")
local Slider = require("pereplet.ui.kit.slider")
local Style = require("pereplet.reader.style")

local ICONS = (debug.getinfo(1, "S").source:match("^@(.*)/ui/reader/[^/]*$") or ".") .. "/icons"

local TextPanel = InputContainer:extend({
    name = "PerepletTextPanel",
    view = nil,
    more = false,
})

-- A widget that draws itself: draw(bb, x, y, w, h).
local Drawn = WidgetContainer:extend({ width = 0, height = 0, draw = nil })

function Drawn:init()
    self.dimen = Geom:new({ w = self.width, h = self.height })
end

function Drawn:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self.draw(bb, x, y, self.width, self.height)
end

-- A tap on the left half or the right half of a widget.
local Halves = InputContainer:extend({ on_left = nil, on_right = nil })

function Halves:init()
    local size = self[1]:getSize()
    self.dimen = Geom:new({ w = size.w, h = size.h })
    self.ges_events = {
        TapHalf = {
            GestureRange:new({
                ges = "tap",
                range = function()
                    return self.dimen
                end,
            }),
        },
    }
end

function Halves:onTapHalf(_, ges)
    if ges.pos.x < self.dimen.x + self.dimen.w / 2 then
        self.on_left()
    else
        self.on_right()
    end
    return true
end

local function icon(name, side)
    return ImageWidget:new({
        file = ICONS .. "/" .. name .. ".svg",
        width = side,
        height = side,
        alpha = true,
    })
end

function TextPanel:init()
    local screen = Device.screen
    self.dimen = Geom:new({ x = 0, y = 0, w = screen:getWidth(), h = screen:getHeight() })
    local everywhere = function()
        return self.dimen
    end
    self.ges_events = {
        TapOutside = { GestureRange:new({ ges = "tap", range = everywhere }) },
        SwipeOutside = { GestureRange:new({ ges = "swipe", range = everywhere }) },
    }
    local ok, faces = pcall(function()
        return require("document/credocument"):engineInit().getFontFaces()
    end)
    self.fonts = Fonts.order(ok and faces or {})
    self:build()
end

function TextPanel:ui()
    return self.view.ui
end

-- A slider between two icons (the light, its warmth).
function TextPanel:light_row(inner, low, high, ratio, set)
    local side = Base.px(30)
    local gap = Base.px(14)
    return HorizontalGroup:new({
        align = "center",
        icon(low, side),
        HorizontalSpan:new({ width = gap }),
        Slider:new({
            width = inner - 2 * side - 2 * gap,
            ratio = ratio,
            show_parent = self,
            on_commit = set,
        }),
        HorizontalSpan:new({ width = gap }),
        icon(high, side),
    })
end

function TextPanel:font_column(col)
    local ui = self:ui()
    local name = ui.font.font_face or ""
    local face
    pcall(function()
        local cre = require("document/credocument"):engineInit()
        local file, index = cre.getFontFaceFilenameAndFaceIndex(name)
        face = file and Font:getFace(file, 26, index)
    end)
    local title = TextWidget:new({ text = name, face = face or Font:getFace("cfont", 26), max_width = col })
    local current = 1
    for i, f in ipairs(self.fonts) do
        if f == name then
            current = i
        end
    end
    local first, last = Fonts.dots(#self.fonts, current)
    local dot, gap = Base.px(8), Base.px(10)
    local shown = math.max(0, last - first + 1)
    local dots = Drawn:new({
        width = math.max(1, shown * dot + math.max(0, shown - 1) * gap),
        height = dot,
        draw = function(bb, x, y)
            for i = first, last do
                local cx = x + (i - first) * (dot + gap) + math.floor(dot / 2)
                local color = i == current and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY
                bb:paintCircle(cx, y + math.floor(dot / 2), math.floor(dot / 2), color)
            end
        end,
    })
    local block = VerticalGroup:new({
        align = "center",
        CenterContainer:new({ dimen = Geom:new({ w = col, h = title:getSize().h + Base.px(8) }), title }),
        Base.gap(Base.px(10)),
        dots,
    })
    return Halves:new({
        block,
        on_left = function()
            self:step_font(-1)
        end,
        on_right = function()
            self:step_font(1)
        end,
    })
end

function TextPanel:size_pill(col)
    local cell = math.floor(col * 0.42)
    local h = Base.px(56)
    local border = Base.px(2)
    local function half(text, delta)
        return Base.tap(
            CenterContainer:new({ dimen = Geom:new({ w = cell, h = h }), Base.text(text, 26) }),
            function()
                self:step_size(delta)
            end
        )
    end
    local pill = FrameContainer:new({
        bordersize = border,
        radius = math.floor(h / 2),
        padding = 0,
        HorizontalGroup:new({
            half("−", -1),
            LineWidget:new({ dimen = Geom:new({ w = border, h = h }) }),
            half("+", 1),
        }),
    })
    return CenterContainer:new({ dimen = Geom:new({ w = col, h = pill:getSize().h }), pill })
end

-- Four lines, as close as the spacing they stand for.
local function spacing_drawing(level, on, w, h)
    return Drawn:new({
        width = w,
        height = h,
        draw = function(bb, x, y)
            local step = Base.px(6 + 4 * level)
            local thick = on and Base.px(3) or Base.px(2)
            local color = on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY
            local top = y + math.floor((h - 3 * step) / 2)
            for i = 0, 3 do
                bb:paintRect(x + Base.px(8), top + i * step, w - Base.px(16), thick, color)
            end
        end,
    })
end

-- A page with lines inside, as far from its edges as the margin.
local function margin_drawing(level, on, w, h)
    return Drawn:new({
        width = w,
        height = h,
        draw = function(bb, x, y)
            local color = on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY
            local frame = on and Base.px(3) or Base.px(1)
            local px, py, pw, ph = x + Base.px(8), y + Base.px(4), w - Base.px(16), h - Base.px(8)
            bb:paintBorder(px, py, pw, ph, frame, color)
            local inset = Base.px(4 + 5 * level)
            for i = 0, 4 do
                bb:paintRect(px + inset, py + Base.px(8) + i * Base.px(8), pw - 2 * inset, Base.px(2), color)
            end
        end,
    })
end

function TextPanel:main_page(inner)
    local ui = self:ui()
    local page = VerticalGroup:new({ align = "center" })
    local powerd = Device:getPowerDevice()
    self.light_shown = Device:hasFrontlight() and true or false
    self.warmth_shown = Device:hasNaturalLight() and true or false
    if self.light_shown then
        page[#page + 1] = Base.gap(Base.px(12))
        page[#page + 1] = self:light_row(
            inner,
            "sun-dim",
            "sun",
            powerd:frontlightIntensity() / powerd.fl_max,
            function(r)
                powerd:setIntensity(math.floor(r * powerd.fl_max + 0.5))
            end
        )
    end
    if self.warmth_shown then
        page[#page + 1] = Base.gap(Base.px(8))
        page[#page + 1] = self:light_row(
            inner,
            "snowflake",
            "flame",
            powerd:frontlightWarmth() / 100,
            function(r)
                powerd:setWarmth(math.floor(r * 100 + 0.5))
            end
        )
    end
    local col = math.floor(inner / 2)
    page[#page + 1] = Base.gap(Base.px(20))
    page[#page + 1] = HorizontalGroup:new({ align = "center", self:font_column(col), self:size_pill(col) })
    page[#page + 1] = Base.gap(Base.px(20))
    local cell = math.floor(inner / 6)
    local h = Base.px(60)
    local spacing = Style.closest(Style.SPACING, ui.document.configurable.line_spacing or 115)
    local margins = ui.document.configurable.h_page_margins or { 20, 20 }
    local margin = Style.closest(Style.MARGINS, margins[1])
    local row = HorizontalGroup:new({ align = "center" })
    for i = 1, 3 do
        row[#row + 1] = Base.tap(spacing_drawing(i, i == spacing, cell, h), function()
            self:set_spacing(i)
        end)
    end
    for i = 1, 3 do
        row[#row + 1] = Base.tap(margin_drawing(i, i == margin, cell, h), function()
            self:set_margins(i)
        end)
    end
    page[#page + 1] = row
    page[#page + 1] = Base.gap(Base.px(16))
    page[#page + 1] = Base.tap(
        CenterContainer:new({
            dimen = Geom:new({ w = inner, h = Base.px(44) }),
            Base.text("ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ", 14),
        }),
        function()
            self:show_more()
        end
    )
    return page
end

-- Choices in a row; the chosen one framed and bold, the others grey.
function TextPanel:segments(labels, chosen, width, pick)
    local cell = math.floor(width / #labels)
    local h = Base.px(48)
    local row = HorizontalGroup:new({ align = "center" })
    for i, label in ipairs(labels) do
        local on = i == chosen
        local text = Base.text(
            label,
            15,
            { bold = on, color = not on and Base.GREY or nil, max_width = cell - Base.px(16) }
        )
        local inside =
            CenterContainer:new({ dimen = Geom:new({ w = cell - Base.px(8), h = h - Base.px(8) }), text })
        local box = on
                and FrameContainer:new({ bordersize = Base.px(2), radius = Base.px(10), padding = 0, inside })
            or FrameContainer:new({ bordersize = 0, padding = Base.px(2), inside })
        row[#row + 1] = Base.tap(
            CenterContainer:new({ dimen = Geom:new({ w = cell, h = h }), box }),
            function()
                pick(i)
            end
        )
    end
    return row
end

-- «Дополнительные настройки»: a question per row, its answers to the right of the longest question.
function TextPanel:more_page(inner)
    local ui = self:ui()
    local rows = {
        {
            "Выравнивание",
            Style.ALIGNMENTS,
            Style.alignment(ui),
            function(key)
                self:set_alignment(key)
            end,
        },
        {
            "Переносы",
            { { key = true, label = "Включены" }, { key = false, label = "Выключены" } },
            Style.hyphenation(ui),
            function(on)
                self:set_hyphenation(on)
            end,
        },
        {
            "Листание",
            {
                { key = "sides", label = "Слева и справа" },
                { key = "top_bottom", label = "Сверху и снизу" },
            },
            Style.page_turns(),
            function(mode)
                self:set_page_turns(mode)
            end,
        },
        {
            "Экран",
            {
                { key = 0, label = "Вертикально" },
                { key = 1, label = "Горизонтально" },
            },
            Device.screen:getRotationMode() % 2,
            function(mode)
                if mode ~= Device.screen:getRotationMode() % 2 then
                    self:set_rotation(mode)
                end
            end,
        },
    }
    local question_w = 0
    for _, r in ipairs(rows) do
        local t = Base.text(r[1], 16)
        question_w = math.max(question_w, t:getSize().w + Base.px(24))
        t:free()
    end
    local page = VerticalGroup:new({ align = "left", Base.gap(Base.px(8)) })
    for _, r in ipairs(rows) do
        local labels, chosen = {}, 1
        for i, answer in ipairs(r[2]) do
            labels[i] = answer.label
            if answer.key == r[3] then
                chosen = i
            end
        end
        page[#page + 1] = HorizontalGroup:new({
            align = "center",
            LeftContainer:new({ dimen = Geom:new({ w = question_w, h = Base.px(52) }), Base.text(r[1], 16) }),
            self:segments(labels, chosen, inner - question_w, function(i)
                r[4](r[2][i].key)
            end),
        })
    end
    if Style.page_turns() == "top_bottom" then
        page[#page + 1] = Base.text(
            "Панели открываются нажатием в верхней части экрана",
            13,
            { color = Base.GREY }
        )
    end
    local actions = {
        {
            "НАЗАД",
            function()
                self:show_main()
            end,
        },
        {
            "ПАНЕЛЬ KOREADER",
            function()
                self:close()
                ui.config:onShowConfigMenu()
            end,
        },
        {
            "МЕНЮ KOREADER",
            function()
                self:close()
                ui.menu:onShowMenu()
            end,
        },
    }
    local each = math.floor(inner / #actions)
    local bottom = HorizontalGroup:new({})
    for _, a in ipairs(actions) do
        bottom[#bottom + 1] = Base.tap(
            CenterContainer:new({
                dimen = Geom:new({ w = each, h = Base.px(48) }),
                Base.text(a[1], 14, { max_width = each }),
            }),
            a[2]
        )
    end
    page[#page + 1] = Base.gap(Base.px(8))
    page[#page + 1] = bottom
    return page
end

function TextPanel:build()
    local W, H = self.dimen.w, self.dimen.h
    local pad = Base.px(16)
    local inner = W - 2 * pad
    local content = self.more and self:more_page(inner) or self:main_page(inner)
    local sheet = Sheet.new({
        width = W,
        edge = "bottom",
        content = FrameContainer:new({ bordersize = 0, padding = pad, padding_top = Base.px(4), content }),
    })
    local h = sheet:getSize().h
    self.area = Geom:new({ x = 0, y = H - h, w = W, h = h })
    sheet.overlap_offset = { 0, H - h }
    self[1] = OverlapGroup:new({ dimen = self.dimen:copy(), allow_mirroring = false, sheet })
end

function TextPanel:rebuild()
    local before = self.area
    self:build()
    UIManager:setDirty("all", "ui", before:combine(self.area))
end

function TextPanel:onShow()
    UIManager:setDirty(self, "ui", self.area)
end

function TextPanel:close()
    UIManager:close(self, "ui", self.area)
end

function TextPanel:show_more()
    self.more = true
    self:rebuild()
end

function TextPanel:show_main()
    self.more = false
    self:rebuild()
end

function TextPanel:step_font(delta)
    local name = Fonts.step(self.fonts, self:ui().font.font_face, delta)
    if name then
        Style.set_font(self:ui(), name)
        self:rebuild()
    end
end

function TextPanel:step_size(delta)
    Style.change_size(self:ui(), delta)
    self:rebuild()
end

function TextPanel:set_spacing(i)
    Style.set_spacing(self:ui(), Style.SPACING[i])
    self:rebuild()
end

function TextPanel:set_margins(i)
    Style.set_margins(self:ui(), Style.MARGINS[i])
    self:rebuild()
end

function TextPanel:set_alignment(key)
    Style.set_alignment(self:ui(), key)
    self:rebuild()
end

function TextPanel:set_hyphenation(on)
    Style.set_hyphenation(self:ui(), on)
    self:rebuild()
end

function TextPanel:set_page_turns(mode)
    Style.set_page_turns(mode, self.view)
    self:rebuild()
end

-- The screen turns under the panel: it closes, and opens again on the turned screen if asked.
function TextPanel:set_rotation(mode)
    self:close()
    Style.set_rotation(self:ui(), mode)
end

function TextPanel:onTapOutside(_, ges)
    if not ges.pos:intersectWith(self.area) then
        self:close()
    end
    return true
end

function TextPanel:onSwipeOutside()
    self:close()
    return true
end

return TextPanel
