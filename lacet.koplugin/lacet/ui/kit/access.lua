-- How a book is had, in words: the line under it in lists, whether its cover is dimmed, why it
-- does not open, and the note when it opens out of the subscription. LitRes's books say how
-- they came (by the subscription, bought); others keep naming their service. No widgets here.
local Access = {}

local function downloaded(book, app)
    return book.downloaded == true or (app.books ~= nil and app.books:whole(book.ref) == true)
end

local function progress(book)
    if book.shelf_state == "finished" then
        return "Прочитана"
    end
    if book.progress and book.progress.percent and book.progress.percent > 0 then
        return book.progress.percent .. "%"
    end
    return nil
end

-- «17% · по подписке», «куплена», «60% · вне подписки», «Недоступно», «только покупка» (found
-- in the catalog); «17% · скачана · Яндекс Книги» for a service that does not say how.
function Access.caption(book, app)
    if book.access == "purchase_only" then
        return "только покупка"
    end
    local parts = {}
    local function add(s)
        if s then
            parts[#parts + 1] = s
        end
    end
    if book.provider == "litres" then
        if book.access == "unavailable" and not downloaded(book, app) then
            return "Недоступно"
        end
        add(progress(book))
        if book.access == "owned" then
            add("куплена")
        elseif book.access == "unavailable" then
            add("вне подписки")
        else
            add("по подписке")
        end
        return table.concat(parts, " · ")
    end
    add(progress(book))
    if downloaded(book, app) then
        add("скачана")
    end
    local p = app.providers:get(book.provider)
    add(p and p.title)
    return table.concat(parts, " · ")
end

-- Under a cover in «Читаю»: the percent; «Недоступно» for a book that cannot be opened.
function Access.short(book, app)
    if book.access == "purchase_only" then
        return "только покупка"
    end
    if Access.dim(book, app) then
        return "Недоступно"
    end
    local pct = book.progress and book.progress.percent
    return (pct and pct > 0) and (pct .. "%") or ""
end

-- A book that cannot be opened: not to be had and not here.
function Access.dim(book, app)
    if book.access == "purchase_only" then
        return true
    end
    return book.access == "unavailable" and not downloaded(book, app)
end

local function left(book)
    return type(book.extra) == "table" and book.extra.reason == "left_subscription"
end

-- Why a book not to be had does not open.
function Access.why_not(book)
    if left(book) then
        return "Этой книги больше нет в подписке Литреса"
    end
    return "Подписка Литреса закончилась"
end

-- Said once when a book out of the subscription opens (it is here): its place stays here.
function Access.note(book)
    if book.access ~= "unavailable" then
        return nil
    end
    if left(book) then
        return "Книги больше нет в подписке Литреса: читать можно, но место не уходит на телефон"
    end
    return "Подписка закончилась: читать можно, но место не уходит на телефон"
end

local NOT_HAD = "Недоступна по вашей подписке"

-- What a book's card offers. o: book (the card's), here (the same book in the device's library, or
-- nil), details (the service's card, or nil while it comes), app, can_want (the service has
-- «Хочу прочитать»), wanted (pressed here already).
-- -> { continue = "Продолжить · 42%" | nil, read, want, why (a line instead of buttons) | nil,
--      loading }. Nothing is offered that would only fail: a book of the library that cannot be
-- read now (and is not here whole) is not «Продолжить»; a book the service has in its library
-- already is not «Хочу прочитать» (Yandex would get a second card).
function Access.card(o)
    local out = { read = false, want = false }
    local here, d, app = o.here, o.details, o.app
    local readable = not d or d.readable
    if here then
        if Access.dim(here, app) then
            if here.access ~= "purchase_only" then
                out.why = Access.why_not(here)
            end
            return out
        end
        if readable or downloaded(here, app) then
            local pct = here.progress and here.progress.percent
            if pct and pct > 0 then
                out.continue = "Продолжить · " .. pct .. "%"
            else
                -- «хочу прочитать», never begun: it is read, not continued
                out.continue = here.shelf_state == "want" and "Читать" or "Продолжить"
            end
            return out
        end
        out.why = NOT_HAD
        return out
    end
    if not d then
        out.loading = true
        return out
    end
    if d.book.access == "purchase_only" then
        return out -- «только покупка» is said under the authors already
    end
    if not d.readable then
        out.why = NOT_HAD
        return out
    end
    out.read = true
    out.want = o.can_want == true and not d.wanted and not d.book.in_library and not o.wanted
    return out
end

return Access
