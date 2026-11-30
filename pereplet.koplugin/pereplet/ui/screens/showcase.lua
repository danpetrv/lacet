-- «Витрины»: «Яндекс Книги | Литрес» at the top (only the signed-in ones; with one, no switch),
-- the choice kept; the service's sections, each a heading with «›» (its whole list) and a row of
-- four covers (a tap: the book's card). Without network the showcase last loaded is shown, said
-- to be not fresh; it is loaded again when the network comes back.
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")
local CatalogList = require("pereplet.ui.screens.list")
local CoverStrip = require("pereplet.ui.kit.coverstrip")
local Pager = require("pereplet.ui.kit.pager")

local PAD = 24
local SETTING = "pereplet_showcase"
local CACHED = "Показана сохранённая витрина"

local Showcase = {
    title = "Витрины",
    listens = { showcase_changed = true, cover_ready = true, account_changed = true, library_changed = true },
    -- provider id -> { res, info, busy, stale }
    state = {},
    page = 1,
}

local function settings()
    return rawget(_G, "G_reader_settings")
end

-- The service shown: the one chosen last, if it is still signed in; else the first.
function Showcase.chosen(app)
    local connected = app.providers:connected()
    local s = settings()
    local want = s and s:readSetting(SETTING)
    for _, p in ipairs(connected) do
        if p.id == want then
            return p
        end
    end
    return connected[1]
end

Showcase.actions = {}

function Showcase.actions.choose(ctx, id)
    local s = settings()
    if s then
        s:saveSetting(SETTING, id)
    end
    Showcase.page = 1
    ctx.shell:refresh()
end

function Showcase.load(ctx, id)
    local st = Showcase.state[id] or {}
    Showcase.state[id] = st
    if st.busy then
        return
    end
    st.busy, st.stale = true, false
    -- The kept showcase comes at once, inside the build that asked: no repaint for it.
    local now = true
    ctx.app.catalog:showcase(id, function(res, info)
        st.res, st.info = res, info
        if not info.cached or info.err then
            st.busy = false
        end
        if not now then
            ctx.shell:refresh()
        end
    end)
    now = false
end

local function watch_network(ctx)
    if Showcase.watching == ctx.app then
        return
    end
    Showcase.watching = ctx.app
    -- The network is back: what failed to load is loaded again when next shown.
    ctx.app.events:on("network", function()
        for _, st in pairs(Showcase.state) do
            if st.info and st.info.err then
                st.stale = true
            end
        end
    end)
end

local function switch(ctx, connected, current, width)
    local row = HorizontalGroup:new({ align = "center" })
    for i, p in ipairs(connected) do
        if i > 1 then
            row[#row + 1] = HorizontalSpan:new({ width = Base.px(16) })
            row[#row + 1] = Base.text("|", 22, { color = Base.GREY })
            row[#row + 1] = HorizontalSpan:new({ width = Base.px(16) })
        end
        local on = p.id == current.id
        row[#row + 1] = Base.tap(
            Base.text(p.title, 21, { bold = on, color = not on and Base.GREY or nil }),
            function()
                Showcase.actions.choose(ctx, p.id)
            end
        )
    end
    return FrameContainer:new({
        bordersize = 0,
        padding = 0,
        padding_left = Base.px(PAD),
        LeftContainer:new({ dimen = Geom:new({ w = width - 2 * Base.px(PAD), h = Base.px(48) }), row }),
    })
end

local function say(text, width, opts)
    return FrameContainer:new({
        bordersize = 0,
        padding = 0,
        padding_left = Base.px(PAD),
        padding_bottom = Base.px(8),
        Base.text(text, (opts and opts.size) or 17, {
            color = not (opts and opts.bold) and Base.GREY or nil,
            bold = opts and opts.bold,
            max_width = width - 2 * Base.px(PAD),
        }),
    })
end

local function section(ctx, p, sec, width, cover_h)
    local inner = width - 2 * Base.px(PAD)
    local head = Base.tap(
        LeftContainer:new({
            dimen = Geom:new({ w = inner, h = Base.px(50) }),
            Base.text(sec.title .. " ›", 20, { bold = true, max_width = inner }),
        }),
        function()
            ctx.shell:push(CatalogList.screen({
                provider = p.id,
                kind = "section",
                id = sec.id,
                title = sec.title,
                items = sec.items,
            }))
        end
    )
    return FrameContainer:new({
        bordersize = 0,
        padding = 0,
        padding_left = Base.px(PAD),
        VerticalGroup:new({
            align = "left",
            head,
            CoverStrip.new({
                books = sec.items,
                width = inner,
                cover_h = cover_h,
                app = ctx.app,
                on_tap = function(book)
                    CatalogList.open(ctx, book)
                end,
            }),
            Base.gap(Base.px(16)),
        }),
    })
end

function Showcase.build(ctx, width, height)
    local app = ctx.app
    watch_network(ctx)
    local body = VerticalGroup:new({
        align = "left",
        FrameContainer:new({
            bordersize = 0,
            padding = Base.px(PAD),
            padding_bottom = Base.px(8),
            Base.text("Витрины", 28, { bold = true, face = "tfont" }),
        }),
    })
    local connected = app.providers:connected()
    local p = Showcase.chosen(app)
    if not p then
        body[#body + 1] = say(
            "Войдите в Яндекс Книги или Литрес в Настройках",
            width
        )
        return body
    end
    if #connected > 1 then
        body[#body + 1] = switch(ctx, connected, p, width)
    end
    local st = Showcase.state[p.id]
    if not st or (st.stale and not st.busy) then
        Showcase.load(ctx, p.id)
        st = Showcase.state[p.id]
    end
    local res, info = st.res, st.info or {}
    if not res then
        body[#body + 1] = say(
            info.err and CatalogList.why(info.err) or "Загружаем витрину…",
            width,
            { size = 18 }
        )
        return body
    end
    if info.cached then
        body[#body + 1] = say(CACHED, width)
    end
    if res.note then
        body[#body + 1] = say(res.note, width, { bold = true, size = 18 })
    end
    if #res.sections == 0 and not res.note then
        body[#body + 1] = say("Витрина пуста", width)
    end

    -- Sections, as many to a page as fit; a swipe turns the page.
    local used = body:getSize().h
    body:resetLayout()
    local room = height - used
    local inner = width - 2 * Base.px(PAD)
    local cover_w = math.floor((inner - 3 * Base.px(14)) / 4)
    local under = Base.px(50) + Base.px(6) + Base.px(22) + Base.px(16)
    -- Two sections to a page at least: the covers shrink to fit.
    local cover_h =
        math.min(math.floor(cover_w * 1.5), math.floor((room - Pager.footer_height()) / 2) - under)
    local sec_h = under + cover_h
    local per_page = math.max(1, math.floor((room - Pager.footer_height()) / sec_h))
    local pages, want = {}, {}
    for i, sec in ipairs(res.sections) do
        local n = math.floor((i - 1) / per_page) + 1
        pages[n] = pages[n] or VerticalGroup:new({ align = "left" })
        pages[n][#pages[n] + 1] = section(ctx, p, sec, width, cover_h)
    end
    Showcase.page = math.max(1, math.min(Showcase.page, #pages))
    if #pages > 0 then
        for i = (Showcase.page - 1) * per_page + 1, math.min(Showcase.page * per_page, #res.sections) do
            for j = 1, math.min(4, #res.sections[i].items) do
                want[#want + 1] = res.sections[i].items[j]
            end
        end
        body[#body + 1] = Pager:new({
            width = width,
            height = room,
            pages = pages,
            page = Showcase.page,
            on_turn = function(n)
                Showcase.page = n
                ctx.shell:refresh()
            end,
        })
    end
    if app.covers then
        app.covers:want(want)
    end
    return body
end

return Showcase
