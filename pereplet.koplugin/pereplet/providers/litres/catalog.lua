-- LitRes's catalog: search (what can be read, and apart what only buying gives), the
-- showcase, a section, an author's and a series' books, a book's card, «Читать» (nothing to
-- write: a book of the subscription downloads as it is) and «Отложить» (the wishlist, by a
-- press). Nothing here ever buys anything. Network work: inside a job.
local Arts = require("pereplet.providers.litres.arts")
local Catalog = require("pereplet.core.catalog")
local Err = require("pereplet.core.err")
local Url = require("pereplet.core.url")

local LCatalog = {}

local LIMIT = 20
local NOTE = "Подписка Литреса закончилась"

-- The showcase's sections. by_subscription: shown only while the subscription is on.
local SECTIONS = {
    { id = "recommended", title = "Рекомендуем вам", path = "arts/personal-recommendations" },
    {
        id = "new",
        title = "Новинки по подписке",
        path = "arts?o=new&only_litres_subscription_arts=true",
        by_subscription = true,
    },
    {
        id = "popular",
        title = "Популярное по подписке",
        path = "arts?o=popular&only_litres_subscription_arts=true",
        by_subscription = true,
    },
}

local function with_limit(path)
    return path .. (path:find("?", 1, true) and "&" or "?") .. "limit=" .. LIMIT
end

-- deps: client (providers/litres/client.lua), cdn (where covers come from).
function LCatalog.new(deps)
    local client = deps.client
    local c = {}

    local function active()
        local me, err = client:get("users/me")
        if not me then
            return nil, err
        end
        local sub = type(me.data) == "table" and me.data.subscription
        return type(sub) == "table" and sub.is_active == true
    end

    -- Without the subscription only what is bought can be read, whatever the art says.
    local function book(a, on)
        local b = Arts.to_book(a, { active = on, cdn = deps.cdn, catalog = true })
        if b and not on and b.access == "subscription" then
            b.access = "purchase_only"
        end
        return b
    end

    -- A list page (pagination.next_page) of books, kept by keep(book).
    local function list(path, on, keep)
        local payload, err = client:get(path)
        if not payload then
            return nil, err
        end
        local items = {}
        for _, a in ipairs(type(payload.data) == "table" and payload.data or {}) do
            local b = book(a, on)
            if b and (not keep or keep(b)) then
                items[#items + 1] = b
            end
        end
        local nxt = type(payload.pagination) == "table" and payload.pagination.next_page or nil
        return { items = items, next = type(nxt) == "string" and nxt ~= "" and nxt ~= path and nxt or nil }
    end

    local function search_path(query, offset, filtered, limit)
        local q = {
            { "q", query },
            { "types", "text_book" },
            { "limit", limit or LIMIT },
            { "offset", offset or 0 },
        }
        if filtered then
            q[#q + 1] = { "only_litres_subscription_arts", "true" }
        end
        return "search?" .. Url.form(q)
    end

    local function text_books(payload)
        local extra = type(payload.extra) == "table" and payload.extra or {}
        local counters = type(extra.counters) == "table" and extra.counters or {}
        return tonumber(counters.text_book)
    end

    local function readable(b)
        return b.access == "subscription" or b.access == "owned"
    end

    -- cursor: { offset, active } from the page before; the subscription is asked on the first.
    -- kind nil: what can be read (the subscription's, and what is bought); "purchase_only": the
    -- rest. Without the subscription only what is bought can be read.
    function c:search(query, kind, cursor)
        local on, err
        if type(cursor) == "table" then
            on = cursor.active
        else
            on, err = active()
            if on == nil then
                return nil, err
            end
        end
        local offset = type(cursor) == "table" and cursor.offset or 0
        local filtered = on and kind ~= "purchase_only"
        local payload
        payload, err = client:get(search_path(query, offset, filtered))
        if not payload then
            return nil, err
        end
        local items = {}
        for _, found in ipairs(type(payload.data) == "table" and payload.data or {}) do
            local b = type(found) == "table" and book(found.instance, on)
            local keep
            if b and kind == "purchase_only" then
                -- A bought book is in the readable block.
                keep = b.access == "purchase_only"
            elseif b then
                keep = readable(b)
            end
            if keep then
                items[#items + 1] = b
            end
        end
        local extra = type(payload.extra) == "table" and payload.extra or {}
        local nxt = type(extra.pagination) == "table" and tonumber(extra.pagination.next_offset) or nil
        local res = { items = items, next = nxt and nxt > offset and { offset = nxt, active = on } or nil }
        if kind == "purchase_only" or type(cursor) == "table" then
            return res
        end
        local all = text_books(payload)
        if not on then
            -- One unfiltered search: its count is everything, the bought ones among it.
            res.others = (all or 0) > #items and true or nil
            return res
        end
        -- The unfiltered search: the bought books the filter leaves out (they go first), and how
        -- many more only buying gives: everything less the subscription's and the bought.
        local whole = client:get(search_path(query, 0, false))
        local bought = {}
        local have = {}
        for _, b in ipairs(items) do
            have[b.id] = true
        end
        for _, found in ipairs(whole and type(whole.data) == "table" and whole.data or {}) do
            local b = type(found) == "table" and book(found.instance, on)
            if b and b.access == "owned" and not have[b.id] then
                bought[#bought + 1] = b
            end
        end
        for i = #bought, 1, -1 do
            table.insert(items, 1, bought[i])
        end
        res.total = all and (all + #bought) or nil
        local more = whole and text_books(whole)
        if more and all and more > all + #bought then
            res.others = more - all - #bought
        elseif not whole then
            res.others = true -- not counted: there may be some
        end
        return res
    end

    function c:showcase()
        local on, err = active()
        if on == nil then
            return nil, err
        end
        local sections = {}
        for _, s in ipairs(SECTIONS) do
            if on or not s.by_subscription then
                local page
                page, err = list(with_limit(s.path), on)
                if not page then
                    return nil, err
                end
                if #page.items > 0 then
                    sections[#sections + 1] = {
                        id = s.id,
                        title = s.title,
                        items = page.items,
                        -- section() goes on from here
                        next = page.next and { next = page.next, active = on } or nil,
                    }
                end
            end
        end
        return { sections = sections, note = not on and NOTE or nil }
    end

    -- cursor: { next (LitRes's next_page), active }.
    local function paged(path, cursor)
        local on, err
        if type(cursor) == "table" then
            on = cursor.active
        else
            on, err = active()
            if on == nil then
                return nil, err
            end
        end
        local res
        res, err = list(type(cursor) == "table" and cursor.next or with_limit(path), on)
        if not res then
            return nil, err
        end
        res.next = res.next and { next = res.next, active = on } or nil
        return res
    end

    function c:section(id, cursor)
        for _, s in ipairs(SECTIONS) do
            if s.id == id then
                return paged(s.path, cursor)
            end
        end
        return nil, Err.new("not_found", "litres: no section " .. tostring(id))
    end

    function c:author_books(id, cursor)
        return paged("authors/" .. id .. "/arts", cursor)
    end

    function c:series_books(id, cursor)
        return paged("series/" .. id .. "/arts", cursor)
    end

    local function card(id)
        local on, err = active()
        if on == nil then
            return nil, err
        end
        local payload
        payload, err = client:get("arts/" .. id)
        if not payload then
            return nil, err
        end
        local a = type(payload.data) == "table" and payload.data or nil
        if not a then
            return nil, Err.new("server", "litres: no art " .. tostring(id))
        end
        return a, on
    end

    function c:book(id)
        local a, on = card(id)
        if not a then
            return nil, on
        end
        local b, err = book(a, on)
        if not b then
            return nil, err or Err.new("not_found", "litres: not a text book")
        end
        local authors = {}
        for _, p in ipairs(type(a.persons) == "table" and a.persons or {}) do
            if
                type(p) == "table"
                and p.role == "author"
                and type(p.full_name) == "string"
                and p.id ~= nil
            then
                authors[#authors + 1] = { id = tostring(p.id), name = p.full_name }
            end
        end
        local s = type(a.series) == "table" and a.series[1] or nil
        local series
        if type(s) == "table" and s.id ~= nil and type(s.name) == "string" then
            series = { id = tostring(s.id), title = s.name }
        end
        return {
            book = b,
            annotation = Catalog.plain(a.html_annotation or a.annotation),
            authors = authors,
            series = series,
            readable = readable(b),
            wanted = a.is_liked == true,
        }
    end

    -- «Читать»: a book of the subscription (or a bought one) downloads as it is; it is "being
    -- read" from now, as when begun on the phone. Nothing is written.
    function c:take(id)
        local a, on = card(id)
        if not a then
            return nil, on
        end
        local b, err = Arts.to_book(a, { active = on, cdn = deps.cdn, shelf = "reading" })
        if not b then
            return nil, err or Err.new("not_found", "litres: not a text book")
        end
        if not readable(b) or (not on and b.access ~= "owned") then
            return nil, Err.new("denied", "litres: the book is not to be had")
        end
        return b
    end

    -- «Отложить»: the wishlist, not a cart and not an order (checked on the live site).
    function c:want(id)
        local ok, err = client:put("wishlist/arts/" .. id)
        if not ok then
            return nil, err
        end
        return true
    end

    return c
end

return LCatalog
