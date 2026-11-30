-- A book's card, for what search, showcases and their lists found: the cover, the title and the
-- authors, how the book is had, «Читать» or «Продолжить · 17%», «Хочу прочитать», the annotation
-- (it scrolls), and the author and the series as links to their books. Only «Читать» and «Хочу
-- прочитать» write to the account, and only when pressed.
local Button = require("ui/widget/button")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local VerticalGroup = require("ui/widget/verticalgroup")

local Access = require("pereplet.ui.kit.access")
local Base = require("pereplet.ui.kit.base")
local Cover = require("pereplet.ui.kit.cover")
local Provider = require("pereplet.core.provider")
local Reading = require("pereplet.ui.screens.reading")

local Card = {}

local PAD = 24
local NOT_HAD = "Недоступна по вашей подписке"

local function names(book)
    local out = {}
    for _, a in ipairs(book.authors or {}) do
        out[#out + 1] = a.name
    end
    return table.concat(out, ", ")
end

local function button(text, callback)
    return Button:new({ text = text, text_font_size = 18, radius = Base.px(8), callback = callback })
end

-- What the person can do with the book now: { text, act } in order, or a line saying why not.
function Card.actions(ctx, screen)
    local app, book, d = ctx.app, screen.book, screen.details
    local here = app.library:find(book.ref)
    if here then
        local pct = here.progress and here.progress.percent
        local text = (pct and pct > 0) and ("Продолжить · " .. pct .. "%")
            or "Продолжить"
        return {
            {
                text = text,
                act = function()
                    Reading.open(app, here)
                end,
            },
        }
    end
    if not d then
        return nil,
            screen.err and require("pereplet.ui.screens.list").why(screen.err) or "Загружаем…"
    end
    if d.book.access == "purchase_only" then
        return nil, nil -- «только покупка» is said under the authors already
    end
    if not d.readable then
        return nil, NOT_HAD
    end
    local list = {
        {
            text = "Читать",
            act = function()
                screen.read(ctx)
            end,
        },
    }
    local p = app.providers:get(book.provider)
    if p and Provider.can(p, "add_to_library") and not d.wanted and not screen.wanted then
        list[#list + 1] = {
            text = "Хочу прочитать",
            act = function()
                screen.want(ctx)
            end,
        }
    end
    return list
end

-- book: the Book as the list had it (shown at once, while its card comes).
function Card.screen(book)
    local screen = {
        title = book.title,
        book = book,
        details = nil,
        err = nil,
        started = false,
        busy = false,
        wanted = false,
        listens = { cover_ready = true, library_changed = true },
    }

    function screen.load(ctx)
        screen.started = true
        ctx.app.catalog:details(book.provider, book.id, function(d, err)
            screen.details, screen.err = d, err
            if d and d.book then
                -- The card knows more than the list did (how the book is had, its cover).
                d.book.cover = d.book.cover or book.cover
                screen.book = d.book
            end
            ctx.shell:refresh()
        end)
    end

    -- «Читать»: the service takes the book (Yandex adds it to its library), it is in the
    -- device's library at once, and it opens.
    function screen.read(ctx)
        if screen.busy then
            return
        end
        screen.busy = true
        ctx.app.catalog:read(screen.book, function(taken, err)
            screen.busy = false
            if not taken then
                if err and err.kind == "denied" then
                    return Reading.say(NOT_HAD)
                end
                return Reading.say(require("pereplet.ui.screens.list").why(err))
            end
            ctx.shell:refresh()
            Reading.open(ctx.app, taken)
        end)
    end

    function screen.want(ctx)
        if screen.busy then
            return
        end
        screen.busy = true
        ctx.app.catalog:want(screen.book, function(ok, err)
            screen.busy = false
            if ok then
                screen.wanted = true
                Reading.say("Добавлено в «Хочу прочитать»")
            else
                Reading.say(require("pereplet.ui.screens.list").why(err))
            end
            ctx.shell:refresh()
        end)
    end

    local function link_row(ctx, label, target, width)
        local inner = width - 2 * Base.px(PAD)
        local h = Base.px(48)
        local row = OverlapGroup:new({
            dimen = Geom:new({ w = inner, h = h }),
            LeftContainer:new({
                dimen = Geom:new({ w = inner, h = h }),
                Base.text(label, 17, { max_width = inner - Base.px(40) }),
            }),
            RightContainer:new({
                dimen = Geom:new({ w = inner, h = h }),
                Base.text("›", 26, { bold = true }),
            }),
        })
        return Base.tap(
            FrameContainer:new({ bordersize = 0, padding = 0, padding_left = Base.px(PAD), row }),
            function()
                ctx.shell:push(require("pereplet.ui.screens.list").screen(target))
            end
        )
    end

    function screen.build(ctx, width, height)
        local app = ctx.app
        if not screen.started then
            screen.load(ctx)
        end
        local b = screen.book
        local pad = Base.px(PAD)
        local inner = width - 2 * pad
        local heading = FrameContainer:new({
            bordersize = 0,
            padding = pad,
            padding_bottom = Base.px(12),
            Base.tap(Base.text("‹", 34, { bold = true }), function()
                ctx.shell:pop()
            end),
        })
        local body = VerticalGroup:new({ align = "left", heading })

        -- The cover, and beside it the title, the authors and how the book is had.
        local cover_w = math.floor(inner / 3)
        local cover_h = math.floor(cover_w * 1.5)
        local side_w = inner - cover_w - Base.px(20)
        local side = VerticalGroup:new({
            align = "left",
            TextBoxWidget:new({
                text = b.title,
                face = Font:getFace("cfont", 22),
                bold = true,
                width = side_w,
            }),
        })
        local who = names(b)
        if who ~= "" then
            side[#side + 1] = Base.gap(Base.px(8))
            side[#side + 1] = TextBoxWidget:new({
                text = who,
                face = Font:getFace("cfont", 17),
                fgcolor = Base.GREY,
                width = side_w,
            })
        end
        if b.provider == "litres" or b.access == "purchase_only" then
            side[#side + 1] = Base.gap(Base.px(8))
            side[#side + 1] = Base.text(Access.caption(b, app), 16, { color = Base.GREY, max_width = side_w })
        end
        local actions, why = Card.actions(ctx, screen)
        side[#side + 1] = Base.gap(Base.px(20))
        if actions then
            for i, a in ipairs(actions) do
                if i > 1 then
                    side[#side + 1] = Base.gap(Base.px(10))
                end
                side[#side + 1] = button(a.text, a.act)
            end
        elseif why then
            side[#side + 1] = Base.text(why, 17, { bold = true, max_width = side_w })
        end
        body[#body + 1] = FrameContainer:new({
            bordersize = 0,
            padding = 0,
            padding_left = pad,
            HorizontalGroup:new({
                align = "top",
                Cover.new({ book = b, width = cover_w, height = cover_h, app = app }),
                HorizontalSpan:new({ width = Base.px(20) }),
                side,
            }),
        })
        body[#body + 1] = Base.gap(Base.px(16))

        -- The author and the series, as links to their books.
        local d = screen.details
        local links = {}
        for i, a in ipairs(d and d.authors or {}) do
            if i <= 2 then
                links[#links + 1] = link_row(ctx, "Автор: " .. a.name, {
                    provider = b.provider,
                    kind = "author",
                    id = a.id,
                    title = a.name,
                }, width)
            end
        end
        if d and d.series then
            links[#links + 1] = link_row(ctx, "Серия: " .. d.series.title, {
                provider = b.provider,
                kind = "series",
                id = d.series.id,
                title = d.series.title,
            }, width)
        end

        -- The annotation takes what is left, and scrolls if it is longer.
        local used = body:getSize().h
        body:resetLayout()
        local links_h = #links * Base.px(48)
        local room = height - used - links_h - Base.px(24)
        if d and d.annotation and room > Base.px(60) then
            body[#body + 1] = FrameContainer:new({
                bordersize = 0,
                padding = 0,
                padding_left = pad,
                ScrollTextWidget:new({
                    text = d.annotation,
                    face = Font:getFace("cfont", 17),
                    width = inner,
                    height = room,
                    dialog = ctx.shell,
                }),
            })
            body[#body + 1] = Base.gap(Base.px(8))
        end
        for _, l in ipairs(links) do
            body[#body + 1] = l
        end
        if app.covers then
            app.covers:want({ b })
        end
        return body
    end
    return screen
end

return Card
