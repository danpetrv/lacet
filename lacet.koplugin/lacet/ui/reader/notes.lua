-- «Заметки», as in the old app: the book's highlights and bookmarks (KOReader keeps them): the
-- highlighted text in two lines, the note under it (if any), the chapter and the page under
-- that, «×» to delete. A tap goes there.
-- The lock (private on Yandex) comes with syncing the notes, in a later step.
local ConfirmBox = require("ui/widget/confirmbox")
local FrameContainer = require("ui/widget/container/framecontainer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local LeftContainer = require("ui/widget/container/leftcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("lacet.ui.kit.base")
local FullscreenList = require("lacet.ui.kit.fullscreen_list")
local IconButton = require("lacet.ui.kit.iconbutton")

local Notes = FullscreenList:extend({
    name = "LacetNotes",
    title = "Заметки",
    empty_text = "Здесь будут ваши заметки и закладки",
    row_h = 140,
    view = nil,
})

function Notes:init()
    self.rows = self.view.ui.annotation.annotations
    FullscreenList.init(self)
end

local function words(item)
    if item.drawer then
        return item.text or ""
    end
    return "Закладка"
end

function Notes:row(i, W, h)
    local item = self.rows[i]
    local pad = Base.px(20)
    local inner = W - 2 * pad
    local remove = IconButton:new({
        name = "x",
        size = Base.px(32),
        callback = function()
            self:remove(i, true)
        end,
    })
    local text_w = inner - remove:getSize().w - Base.px(16)
    local where = {}
    if item.chapter and item.chapter ~= "" then
        where[#where + 1] = item.chapter
    end
    -- While chapters are still stubs, page numbers change with each reload: none then.
    if item.pageno and not self.view:has_stubs() then
        where[#where + 1] = "стр. " .. item.pageno
    end
    local lines = VerticalGroup:new({
        align = "left",
        TextBoxWidget:new({
            text = words(item),
            face = Font:getFace("cfont", 17),
            width = text_w,
            height = Base.px(48),
            height_adjust = true,
            height_overflow_show_ellipsis = true,
        }),
    })
    if item.drawer and item.note and item.note ~= "" then
        lines[#lines + 1] = Base.text(item.note, 15, { max_width = text_w })
    end
    lines[#lines + 1] = Base.gap(Base.px(4))
    lines[#lines + 1] = Base.text(table.concat(where, " · "), 14, { color = Base.GREY, max_width = text_w })
    local content = OverlapGroup:new({
        dimen = Geom:new({ w = inner, h = h }),
        LeftContainer:new({
            dimen = Geom:new({ w = inner, h = h }),
            Base.tap(lines, function()
                self:choose(i)
            end),
        }),
        RightContainer:new({ dimen = Geom:new({ w = inner, h = h }), remove }),
    })
    return FrameContainer:new({
        bordersize = 0,
        padding = 0,
        padding_left = pad,
        padding_right = pad,
        content,
    })
end

function Notes:choose(i)
    local item = self.rows[i]
    self:close()
    if item then
        self.view.ui.bookmark:gotoBookmark(item.page, item.pos0)
    end
end

-- ask: with «Удалить заметку?» first (a person's tap); the scenarios skip it.
function Notes:remove(i, ask)
    local item = self.rows[i]
    if not item then
        return
    end
    local go = function()
        self.view.ui.bookmark:removeItem(item, i)
        self:refresh()
    end
    if not ask then
        return go()
    end
    UIManager:show(ConfirmBox:new({
        text = "Удалить заметку?",
        ok_text = "Удалить",
        ok_callback = go,
    }))
end

return Notes
