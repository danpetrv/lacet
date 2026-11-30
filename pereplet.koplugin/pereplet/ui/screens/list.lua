-- One list for everything the catalog shows in full: a service's search, «только покупка», a
-- showcase section, an author's books, a series. Pages come from the service as they are
-- reached; a book opens its card, an author or a series its own list.
local BookRow = require("pereplet.ui.kit.bookrow")
local Catalog = require("pereplet.core.catalog")
local LinkRow = require("pereplet.ui.kit.linkrow")
local List = require("pereplet.ui.kit.list")
local Base = require("pereplet.ui.kit.base")
local Reading = require("pereplet.ui.screens.reading")

local CatalogList = {}

local SERIALS = "Сериалы — в следующих версиях"

-- What a failed page says.
function CatalogList.why(err)
    if err and err.kind == "network" then
        return "Нет сети"
    end
    if err and err.kind == "auth" then
        return "Сессия истекла. Войдите снова в Настройках"
    end
    return "Сервис не отвечает. Попробуйте позже"
end

-- A tap on something found: a book's card, an author's or a series' list; a serial cannot be
-- read here yet.
function CatalogList.open(ctx, item)
    if item.kind == "serial" then
        return Reading.say(SERIALS)
    end
    if Catalog.is_link(item) then
        return ctx.shell:push(CatalogList.screen({
            provider = item.provider,
            kind = item.kind,
            id = item.id,
            title = item.title,
        }))
    end
    ctx.shell:push(require("pereplet.ui.screens.card").screen(item))
end

-- A row of a list: a book or a link.
function CatalogList.row(ctx, item, width, height)
    if Catalog.is_link(item) then
        return LinkRow.new({
            link = item,
            width = width,
            height = height,
            on_tap = function(x)
                CatalogList.open(ctx, x)
            end,
        })
    end
    return BookRow.new({
        book = item,
        width = width,
        height = height,
        app = ctx.app,
        on_tap = function(x)
            CatalogList.open(ctx, x)
        end,
    })
end

-- source: { provider, kind = "search" | "purchase_only" | "section" | "author" | "series",
-- query | id, title, items (a section: what the showcase gave), total }.
function CatalogList.screen(source)
    local screen = {
        title = source.title,
        source = source,
        items = {},
        page = 1,
        next = nil,
        started = false,
        busy = false,
        err = nil,
        listens = { cover_ready = true, library_changed = true },
    }

    -- The next page of the service, added at the end.
    function screen.more(ctx)
        if screen.busy or (screen.started and not screen.next) then
            return
        end
        screen.busy = true
        local first = not screen.started
        screen.started = true
        ctx.app.catalog:page(source, screen.next, function(res, err)
            screen.busy = false
            if not res then
                screen.err = err
                screen.next = nil
            else
                screen.err = nil
                for _, x in ipairs(res.items or {}) do
                    screen.items[#screen.items + 1] = x
                end
                screen.next = res.next
            end
            -- A page with nothing to show (all audio) is no end: the next one is asked.
            if res and #(res.items or {}) == 0 and screen.next and first then
                screen.started = true
                return screen.more(ctx)
            end
            ctx.shell:refresh()
        end)
    end

    function screen.build(ctx, width, height)
        local app = ctx.app
        if not screen.started then
            screen.more(ctx)
        end
        local empty = screen.busy and "Загружаем…"
            or (screen.err and CatalogList.why(screen.err))
            or "Ничего не нашлось"
        local list = List:new({
            title = screen.title,
            items = screen.items,
            count = source.total or false,
            page = screen.page,
            width = width,
            height = height,
            row_h = Base.px(130),
            empty_text = empty,
            row = function(item, w, h)
                return CatalogList.row(ctx, item, w, h)
            end,
            on_back = function()
                ctx.shell:pop()
            end,
            on_page = function(n)
                screen.page = n
                ctx.shell:refresh()
            end,
        })
        screen.page = list.page
        screen.list = list
        -- The last page that is here: the next one of the service is asked for meanwhile.
        if list.page >= list:pages() and screen.next and not screen.busy then
            screen.more(ctx)
        end
        local first = (list.page - 1) * list.per_page
        local shown = {}
        for i = first + 1, math.min(first + list.per_page, #screen.items) do
            if not Catalog.is_link(screen.items[i]) then
                shown[#shown + 1] = screen.items[i]
            end
        end
        if app.covers then
            app.covers:want(shown)
        end
        return list
    end
    return screen
end

return CatalogList
