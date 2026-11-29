-- A book in a list: its cover with the service's letter, the title, the authors, and the
-- caption «17% · Яндекс Книги».
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")
local Cover = require("pereplet.ui.kit.cover")

local BookRow = {}

local function names(book)
    local out = {}
    for _, a in ipairs(book.authors or {}) do
        out[#out + 1] = a.name
    end
    return table.concat(out, ", ")
end

-- opts: book, width, height, app, on_tap(book).
function BookRow.new(opts)
    local book, w, h = opts.book, opts.width, opts.height
    local cover_h = h - Base.px(16)
    local cover_w = math.floor(cover_h * 2 / 3)
    local gap = Base.px(16)
    local text_w = w - cover_w - gap
    local lines = VerticalGroup:new({
        align = "left",
        Base.text(book.title, 18, { bold = true, max_width = text_w }),
    })
    local who = names(book)
    if who ~= "" then
        lines[#lines + 1] = Base.gap(Base.px(4))
        lines[#lines + 1] = Base.text(who, 15, { color = Base.GREY, max_width = text_w })
    end
    lines[#lines + 1] = Base.gap(Base.px(4))
    lines[#lines + 1] =
        Base.text(Cover.caption(book, opts.app), 15, { color = Base.GREY, max_width = text_w })
    local row = LeftContainer:new({
        dimen = Geom:new({ w = w, h = h }),
        HorizontalGroup:new({
            align = "center",
            Cover.new({ book = book, width = cover_w, height = cover_h, app = opts.app }),
            HorizontalSpan:new({ width = gap }),
            lines,
        }),
    })
    return Base.tap(row, function()
        opts.on_tap(book)
    end)
end

return BookRow
