-- One shelf of the library as a list: «Все книги · 12», «Читаю · 4», «Прочитанные · 2».
local BookRow = require("pereplet.ui.kit.bookrow")
local List = require("pereplet.ui.kit.list")
local Base = require("pereplet.ui.kit.base")
local Reading = require("pereplet.ui.screens.reading")

local Shelf = {}

Shelf.TITLES = { reading = "Читаю", all = "Все книги", finished = "Прочитанные" }

-- A new screen for the shelf `kind`; it keeps its page while the library changes under it.
function Shelf.screen(kind)
    local screen = {
        title = Shelf.TITLES[kind],
        page = 1,
        listens = { library_changed = true, cover_ready = true, book_whole = true },
    }
    function screen.build(ctx, width, height)
        local app = ctx.app
        local items = app.library:shelves()[kind] or {}
        local list = List:new({
            title = screen.title,
            items = items,
            page = screen.page,
            width = width,
            height = height,
            row_h = Base.px(130),
            row = function(book, w, h)
                return BookRow.new({
                    book = book,
                    width = w,
                    height = h,
                    app = app,
                    on_tap = Reading.tap(app),
                })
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
        local first = (list.page - 1) * list.per_page
        local shown = {}
        for i = first + 1, math.min(first + list.per_page, #items) do
            shown[#shown + 1] = items[i]
        end
        if app.covers then
            app.covers:want(shown)
        end
        return list
    end
    return screen
end

return Shelf
