-- The wait while a book downloads before it opens (a first opening; app/books.lua open_whole):
-- its cover and title, «Скачиваю книгу… 12 из 30», and what can be done meanwhile: «Читать
-- сейчас» once its first chapters are here (the book with stubs, as it opened before), «Отмена».
-- After a failure: why, «Повторить», «Отмена». A box in the middle of the screen, over the app;
-- not modal, so the shade (a swipe down: Wi-Fi is there) comes over it. Parts come every moment:
-- the line is redrawn at most once a second, the box only.
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("lacet.ui.kit.base")
local Cover = require("lacet.ui.kit.cover")

local Waiting = InputContainer:extend({
    name = "LacetWaiting",
    book = nil,
    app = nil,
    on_read_now = nil,
    on_retry = nil,
    on_cancel = nil,
})

local LOADING = "Скачиваю книгу…"

function Waiting:init()
    local screen = Device.screen
    self.dimen = Geom:new({ x = 0, y = 0, w = screen:getWidth(), h = screen:getHeight() })
    self.line = LOADING
    self.can_read_now = false
    self.failed = false
    self:build()
end

local function button(text, callback)
    return Button:new({ text = text, text_font_size = 18, radius = Base.px(8), callback = callback })
end

function Waiting:build()
    local W = math.floor(math.min(self.dimen.w, self.dimen.h) * 0.85)
    local pad = Base.px(24)
    local inner = W - 2 * pad
    local cw = Base.px(90)
    local ch = math.floor(cw * 3 / 2)
    local text_w = inner - cw - Base.px(16)
    local words = VerticalGroup:new({
        align = "left",
        TextBoxWidget:new({
            text = self.book.title or "",
            face = Font:getFace("cfont", 18),
            bold = true,
            width = text_w,
            height = Base.px(52),
            height_overflow_show_ellipsis = true,
        }),
        Base.gap(Base.px(8)),
        TextBoxWidget:new({
            text = self.line,
            face = Font:getFace("cfont", 16),
            fgcolor = Base.GREY,
            width = text_w,
        }),
    })
    local buttons = HorizontalGroup:new({})
    local function add(text, callback)
        if #buttons > 0 then
            buttons[#buttons + 1] = HorizontalSpan:new({ width = Base.px(12) })
        end
        buttons[#buttons + 1] = button(text, callback)
    end
    if self.can_read_now then
        add("Читать сейчас", function()
            self.on_read_now()
        end)
    end
    if self.failed then
        add("Повторить", function()
            self.on_retry()
        end)
    end
    add("Отмена", function()
        self.on_cancel()
    end)
    local body = VerticalGroup:new({
        align = "left",
        HorizontalGroup:new({
            align = "top",
            Cover.new({ book = self.book, width = cw, height = ch, app = self.app }),
            HorizontalSpan:new({ width = Base.px(16) }),
            words,
        }),
        Base.gap(Base.px(20)),
        buttons,
    })
    self.box = FrameContainer:new({
        width = W,
        bordersize = Base.px(1),
        color = Base.GREY,
        radius = Base.px(8),
        padding = pad,
        background = Blitbuffer.COLOR_WHITE,
        body,
    })
    self[1] = CenterContainer:new({ dimen = self.dimen, self.box })
end

-- line_only: just the line changed (the box keeps its size): only the box is redrawn. Otherwise
-- (buttons come or go, the box may grow) the whole widget.
function Waiting:refresh(line_only)
    if self.closed then
        return
    end
    local region = line_only and self.box and self.box.dimen and self.box.dimen:copy() or nil
    self:build()
    self.drawn_at = time.now()
    UIManager:setDirty(self, "ui", region)
end

function Waiting:onCloseWidget()
    self.closed = true
end

function Waiting:set_progress(done, total)
    self.line = LOADING .. " " .. done .. " из " .. total
    if self.later then
        return
    end
    local since = self.drawn_at and time.now() - self.drawn_at
    if since and since < time.s(1) then
        self.later = true
        UIManager:scheduleIn(time.to_s(time.s(1) - since), function()
            self.later = false
            self:refresh(true)
        end)
        return
    end
    self:refresh(true)
end

-- The first chapters are here: «Читать сейчас».
function Waiting:set_partial()
    self.can_read_now = true
    self:refresh()
end

function Waiting:set_failed(text, can_read_now)
    self.failed = true
    self.line = text
    self.can_read_now = can_read_now == true
    self:refresh()
end

-- «Повторить» pressed: waiting again.
function Waiting:set_loading()
    self.failed = false
    self.line = LOADING
    self:refresh()
end

return Waiting
