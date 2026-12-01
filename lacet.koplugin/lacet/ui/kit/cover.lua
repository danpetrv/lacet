-- A book's cover in a box of the given size: the picture once it is on the device, a framed
-- stand-in with the title until then, and the service's letter («Я», «Л») in the bottom right
-- corner. A book that cannot be had now (and is not here) is dimmed (ui/kit/access.lua).
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local ImageWidget = require("ui/widget/imagewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local TextBoxWidget = require("ui/widget/textboxwidget")
local Font = require("ui/font")

local Access = require("lacet.ui.kit.access")
local Base = require("lacet.ui.kit.base")

local Cover = {}

local function stand_in(book, w, h)
    local border = Base.px(1)
    return FrameContainer:new({
        width = w,
        height = h,
        bordersize = border,
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new({
            dimen = Geom:new({ w = w - 2 * border, h = h - 2 * border }),
            TextBoxWidget:new({
                text = book.title or "",
                face = Font:getFace("cfont", math.max(10, math.floor(Base.px(14) * w / Base.px(120)))),
                width = w - 2 * border - Base.px(8),
                height = h - 2 * border - Base.px(8),
                height_overflow_show_ellipsis = true,
                alignment = "center",
                fgcolor = Base.GREY,
            }),
        }),
    })
end

local function badge(letter, side)
    return FrameContainer:new({
        bordersize = Base.px(1),
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        CenterContainer:new({
            dimen = Geom:new({ w = side, h = side }),
            Base.text(letter, Base.font_size(side * 0.55), { bold = true }),
        }),
    })
end

-- opts: book, width, height, app (covers, providers).
function Cover.new(opts)
    local book, w, h, app = opts.book, opts.width, opts.height, opts.app
    -- The copy made for this size; the cover itself if a copy cannot be made.
    local path = app.covers and (app.covers:sized(book, w, h) or app.covers:path(book))
    local picture
    local dim = Access.dim(book, app)
    if path then
        picture = ImageWidget:new({ file = path, width = w, height = h, file_do_cache = false, dim = dim })
    else
        picture = stand_in(book, w, h)
    end
    local group = OverlapGroup:new({ dimen = Geom:new({ w = w, h = h }), picture })
    local p = app.providers:get(book.provider)
    if p and p.badge then
        local b = badge(p.badge, math.max(Base.px(10), math.floor(w / 7)))
        local bsize = b:getSize()
        b.overlap_offset = { w - bsize.w, h - bsize.h } -- bottom right corner
        group[#group + 1] = b
        group.badge = b
    end
    return group
end

-- What a screen shows as the line under a book: «17% · Яндекс Книги», «17% · по подписке».
function Cover.caption(book, app)
    return Access.caption(book, app)
end

return Cover
