-- «Мои книги»: «Читаю» with covers and percents, rows to «Все книги» and «Прочитанные», the
-- dock with the book read last. Books come from app.library, whatever their service.
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local Size = require("ui/size")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local Base = require("pereplet.ui.kit.base")
local CoverStrip = require("pereplet.ui.kit.coverstrip")
local Dock = require("pereplet.ui.kit.dock")
local Reading = require("pereplet.ui.screens.reading")
local Shelf = require("pereplet.ui.screens.shelf")

local PAD = 24

-- «Все книги · 12 ›» across the width; a tap opens the shelf.
local function shelf_row(ctx, kind, count, width, height)
    local inner = width - 2 * Base.px(PAD)
    local row = OverlapGroup:new({
        dimen = Geom:new({ w = inner, h = height }),
        LeftContainer:new({
            dimen = Geom:new({ w = inner, h = height }),
            Base.text(Shelf.TITLES[kind] .. " · " .. count, 20, { bold = true }),
        }),
        RightContainer:new({
            dimen = Geom:new({ w = inner, h = height }),
            Base.text("›", 28, { bold = true }),
        }),
    })
    return Base.tap(
        FrameContainer:new({ bordersize = 0, padding = 0, padding_left = Base.px(PAD), row }),
        function()
            ctx.shell:push(Shelf.screen(kind))
        end
    )
end

local function line(width)
    return LineWidget:new({ dimen = Geom:new({ w = width, h = Size.line.thin }), background = Base.LIGHT })
end

-- The services one can sign in to, as «Яндекс Книги или Литрес».
local function service_names(app)
    local names = {}
    for _, p in ipairs(app.providers:all()) do
        names[#names + 1] = p.title
    end
    return table.concat(names, " или ")
end

local function centered(width, height, widgets)
    local group = VerticalGroup:new({ align = "center" })
    for _, w in ipairs(widgets) do
        group[#group + 1] = w
    end
    return CenterContainer:new({ dimen = Geom:new({ w = width, h = height }), group })
end

-- The height of a group being built; it is measured again once more is added.
local function height_of(group)
    local h = group:getSize().h
    group:resetLayout()
    return h
end

local function expired_providers(app)
    local out = {}
    for _, p in ipairs(app.providers:all()) do
        if p.account():state() == "expired" then
            out[#out + 1] = p
        end
    end
    return out
end

local function button(text, callback)
    return Button:new({ text = text, text_font_size = 18, radius = Base.px(8), callback = callback })
end

-- What an empty library says: why it is empty, and what to do about it.
local function empty_lines(ctx, signed, expired)
    local app = ctx.app
    local open_settings = function()
        ctx.shell:show("settings")
    end
    if #expired > 0 then
        return {
            Base.text(expired[1].title .. ": сессия истекла", 18),
            Base.gap(Base.px(20)),
            button("Войти снова", open_settings),
        }
    end
    if not signed then
        return {
            Base.text("Войдите в " .. service_names(app) .. " в Настройках", 18),
            Base.gap(Base.px(20)),
            button("Открыть настройки", open_settings),
        }
    end
    if app.library:refreshing() then
        return { Base.text("Загружаем библиотеку…", 18, { color = Base.GREY }) }
    end
    for _, p in ipairs(app.providers:connected()) do
        local err = app.library:last_error(p.id)
        if err then
            return {
                Base.text("Не удалось загрузить библиотеку", 18),
                Base.gap(Base.px(8)),
                Base.text(
                    err.kind == "network" and "Нет связи. Проверьте Wi-Fi"
                        or "Сервис не отвечает, попробуйте позже",
                    15,
                    {
                        color = Base.GREY,
                    }
                ),
                Base.gap(Base.px(20)),
                button("Повторить", function()
                    app.library:refresh({ force = true })
                    ctx.shell:refresh()
                end),
            }
        end
    end
    return {
        Base.text("Здесь пока пусто", 18),
        Base.gap(Base.px(8)),
        Base.text(
            "Книги, добавленные в телефоне, появятся здесь",
            15,
            { color = Base.GREY }
        ),
    }
end

local function build(ctx, width, height)
    local app = ctx.app
    local heading = FrameContainer:new({
        bordersize = 0,
        padding = Base.px(PAD),
        padding_bottom = Base.px(8),
        Base.text("Мои книги", 28, { bold = true, face = "tfont" }),
    })
    local body = VerticalGroup:new({ align = "left", heading })
    local rest = height - heading:getSize().h
    local shelves = app.library and app.library:shelves() or { reading = {}, all = {}, finished = {} }
    local signed = #app.providers:connected() > 0 or #expired_providers(app) > 0

    local expired = expired_providers(app)
    if #shelves.all == 0 then
        body[#body + 1] = centered(width, rest, empty_lines(ctx, signed, expired))
        return body
    end

    for _, p in ipairs(expired) do
        local note =
            Base.text(p.title .. ": сессия истекла · войти ›", 16, { bold = true })
        body[#body + 1] = Base.tap(
            FrameContainer:new({ bordersize = 0, padding = 0, padding_left = Base.px(PAD), note }),
            function()
                ctx.shell:show("settings")
            end
        )
        body[#body + 1] = Base.gap(Base.px(10))
    end

    local row_h = Base.px(64)
    local dock_book = shelves.reading[1] or shelves.all[1]
    local dock = Dock.new({ book = dock_book, width = width, app = app, on_read = Reading.tap(app) })
    local inner = width - 2 * Base.px(PAD)
    local strip_room = height - height_of(body) - dock:getSize().h - 3 * row_h - Base.px(60)
    local want = { dock_book }
    if #shelves.reading > 0 then
        body[#body + 1] = shelf_row(ctx, "reading", #shelves.reading, width, row_h)
        local cover_w = math.floor((inner - 3 * Base.px(14)) / 4)
        local cover_h = math.min(math.floor(cover_w * 1.5), math.max(Base.px(120), strip_room))
        body[#body + 1] = FrameContainer:new({
            bordersize = 0,
            padding = 0,
            padding_left = Base.px(PAD),
            CoverStrip.new({
                books = shelves.reading,
                width = inner,
                cover_h = cover_h,
                app = app,
                on_tap = Reading.tap(app),
            }),
        })
        for i = 1, math.min(4, #shelves.reading) do
            want[#want + 1] = shelves.reading[i]
        end
        body[#body + 1] = Base.gap(Base.px(16))
    end
    body[#body + 1] = line(width)
    body[#body + 1] = shelf_row(ctx, "all", #shelves.all, width, row_h)
    body[#body + 1] = line(width)
    body[#body + 1] = shelf_row(ctx, "finished", #shelves.finished, width, row_h)
    body[#body + 1] = line(width)
    body[#body + 1] = VerticalSpan:new({ width = math.max(0, height - height_of(body) - dock:getSize().h) })
    body[#body + 1] = dock
    if app.covers then
        app.covers:want(want)
    end
    return body
end

return {
    title = "Мои книги",
    listens = {
        library_changed = true,
        cover_ready = true,
        signed_out = true,
        library_failed = true,
        account_changed = true,
        book_whole = true,
    },
    build = build,
}
