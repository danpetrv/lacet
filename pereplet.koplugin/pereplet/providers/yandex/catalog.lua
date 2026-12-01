-- Yandex's catalog: search and the showcase (GraphQL, the phone app's texts), an author's books
-- and a series (REST), a book's card, «Читать» and «Хочу прочитать». Only the last two write,
-- and only when the person presses them. Network work: inside a job.
local Book = require("pereplet.core.book")
local Cards = require("pereplet.providers.yandex.cards")
local Catalog = require("pereplet.core.catalog")
local Err = require("pereplet.core.err")
local Graphql = require("pereplet.providers.yandex.graphql")

local YCatalog = {}

local ROOT = "EKSEfw9w" -- the main feed, when RootShowcases does not tell
local PER_PAGE = 50
local FEWEST_BOOKS = 3 -- a section left with fewer has lost its books to the filter (audio)
local EMPTY_PAGES = 3 -- the feed is over after this many pages with nothing to show in a row

local function str(v)
    return type(v) == "string" and v ~= "" and v or nil
end

-- GraphQL gives the big picture (-ipad); -large beside it is a quarter of the weight, enough for
-- a row (there is no -small for many covers: checked live 2026-12-01).
local function cover(c)
    local url = type(c) == "table" and str(c.url) or nil
    if not url then
        return nil
    end
    return { url = Cards.sized(url, "large"), full = Cards.full_covers(url) }
end

local function persons(list)
    local out = {}
    for _, a in ipairs(type(list) == "table" and list or {}) do
        if type(a) == "table" and str(a.name) then
            out[#out + 1] = { name = a.name, ref = str(a.uuid) and ("yandex:author:" .. a.uuid) or nil }
        end
    end
    return out
end

local function has(list, x)
    for _, v in ipairs(type(list) == "table" and list or {}) do
        if v == x then
            return true
        end
    end
    return false
end

local function text_book(found)
    local b = type(found.book) == "table" and found.book or nil
    if not b or not str(b.uuid) then
        return nil
    end
    return Book.new({
        provider = "yandex",
        id = b.uuid,
        title = str(b.name) or "?",
        authors = persons(b.authors),
        cover = cover(b.cover),
        access = "subscription",
        in_library = type(found.progress) == "table" and found.progress.inLibrary == true,
    })
end

local function link(kind, uuid, title, subtitle, pic)
    if not str(uuid) then
        return nil
    end
    return Catalog.link({
        kind = kind,
        provider = "yandex",
        id = uuid,
        title = str(title) or "?",
        subtitle = subtitle,
        cover = pic,
    })
end

-- A search result -> Book | Link | nil (what cannot be shown here: audio, comics, shelves…).
local function item(found)
    if type(found) ~= "table" then
        return nil
    end
    local t = found.__typename
    if t == "TextBook" then
        return text_book(found)
    end
    if t == "Person" then
        -- Translators and narrators come too, and authors with nothing left to read.
        local works = tonumber(found.worksCount) or 0
        if not has(found.roles, "AUTHOR") or works < 1 then
            return nil
        end
        local pic = cover(found.avatar)
        -- A shared drawing for those without a portrait: a letter says more.
        if pic and found.avatar.url:find("/default", 1, true) then
            pic = nil
        end
        local works_text = Catalog.count(
            works,
            "произведение",
            "произведения",
            "произведений"
        )
        return link("author", found.uuid, found.name, "Автор · " .. works_text, pic)
    end
    if t == "Series" then
        local total = type(found.items) == "table" and tonumber(found.items.total) or nil
        local sub = total
                and ("Серия · " .. Catalog.count(total, "книга", "книги", "книг"))
            or "Серия"
        return link("series", found.uuid, found.name, sub, cover(found.cover))
    end
    if t == "TextSerial" then
        local b = type(found.book) == "table" and found.book or {}
        local total = type(found.episodes) == "table" and tonumber(found.episodes.total) or nil
        local sub = total
                and ("Сериал · " .. Catalog.count(
                    total,
                    "эпизод",
                    "эпизода",
                    "эпизодов"
                ))
            or "Сериал"
        return link("serial", b.uuid, b.name, sub, cover(b.cover))
    end
    return nil
end

-- deps: client (providers/yandex/client.lua).
function YCatalog.new(deps)
    local client = deps.client
    local c = {}

    -- cursor: { at = Yandex's cursor, seen = { [ref] = true } } from the page before. Yandex has
    -- no total. The end: an empty or repeated cursor, or a page with nothing new.
    function c:search(query, _, cursor)
        local at = type(cursor) == "table" and cursor.at or ""
        local seen = type(cursor) == "table" and cursor.seen or {}
        local data, err = client:graphql(Graphql.search(query, at))
        if not data then
            return nil, err
        end
        local s = type(data.search) == "table" and data.search or {}
        local items = {}
        for _, found in ipairs(type(s.page) == "table" and s.page or {}) do
            local x = item(found)
            if x and not seen[x.ref] then
                seen[x.ref] = true
                items[#items + 1] = x
            end
        end
        local nxt = str(s.cursor)
        local fresh = #items > 0
        return { items = items, next = (nxt and nxt ~= at and fresh) and { at = nxt, seen = seen } or nil }
    end

    local feed -- the feed's uuid, asked once

    -- A section's books: text books only, each once.
    local function section_books(list)
        local books, seen = {}, {}
        for _, found in ipairs(list) do
            local b = type(found) == "table" and found.__typename == "TextBook" and text_book(found)
            if b and not seen[b.id] then
                seen[b.id] = true
                books[#books + 1] = b
            end
        end
        return books
    end

    -- The way on to a section's next items: the same showcase page asked again with the
    -- section's own cursor (Yandex then pages every section of it; checked live 2026-12-01).
    local function onward(sec, feed_uuid, page)
        local at = type(sec.items) == "table" and str(sec.items.cursor) or nil
        return at and { feed = feed_uuid, page = page, at = at } or nil
    end

    -- items: the page's sections; page: the showcase's items cursor this page was asked with.
    local function sections(items, feed_uuid, page)
        local out = {}
        for _, sec in ipairs(type(items) == "table" and items or {}) do
            local list = type(sec) == "table" and type(sec.items) == "table" and sec.items.page
            -- A featured section's name is an internal one, and it holds advertised picks.
            if
                type(list) == "table"
                and str(sec.name)
                and str(sec.uuid)
                and sec.__typename ~= "FeaturedSection"
            then
                local books = section_books(list)
                if #books >= FEWEST_BOOKS then
                    out[#out + 1] = {
                        id = sec.uuid,
                        title = sec.name,
                        items = books,
                        next = onward(sec, feed_uuid, page),
                    }
                end
            end
        end
        return out
    end

    -- cursor: { feed, at } from the page before. A call reads pages until one has something to
    -- show, at most EMPTY_PAGES of them.
    function c:showcase(cursor)
        local at = type(cursor) == "table" and cursor.at or ""
        if type(cursor) == "table" and cursor.feed then
            feed = cursor.feed
        end
        if not feed then
            local root = client:graphql(Graphql.root_showcases())
            local children = type(root) == "table"
                and type(root.rootShowcases) == "table"
                and root.rootShowcases.children
            local first = type(children) == "table" and children[1]
            feed = type(first) == "table" and str(first.uuid) or ROOT
        end
        for _ = 1, EMPTY_PAGES do
            local data, err = client:graphql(Graphql.showcase(feed, at))
            if not data then
                return nil, err
            end
            local sc = type(data.showcase) == "table" and data.showcase or {}
            local items = type(sc.items) == "table" and sc.items or {}
            local found = sections(items.page, feed, at)
            local nxt = str(items.cursor)
            if nxt == at then
                nxt = nil
            end
            if #found > 0 or not nxt then
                return { sections = found, next = nxt and { feed = feed, at = nxt } or nil }
            end
            at = nxt
        end
        return { sections = {} }
    end

    -- A section's next items. cursor: { feed, page, at } from its section (or from here).
    function c:section(id, cursor)
        if type(cursor) ~= "table" or not cursor.at then
            return nil, Err.new("invalid", "yandex: a section pages on from the showcase")
        end
        local data, err = client:graphql(Graphql.showcase(cursor.feed or ROOT, cursor.page or "", cursor.at))
        if not data then
            return nil, err
        end
        local sc = type(data.showcase) == "table" and data.showcase or {}
        local page = type(sc.items) == "table" and type(sc.items.page) == "table" and sc.items.page or {}
        for _, sec in ipairs(page) do
            if type(sec) == "table" and sec.uuid == id then
                local list = type(sec.items) == "table" and type(sec.items.page) == "table" and sec.items.page
                    or {}
                local nxt = onward(sec, cursor.feed, cursor.page)
                if nxt and nxt.at == cursor.at then
                    nxt = nil
                end
                return { items = section_books(list), next = nxt }
            end
        end
        return { items = {} }
    end

    -- A REST list page: page numbers from 1; a full page has a next one. query: what goes
    -- before page and per_page.
    local function rest_page(path, query, field, page, keep)
        page = tonumber(page) or 1
        local q = {}
        for i, kv in ipairs(query) do
            q[i] = kv
        end
        q[#q + 1] = { "page", page }
        q[#q + 1] = { "per_page", PER_PAGE }
        local data, err = client:get(path, q)
        if not data then
            return nil, err
        end
        local list = type(data[field]) == "table" and data[field] or {}
        local items = {}
        for _, x in ipairs(list) do
            local b = keep(x)
            if b then
                items[#items + 1] = b
            end
        end
        return { items = items, next = #list >= PER_PAGE and page + 1 or nil }
    end

    function c:author_books(id, cursor)
        return rest_page("/authors/" .. id .. "/books", { { "role", "author" } }, "books", cursor, function(b)
            return (Cards.rest_book(b))
        end)
    end

    -- A series lists a book's audio version as a part of its own at the same place: only books.
    function c:series_books(id, cursor)
        return rest_page("/series/" .. id .. "/parts", {}, "parts", cursor, function(part)
            if type(part) == "table" and part.resource_type == "book" then
                return (Cards.rest_book(part.resource))
            end
        end)
    end

    function c:book(id)
        local data, err = client:get("/books/" .. id)
        if not data then
            return nil, err
        end
        local b = type(data.book) == "table" and data.book or nil
        local book, berr = Cards.rest_book(b)
        if not book then
            return nil, berr or Err.new("server", "yandex: no book")
        end
        local authors = {}
        for _, a in ipairs(type(b.authors_objects) == "table" and b.authors_objects or {}) do
            if type(a) == "table" and str(a.uuid) and str(a.name) then
                authors[#authors + 1] = { id = a.uuid, name = a.name }
            end
        end
        local s = type(b.series_list) == "table" and b.series_list[1] or nil
        local series
        if type(s) == "table" and str(s.uuid) and str(s.title) then
            series = { id = s.uuid, title = s.title }
        end
        return {
            book = book,
            annotation = Catalog.plain(b.annotation),
            authors = authors,
            series = series,
            readable = b.can_be_read ~= false,
            card = book.extra.card,
        }
    end

    local function add_card(id)
        return client:form("POST", "/profile/library_cards", {
            { "book_uuid", id },
            { "lc[state]", "pending" },
            { "lc[progress]", 0 },
            { "lc[public]", "true" },
            { "lc[is_in_child_library]", "false" },
        })
    end

    -- «Читать»: the library on the device may lag the phone, so Yandex is asked first: its card
    -- if it has one, a new one ("pending"; reading from its first position) if not. A book that
    -- cannot be read is not added: it would only sit in the library.
    function c:take(id)
        local d, err = c:book(id)
        if not d then
            return nil, err
        end
        if not d.readable then
            return nil, Err.new("denied", "yandex: the book cannot be read")
        end
        local data
        if d.card then
            data, err = client:get("/profile/library_cards/" .. d.card)
        else
            data, err = add_card(id)
        end
        if not data then
            return nil, err
        end
        local book, berr = Cards.to_book(data.library_card)
        if not book then
            return nil, berr or Err.new("server", "yandex: no card")
        end
        return book
    end

    -- «Хочу прочитать»: a card in the "pending" state. A book Yandex has a card for already is
    -- left as it is: a second POST could reset its state and progress.
    function c:want(id)
        local d, derr = c:book(id)
        if not d then
            return nil, derr
        end
        if d.card then
            return true
        end
        local data, err = add_card(id)
        if not data then
            return nil, err
        end
        return true
    end

    return c
end

return YCatalog
