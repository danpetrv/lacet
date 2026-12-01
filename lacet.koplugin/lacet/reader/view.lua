-- An app's book in KOReader's reader, as the Yandex Books app shows a book: taps on the page turn
-- it or bring up the panels (core/zones.lua says where), KOReader's own menus stay out of the way,
-- the line under the page tells the progress, the top margin has the time and the bookmark ribbon.
-- Everything the view opens over the book it also closes, when the book is closed or reloaded.
-- Only this reader's instances are changed; KOReader's code is not.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")

local Progress = require("lacet.core.progress")
local Style = require("lacet.reader.style")
local Zones = require("lacet.core.zones")

local View = {}
View.__index = View

local FORMAT_KEY = "lacet_progress"
local PREFIX = "lacet_"
-- KOReader's zones that ours stand in front of.
local KOREADER_ZONES = {
    "tap_forward",
    "tap_backward",
    "readerfooter_tap",
    "readermenu_tap",
    "readermenu_ext_tap",
    "readerconfigmenu_tap",
    "readerconfigmenu_ext_tap",
}
-- And the ones that stay in front of ours.
local FIRST = { "tap_link", "readerhighlight_tap", "readerhighlight_tap_select_mode" }

local screen = Device.screen

local function px(n)
    return screen:scaleBySize(n)
end

-- ui: the ReaderUI of an app's book; opts: app, session (reader/session.lua).
function View.attach(ui, opts)
    local self = setmetatable({ ui = ui, app = opts.app, session = opts.session, overlays = {} }, View)
    Style.restore(ui)
    self:silence_menus()
    self:lay_out()
    self:take_footer()
    self:mark_margins()
    return self
end

-- What the view puts over the book; closed with it.
function View:show(widget)
    self.overlays[#self.overlays + 1] = widget
    UIManager:show(widget)
    return widget
end

function View:close()
    self.closed = true
    if self.minute then
        UIManager:unschedule(self.minute)
    end
    for i = #self.overlays, 1, -1 do
        local w = self.overlays[i]
        if UIManager:isWidgetShown(w) then
            if w.close then
                w:close()
            else
                UIManager:close(w)
            end
        end
    end
    self.overlays = {}
end

-- Taps KOReader would answer with its menus now go on to the zones beneath; the Menu key
-- brings up the panels.
function View:silence_menus()
    local ui = self.ui
    local pass = function() end
    for module, handlers in pairs({
        menu = { "onTapShowMenu", "onSwipeShowMenu" },
        config = { "onTapShowConfigMenu", "onSwipeShowConfigMenu" },
    }) do
        for _, name in ipairs(handlers) do
            ui[module][name] = pass
        end
    end
    ui.view.footer.TapFooter = pass
    ui.view.footer.onHoldFooter = pass
    ui.menu.onPressMenu = function()
        self:panels()
        return true
    end
end

function View:panels()
    if self.open_panels then
        return self.open_panels(self)
    end
    local Chrome = require("lacet.ui.reader.chrome")
    self:show(Chrome:new({ view = self }))
end

function View:act(action)
    local ui = self.ui
    if action == "panels" then
        self:panels()
    elseif action == "back" then
        ui.rolling:onGotoViewRel(-1)
    elseif action == "forward" then
        ui.rolling:onGotoViewRel(1)
    elseif action == "bookmark" then
        ui.bookmark:onToggleBookmark()
    elseif action == "progress" then
        self:next_format()
    end
    return true
end

-- The zones for this screen and the chosen way of turning pages. Again after the screen turns.
function View:lay_out()
    local ui = self.ui
    if self.zones then
        ui:unRegisterTouchZones(self.zones)
    end
    local W, H = screen:getWidth(), screen:getHeight()
    local layout = Zones.layout({
        w = W,
        h = H,
        footer_h = math.max(ui.view.footer:getHeight() + px(12), px(44)),
        mode = Style.page_turns(),
    })
    local zones, ids = {}, {}
    for _, z in ipairs(layout) do
        ids[#ids + 1] = PREFIX .. z.id
    end
    for i, z in ipairs(layout) do
        local overrides = {}
        for j = i + 1, #ids do
            overrides[#overrides + 1] = ids[j]
        end
        for _, id in ipairs(KOREADER_ZONES) do
            overrides[#overrides + 1] = id
        end
        zones[i] = {
            id = ids[i],
            ges = "tap",
            screen_zone = { ratio_x = z.x, ratio_y = z.y, ratio_w = z.w, ratio_h = z.h },
            overrides = overrides,
            handler = function()
                return self:act(z.action)
            end,
        }
    end
    ui:registerTouchZones(zones)
    for _, id in ipairs(ids) do
        for _, first in ipairs(FIRST) do
            ui.touch_zone_dg:addNodeDep(id, first)
        end
    end
    ui:registerTouchZones({}) -- sorts them again with the links first
    self.zones = zones
    self.layout = layout
end

function View:has_stubs()
    return self.session ~= nil and next(self.session.stubs or {}) ~= nil
end

function View:place()
    local doc = self.ui.document
    return Progress.place({
        page = doc:getCurrentPage(),
        pages = doc:getPageCount(),
        fragment = tonumber((doc:getXPointer() or ""):match("DocFragment%[(%d+)%]")),
        fragments = self.session and self.session.meta.spine and #self.session.meta.spine or nil,
        stubs = self:has_stubs(),
    })
end

function View:format()
    return G_reader_settings:readSetting(FORMAT_KEY) or "percent"
end

function View:texts(long)
    local doc = self.ui.document
    local info = { ratio = self:place() }
    local page, pages = doc:getCurrentPage(), doc:getPageCount()
    if not self:has_stubs() then
        info.page, info.pages = page, pages
    end
    if self:format() == "chapter" then
        -- The pages of the chapter one is in are real, stubs or not.
        info.chapter_left = self.ui.toc:getChapterPagesLeft(page)
            or (not self:has_stubs() and (pages - page) or nil)
    end
    return Progress.text(self:format(), info, long)
end

function View:next_format()
    G_reader_settings:saveSetting(FORMAT_KEY, Progress.next(self:format(), not self:has_stubs()))
    self.ui.view.footer:onUpdateFooter(true)
end

-- The line under the page: our progress; two values stand at the two text margins.
function View:take_footer()
    local footer = self.ui.view.footer
    local function ours()
        footer.getBookProgress = function()
            return self:place()
        end
        footer.genFooterText = function()
            local a, b = self:texts()
            return b and (a .. "  " .. b) or a
        end
    end
    ours()
    -- KOReader sets its generator again when its status bar settings change.
    local regenerate = footer.updateFooterTextGenerator
    footer.updateFooterTextGenerator = function(...)
        regenerate(...)
        ours()
    end
    local box = footer.text_container
    if box then
        local plain = box.paintTo
        box.paintTo = function(this, bb, x, y)
            local a, b = self:texts()
            if not b then
                return plain(this, bb, x, y)
            end
            local margins = self.ui.document.configurable.h_page_margins or { 20, 20 }
            local left, right = px(margins[1]), screen:getWidth() - px(margins[2])
            for _, side in ipairs({ { a, false }, { b, true } }) do
                local w = TextWidget:new({
                    text = side[1],
                    face = footer.footer_text_face,
                    bold = footer.settings.text_font_bold,
                })
                local size = w:getSize()
                w:paintTo(bb, side[2] and right - size.w or left, y + math.floor((this.dimen.h - size.h) / 2))
                w:free()
            end
        end
    end
    footer:onUpdateFooter(true)
end

-- The height of the top margin on the screen.
function View:top_margin()
    return px(self.ui.document.configurable.t_page_margin or 15)
end

-- The clock on the page, unless it is turned off in the settings.
local function clock_on()
    return G_reader_settings:readSetting("lacet_reading_clock") ~= false
end

-- The top margin drawn again (the clock was turned on or off).
function View:repaint_margin()
    UIManager:setDirty(
        self.ui,
        "ui",
        Geom:new({ x = 0, y = 0, w = screen:getWidth(), h = self:top_margin() })
    )
end

-- The time in the top margin (each minute) and the bookmark as a ribbon from the top edge.
function View:mark_margins()
    local view = self
    self.ui.view:registerViewModule("lacet_time", {
        paintTo = function(_, bb, x, y)
            if not clock_on() then
                return
            end
            local w = TextWidget:new({ text = os.date("%H:%M"), face = Font:getFace("cfont", 12) })
            local size = w:getSize()
            local room = view:top_margin()
            w:paintTo(
                bb,
                x + math.floor((screen:getWidth() - size.w) / 2),
                y + math.max(0, math.floor((room - size.h) / 2))
            )
            w:free()
        end,
    })
    self.minute = function()
        if view.closed then
            return
        end
        if clock_on() and UIManager:getTopmostVisibleWidget() == view.ui then
            view:repaint_margin()
        end
        UIManager:scheduleIn(60 - tonumber(os.date("%S")), view.minute)
    end
    UIManager:scheduleIn(60 - tonumber(os.date("%S")), self.minute)

    local function ribbon()
        local W = screen:getWidth()
        local w = math.floor(W * 0.035)
        local h = math.max(px(8), math.min(math.floor(W * 0.05), view:top_margin()))
        return Geom:new({ x = W - math.floor(W * 0.05) - w, y = 0, w = w, h = h })
    end
    local dogear = self.ui.view.dogear
    dogear.getRefreshRegion = ribbon
    dogear.paintTo = function(_, bb, x, y)
        local r = ribbon()
        local grey = Blitbuffer.Color8(0x55)
        local cut = math.floor(r.w / 2)
        -- The body down to where the notch begins, then two legs narrowing to the points.
        bb:paintRect(x + r.x, y + r.y, r.w, r.h - cut, grey)
        for row = 0, cut - 1 do
            local leg = cut - row
            bb:paintRect(x + r.x, y + r.y + r.h - cut + row, leg, 1, grey)
            bb:paintRect(x + r.x + r.w - leg, y + r.y + r.h - cut + row, leg, 1, grey)
        end
    end
end

-- The slider: a place in the whole book; by chapters while some are stubs.
function View:goto_ratio(ratio)
    local ui = self.ui
    ui.link:addCurrentLocationToStack()
    if self:has_stubs() then
        local count = #self.session.meta.spine
        local n = math.min(count, math.floor(ratio * count) + 1)
        ui.rolling:onGotoXPointer("/body/DocFragment[" .. math.max(1, n) .. "]")
    else
        local page = math.floor(ratio * ui.document:getPageCount() + 0.5)
        ui:handleEvent(require("ui/event"):new("GotoPage", math.max(1, page)))
    end
end

function View:show_toc()
    self:show(require("lacet.ui.reader.toc"):new({ view = self }))
end

function View:show_notes()
    self:show(require("lacet.ui.reader.notes"):new({ view = self }))
end

function View:show_text_panel()
    self:show(require("lacet.ui.reader.textpanel"):new({ view = self }))
end

function View:show_settings()
    local Window = require("lacet.ui.window")
    self:show(Window:new({ app = self.app, screen = require("lacet.ui.screens.settings") }))
end

return View
