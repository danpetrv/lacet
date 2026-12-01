-- «Оглавление», as in the old app: rows with the page at the right, the chapter being read in
-- bold, a long title in two lines, opened at the list page that holds it. A tap goes there.
local Font = require("ui/font")
local Geom = require("ui/geometry")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")

local Base = require("lacet.ui.kit.base")
local FullscreenList = require("lacet.ui.kit.fullscreen_list")
local TocRows = require("lacet.core.toc_rows")

local Toc = FullscreenList:extend({
    name = "LacetToc",
    title = "Оглавление",
    row_h = 84, -- a long title takes two lines
    view = nil,
})

local INDENT = 22

function Toc:init()
    local ui = self.view.ui
    local props = ui.document:getProps() or {}
    self.rows = TocRows.of(ui.toc.toc, ui.document:getCurrentPage(), props.title)
    self.stubs = self.view:has_stubs()
    FullscreenList.init(self)
    self.page = TocRows.page_of(self.rows, self.per_page)
    self:build()
end

function Toc:row(i, W, h)
    local row = self.rows[i]
    local pad = Base.px(20)
    local inner = W - 2 * pad
    local indent = (row.depth - 1) * Base.px(INDENT)
    local num = Base.text(self.stubs and "" or tostring(row.page or ""), 15, { color = Base.GREY })
    local title_w = inner - indent - num:getSize().w - Base.px(16)
    local content = OverlapGroup:new({
        dimen = Geom:new({ w = inner, h = h }),
        LeftContainer:new({
            dimen = Geom:new({ w = inner, h = h }),
            HorizontalGroup:new({
                HorizontalSpan:new({ width = indent }),
                TextBoxWidget:new({
                    text = row.title,
                    face = Font:getFace("cfont", 18),
                    bold = row.current,
                    width = title_w,
                    height = math.floor(h * 0.85),
                    height_adjust = true,
                    height_overflow_show_ellipsis = true,
                }),
            }),
        }),
        RightContainer:new({ dimen = Geom:new({ w = inner, h = h }), num }),
    })
    return Base.tap(
        FrameContainer:new({ bordersize = 0, padding = 0, padding_left = pad, padding_right = pad, content }),
        function()
            self:choose(i)
        end
    )
end

-- Goes to row i and closes.
function Toc:choose(i)
    local row = self.rows[i]
    local ui = self.view.ui
    self:close()
    local entry = row and ui.toc.toc and ui.toc.toc[row.index]
    if not entry then
        return
    end
    ui.link:addCurrentLocationToStack()
    if entry.xpointer then
        ui.rolling:onGotoXPointer(entry.xpointer)
    elseif entry.page then
        ui:handleEvent(require("ui/event"):new("GotoPage", entry.page))
    end
end

return Toc
