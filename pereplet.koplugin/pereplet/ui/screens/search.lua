-- «Поиск»: one line (KOReader's keyboard) and «Найти»; what is found comes in blocks, one per
-- signed-in service: «Яндекс Книги ›» (with the number when the service tells it), its best
-- three, and for LitRes «Ещё N — только покупка ›». «›» opens the service's whole list.
local Button = require("ui/widget/button")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputDialog = require("ui/widget/inputdialog")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")
local Catalog = require("pereplet.core.catalog")
local CatalogList = require("pereplet.ui.screens.list")

local PAD = 24
local BEST = 3 -- the best of a service shown in its block: three, or two if three do not fit
local HEAD_H, MORE_H = 56, 52
local HINT = "Название или автор"

local Search = {
    title = "Поиск",
    listens = { search_changed = true, cover_ready = true, account_changed = true, library_changed = true },
}

-- What the person typed, searched for at once. Also what the UI scenarios call.
Search.actions = {}

function Search.actions.find(ctx, query)
    query = (query or ""):match("^%s*(.-)%s*$")
    if query == "" then
        return
    end
    ctx.app.catalog:search(query)
    ctx.shell:refresh()
end

function Search.actions.ask(ctx)
    local dialog
    dialog = InputDialog:new({
        title = "Поиск",
        input = ctx.app.catalog:query() or "",
        input_hint = HINT,
        buttons = {
            {
                {
                    text = "Отмена",
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = "Найти",
                    is_enter_default = true,
                    callback = function()
                        local text = dialog:getInputText()
                        UIManager:close(dialog)
                        Search.actions.find(ctx, text)
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- «Ещё 4 — только покупка ›», or without the number when the service does not tell it.
function Search.others_text(others)
    if type(others) == "number" then
        return "Ещё " .. others .. " — только покупка ›"
    end
    return "Ещё — только покупка ›"
end

-- «Литрес · 41 ›», «Яндекс Книги ›».
function Search.block_title(p, res)
    return p.title .. ((res and res.total) and (" · " .. res.total) or "") .. " ›"
end

local function line(width)
    return LineWidget:new({ dimen = Geom:new({ w = width, h = Size.line.thin }), background = Base.LIGHT })
end

local function tap_row(text, width, height, callback, opts)
    local inner = width - 2 * Base.px(PAD)
    local row = LeftContainer:new({
        dimen = Geom:new({ w = inner, h = height }),
        Base.text(text, (opts and opts.size) or 20, { bold = opts and opts.bold, max_width = inner }),
    })
    return Base.tap(
        FrameContainer:new({ bordersize = 0, padding = 0, padding_left = Base.px(PAD), row }),
        callback
    )
end

local function say(text, width, height)
    local inner = width - 2 * Base.px(PAD)
    return FrameContainer:new({
        bordersize = 0,
        padding = 0,
        padding_left = Base.px(PAD),
        LeftContainer:new({
            dimen = Geom:new({ w = inner, h = height }),
            Base.text(text, 17, { color = Base.GREY, max_width = inner }),
        }),
    })
end

local function block(ctx, p, res, width, row_h, best)
    local app = ctx.app
    local query = app.catalog:query()
    local group = VerticalGroup:new({ align = "left" })
    local head_h = Base.px(HEAD_H)
    group[#group + 1] = tap_row(Search.block_title(p, res), width, head_h, function()
        ctx.shell:push(CatalogList.screen({
            provider = p.id,
            kind = "search",
            query = query,
            title = p.title,
            total = res and res.total,
        }))
    end, { bold = true, size = 21 })
    if not res or res.busy then
        group[#group + 1] = say("Ищем…", width, math.floor(row_h / 2))
        return group, {}
    end
    if res.err then
        group[#group + 1] = say(CatalogList.why(res.err), width, math.floor(row_h / 2))
        return group, {}
    end
    local shown = {}
    for i = 1, math.min(best, #res.items) do
        local item = res.items[i]
        group[#group + 1] = FrameContainer:new({
            bordersize = 0,
            padding = 0,
            padding_left = Base.px(PAD),
            CatalogList.row(ctx, item, width - 2 * Base.px(PAD), row_h),
        })
        if not Catalog.is_link(item) then
            shown[#shown + 1] = item
        end
    end
    if #res.items == 0 and not res.others then
        group[#group + 1] = say("Ничего не нашлось", width, math.floor(row_h / 2))
    end
    if res.others then
        group[#group + 1] = tap_row(Search.others_text(res.others), width, Base.px(MORE_H), function()
            ctx.shell:push(CatalogList.screen({
                provider = p.id,
                kind = "purchase_only",
                query = query,
                title = "Только покупка",
                total = type(res.others) == "number" and res.others or nil,
            }))
        end, { size = 18 })
    end
    return group, shown
end

function Search.build(ctx, width, height)
    local app = ctx.app
    local pad = Base.px(PAD)
    local body = VerticalGroup:new({
        align = "left",
        FrameContainer:new({
            bordersize = 0,
            padding = pad,
            padding_bottom = Base.px(8),
            Base.text("Поиск", 28, { bold = true, face = "tfont" }),
        }),
    })
    local connected = app.providers:connected()
    if #connected == 0 then
        body[#body + 1] = say(
            "Войдите в Яндекс Книги или Литрес в Настройках",
            width,
            Base.px(60)
        )
        return body
    end

    -- The line: what was asked last (or the hint), and «Найти».
    local inner = width - 2 * pad
    local find = Button:new({
        text = "Найти",
        text_font_size = 18,
        radius = Base.px(8),
        callback = function()
            Search.actions.ask(ctx)
        end,
    })
    local field_w = inner - find:getSize().w - Base.px(16)
    local query = app.catalog:query()
    local field = Base.tap(
        FrameContainer:new({
            bordersize = Base.px(2),
            radius = Base.px(8),
            padding = Base.px(10),
            width = field_w,
            LeftContainer:new({
                dimen = Geom:new({ w = field_w - 2 * Base.px(12), h = Base.px(30) }),
                Base.text(query or HINT, 18, {
                    color = not query and Base.GREY or nil,
                    max_width = field_w - 2 * Base.px(12),
                }),
            }),
        }),
        function()
            Search.actions.ask(ctx)
        end
    )
    body[#body + 1] = FrameContainer:new({
        bordersize = 0,
        padding = 0,
        padding_left = pad,
        HorizontalGroup:new({ align = "center", field, HorizontalSpan:new({ width = Base.px(16) }), find }),
    })
    body[#body + 1] = Base.gap(Base.px(12))
    if not query then
        return body
    end

    app.catalog:catch_up() -- a service signed in since the search
    local results = app.catalog:results()
    local want = {}
    local row_h = Base.px(90)
    -- Three of each service if they fit under the line, else two.
    local used = body:getSize().h
    body:resetLayout()
    local fixed = 0
    for _, p in ipairs(connected) do
        fixed = fixed
            + Base.px(HEAD_H)
            + Size.line.thin
            + ((results[p.id] or {}).others and Base.px(MORE_H) or 0)
    end
    local best = BEST
    if used + fixed + #connected * BEST * row_h > height then
        best = BEST - 1
    end
    for _, p in ipairs(connected) do
        body[#body + 1] = line(width)
        local group, shown = block(ctx, p, results[p.id], width, row_h, best)
        body[#body + 1] = group
        for _, b in ipairs(shown) do
            want[#want + 1] = b
        end
    end
    if app.covers then
        app.covers:want(want)
    end
    return body
end

return Search
