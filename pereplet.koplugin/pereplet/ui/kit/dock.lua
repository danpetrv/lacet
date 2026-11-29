-- The bar at the bottom of the library: the book read last, and «Читать».
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local Size = require("ui/size")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")
local Cover = require("pereplet.ui.kit.cover")

local Dock = {}

-- opts: book, width, app, on_read(book).
function Dock.new(opts)
    local book, w = opts.book, opts.width
    local pad = Base.px(16)
    local h = Base.px(96)
    local cover_h = h - Base.px(20)
    local cover_w = math.floor(cover_h * 2 / 3)
    local pill = FrameContainer:new({
        bordersize = Base.px(2),
        radius = Base.px(19),
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new({
            dimen = Geom:new({ w = Base.px(110), h = Base.px(40) }),
            Base.text("Читать", 16, { bold = true }),
        }),
    })
    local text_w = w - 2 * pad - cover_w - Base.px(12) - pill:getSize().w - Base.px(12)
    local authors = {}
    for _, a in ipairs(book.authors or {}) do
        authors[#authors + 1] = a.name
    end
    local inner_w = w - 2 * pad
    local body = OverlapGroup:new({
        dimen = Geom:new({ w = inner_w, h = h }),
        LeftContainer:new({
            dimen = Geom:new({ w = inner_w, h = h }),
            HorizontalGroup:new({
                align = "center",
                Cover.new({ book = book, width = cover_w, height = cover_h, app = opts.app }),
                HorizontalSpan:new({ width = Base.px(12) }),
                VerticalGroup:new({
                    align = "left",
                    Base.text(book.title, 17, { bold = true, max_width = text_w }),
                    Base.gap(Base.px(2)),
                    Base.text(table.concat(authors, ", "), 14, { color = Base.GREY, max_width = text_w }),
                }),
            }),
        }),
        RightContainer:new({ dimen = Geom:new({ w = inner_w, h = h }), pill }),
    })
    local dock = VerticalGroup:new({
        LineWidget:new({ dimen = Geom:new({ w = w, h = Size.line.thick }) }),
        FrameContainer:new({ bordersize = 0, padding = 0, padding_left = pad, padding_right = pad, body }),
    })
    return Base.tap(dock, function()
        opts.on_read(book)
    end)
end

return Dock
