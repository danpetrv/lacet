-- «Читаю»: a row of covers with the percent read under each («Недоступно» if it cannot be read).
local CenterContainer = require("ui/widget/container/centercontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalGroup = require("ui/widget/verticalgroup")

local Access = require("pereplet.ui.kit.access")
local Base = require("pereplet.ui.kit.base")
local Cover = require("pereplet.ui.kit.cover")

local CoverStrip = {}

-- opts: books, count (4), width, cover_h, app, on_tap(book).
function CoverStrip.new(opts)
    local count = opts.count or 4
    local gap = Base.px(14)
    local cover_w = math.floor((opts.width - gap * (count - 1)) / count)
    local cover_h = opts.cover_h or math.floor(cover_w * 1.5)
    local row = HorizontalGroup:new({ align = "top" })
    for i = 1, math.min(count, #opts.books) do
        local book = opts.books[i]
        local cell = VerticalGroup:new({
            Cover.new({ book = book, width = cover_w, height = cover_h, app = opts.app }),
            Base.gap(Base.px(6)),
            CenterContainer:new({
                dimen = Geom:new({ w = cover_w, h = Base.px(22) }),
                Base.text(Access.short(book, opts.app), 15, { color = Base.GREY }),
            }),
        })
        if i > 1 then
            row[#row + 1] = HorizontalSpan:new({ width = gap })
        end
        row[#row + 1] = Base.tap(cell, function()
            opts.on_tap(book)
        end)
    end
    return row
end

return CoverStrip
