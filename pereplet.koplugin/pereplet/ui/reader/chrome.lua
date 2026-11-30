-- The two bars over the page, as in the Yandex Books app. Top: the status strip, «‹» home to the
-- library, the book and its author, «⋯». Bottom: the chapter (and the pages left in it), a slider
-- over the whole book, the progress, then «Оглавление», «Заметки», «Поиск», «Текст». A tap on the
-- page between the bars, or a swipe, puts them away.
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")
local IconButton = require("pereplet.ui.kit.iconbutton")
local Sheet = require("pereplet.ui.kit.sheet")
local Slider = require("pereplet.ui.kit.slider")
local Status = require("pereplet.ui.kit.status")

local ICONS = (debug.getinfo(1, "S").source:match("^@(.*)/ui/reader/[^/]*$") or ".") .. "/icons"
local SIDE = 16 -- the bars' padding at the sides

local Chrome = InputContainer:extend({
    name = "PerepletChrome",
    view = nil,
})

function Chrome:init()
    local s = Device.screen
    self.dimen = Geom:new({ x = 0, y = 0, w = s:getWidth(), h = s:getHeight() })
    local whole = function()
        return self.dimen
    end
    self.ges_events = {
        Away = { GestureRange:new({ ges = "tap", range = whole }) },
        Sweep = { GestureRange:new({ ges = "swipe", range = whole }) },
    }
    self:compose()
end

local function picture(name, side)
    return ImageWidget:new({
        file = ICONS .. "/" .. name .. ".svg",
        width = side,
        height = side,
        alpha = true,
        is_icon = true,
    })
end

local function padded(w)
    return FrameContainer:new({
        bordersize = 0,
        padding = 0,
        padding_left = Base.px(SIDE),
        padding_right = Base.px(SIDE),
        w,
    })
end

function Chrome:header(W)
    local props = self.view.ui.document:getProps() or {}
    local back = IconButton:new({
        name = "chevron-left",
        size = Base.px(40),
        callback = function()
            self:go_back()
        end,
    })
    local more = IconButton:new({
        name = "ellipsis",
        size = Base.px(40),
        callback = function()
            self:show_menu()
        end,
    })
    local room = W - 2 * Base.px(SIDE) - back:getSize().w - more:getSize().w - Base.px(24)
    local names = VerticalGroup:new({
        align = "left",
        Base.text(props.title or "", 18, { bold = true, max_width = room }),
    })
    local by = (props.authors or ""):gsub("\n", ", ")
    if by ~= "" then
        names[#names + 1] = Base.gap(Base.px(2))
        names[#names + 1] = Base.text(by, 15, { color = Base.GREY, max_width = room })
    end
    local line = HorizontalGroup:new({
        align = "center",
        back,
        HorizontalSpan:new({ width = Base.px(12) }),
        LeftContainer:new({ dimen = Geom:new({ w = room, h = names:getSize().h }), names }),
        HorizontalSpan:new({ width = Base.px(12) }),
        more,
    })
    return Sheet.new({
        width = W,
        edge = "top",
        content = VerticalGroup:new({
            align = "left",
            Status:new({ width = W }),
            FrameContainer:new({ bordersize = 0, padding = 0, padding_bottom = Base.px(10), padded(line) }),
        }),
    })
end

-- A row as wide as the bar: one widget at the left, one at the right.
local function spread(width, height, left, right)
    local box = Geom:new({ w = width, h = height })
    local row = OverlapGroup:new({ dimen = box:copy(), LeftContainer:new({ dimen = box:copy(), left }) })
    if right then
        row[2] = RightContainer:new({ dimen = box:copy(), right })
    end
    return row
end

function Chrome:footer(W)
    local view, ui = self.view, self.view.ui
    local width = W - 2 * Base.px(SIDE)
    local page = ui.document:getCurrentPage()
    local left = not view:has_stubs() and ui.toc:getChapterPagesLeft(page)
    local tail = HorizontalGroup:new({
        align = "center",
        Base.text(left and ("ещё " .. left .. " стр.") or "", 15, { color = Base.GREY }),
        picture("chevron-right", Base.px(28)),
    })
    local chapter = ui.toc:getTocTitleByPage(page)
    if chapter == "" then
        chapter = "Без названия"
    end
    local chapter_row = Base.tap(
        spread(
            width,
            Base.px(44),
            Base.text(chapter, 17, { max_width = width - tail:getSize().w - Base.px(12) }),
            tail
        ),
        function()
            self:leave_for(function()
                view:show_toc()
            end)
        end
    )
    self.slider = Slider:new({
        width = width,
        ratio = view:place(),
        show_parent = self,
        on_commit = function(r)
            self:jump(r)
        end,
    })
    local a, b = view:texts(true)
    local said
    if b then
        said = spread(
            width,
            Base.px(36),
            Base.text(a, 15, { color = Base.GREY }),
            Base.text(b, 15, { color = Base.GREY })
        )
    else
        said = CenterContainer:new({
            dimen = Geom:new({ w = width, h = Base.px(36) }),
            Base.text(a, 15, { color = Base.GREY }),
        })
    end
    local buttons = HorizontalGroup:new({ align = "center" })
    local quarter = math.floor(width / 4)
    for _, b2 in ipairs({
        {
            "list",
            "Оглавление",
            function()
                view:show_toc()
            end,
        },
        {
            "bookmark",
            "Заметки",
            function()
                view:show_notes()
            end,
        },
        {
            "search",
            "Поиск",
            function()
                ui.search:onShowFulltextSearchInput()
            end,
        },
        {
            "case-sensitive",
            "Текст",
            function()
                view:show_text_panel()
            end,
        },
    }) do
        local face = VerticalGroup:new({
            align = "center",
            Base.gap(Base.px(10)),
            picture(b2[1], Base.px(36)),
            Base.gap(Base.px(6)),
            Base.text(b2[2], 15),
            Base.gap(Base.px(10)),
        })
        buttons[#buttons + 1] = Base.tap(
            CenterContainer:new({ dimen = Geom:new({ w = quarter, h = face:getSize().h }), face }),
            function()
                self:leave_for(b2[3])
            end
        )
    end
    return Sheet.new({
        width = W,
        edge = "bottom",
        content = padded(VerticalGroup:new({
            align = "center",
            chapter_row,
            self.slider,
            Base.tap(said, function()
                view:next_format()
                self:refresh()
            end),
            buttons,
        })),
    })
end

function Chrome:compose()
    local W, H = self.dimen.w, self.dimen.h
    local top, bottom = self:header(W), self:footer(W)
    local th, bh = top:getSize().h, bottom:getSize().h
    self.top_box = Geom:new({ x = 0, y = 0, w = W, h = th })
    self.bottom_box = Geom:new({ x = 0, y = H - bh, w = W, h = bh })
    top.overlap_offset = { 0, 0 }
    bottom.overlap_offset = { 0, H - bh }
    self[1] = OverlapGroup:new({ dimen = self.dimen:copy(), allow_mirroring = false, top, bottom })
end

function Chrome:repaint()
    UIManager:setDirty(self, "ui", self.top_box)
    UIManager:setDirty(self, "ui", self.bottom_box)
end

function Chrome:refresh()
    self:compose()
    self:repaint()
end

function Chrome:onShow()
    self:repaint()
end

function Chrome:inside(pos)
    return pos:intersectWith(self.top_box) or pos:intersectWith(self.bottom_box)
end

function Chrome:close()
    UIManager:close(self, "ui", self.top_box:combine(self.bottom_box))
end

-- The bars go first, then what replaces them opens over the page.
function Chrome:leave_for(fn)
    self:close()
    fn()
end

function Chrome:go_back()
    local ui = self.view.ui
    self:close()
    -- Home: KOReader's file manager, which the app window covers at once (platform/appmode).
    UIManager:nextTick(function()
        ui:onHome()
    end)
end

function Chrome:jump(ratio)
    self.view:goto_ratio(ratio)
    if self.view.ui.document then
        self:refresh()
    end
end

local MENU = {
    { id = "bookmark" },
    { id = "goto", label = "Перейти на страницу" },
    { id = "settings", label = "Настройки" },
}

function Chrome:menu_action(id)
    local view, ui = self.view, self.view.ui
    self:leave_for(function()
        if id == "bookmark" then
            ui.bookmark:onToggleBookmark()
        elseif id == "goto" then
            ui.gotopage:onShowGotoDialog()
        elseif id == "settings" then
            view:show_settings()
        end
    end)
end

-- «⋯»: a bookmark here, a page by its number, the app's settings.
function Chrome:show_menu()
    local ui = self.view.ui
    local rows, dialog = {}, nil
    for _, item in ipairs(MENU) do
        local label = item.label
        if item.id == "bookmark" then
            label = ui.bookmark:isPageBookmarked() and "Убрать закладку"
                or "Поставить закладку"
        end
        rows[#rows + 1] = {
            {
                text = label,
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    self:menu_action(item.id)
                end,
            },
        }
    end
    dialog = self.view:show(ButtonDialog:new({ buttons = rows }))
    return dialog
end

function Chrome:onAway(_, ges)
    if not self:inside(ges.pos) then
        self:close()
    end
    return true
end

function Chrome:onSweep()
    self:close()
    return true
end

return Chrome
