-- A Yandex library card (the book on someone's shelf, with their state and progress) as a
-- Book. The card's own uuid is kept in extra: later steps change the card through it.
local Book = require("pereplet.core.book")
local Err = require("pereplet.core.err")

local Cards = {}

local function authors(b)
    local out = {}
    if type(b.authors_objects) == "table" and #b.authors_objects > 0 then
        for _, a in ipairs(b.authors_objects) do
            if type(a) == "table" and type(a.name) == "string" then
                out[#out + 1] = {
                    name = a.name,
                    ref = type(a.uuid) == "string" and ("yandex:author:" .. a.uuid) or nil,
                }
            end
        end
    elseif type(b.authors) == "string" then
        for name in b.authors:gmatch("[^,]+") do
            name = name:match("^%s*(.-)%s*$")
            if name ~= "" then
                out[#out + 1] = { name = name }
            end
        end
    end
    return out
end

local function shelf_state(card, percent)
    if card.state == "finished" then
        return "finished"
    end
    -- A book begun here may stay "pending" at Yandex: it is being read all the same.
    if card.state == "reading" or (percent or 0) > 0 then
        return "reading"
    end
    return "want"
end

-- Big covers for the sleep screen, the best first. Every cover of the service has its original
-- beside it under the same name: "-large" or "-small" becomes "-original", then "-ipad"; the
-- given ones close the list.
local function full_covers(large, small)
    local list, seen = {}, {}
    local function add(url)
        if type(url) == "string" and not seen[url] then
            seen[url] = true
            list[#list + 1] = url
        end
    end
    local function bigger(url)
        if type(url) ~= "string" then
            return
        end
        local stem, ext = url:match("^(.*)%-large(%.%w+)$")
        if not stem then
            stem, ext = url:match("^(.*)%-small(%.%w+)$")
        end
        if stem then
            add(stem .. "-original" .. ext)
            add(stem .. "-ipad" .. ext)
        end
    end
    bigger(large)
    bigger(small)
    add(large)
    add(small)
    return list
end

local function cover(b)
    local url = type(b.cover) == "table" and (b.cover.large or b.cover.small) or nil
    if type(url) ~= "string" then
        return nil
    end
    return { url = url, full = full_covers(b.cover.large, b.cover.small) }
end

-- Returns Book; nil for an episode of a serial (the serial stands for it); nil, Err for
-- something that is not a card.
function Cards.to_book(card)
    if type(card) ~= "table" or type(card.book) ~= "table" then
        return nil, Err.new("invalid", "a card without a book")
    end
    local b = card.book
    if b.parent_uuid ~= nil then
        return nil
    end
    local percent
    if type(card.progress) == "number" then
        percent = math.max(0, math.min(100, math.floor(card.progress)))
    end
    return Book.new({
        provider = "yandex",
        id = b.uuid,
        title = b.title,
        authors = authors(b),
        cover = cover(b),
        kind = b.source_type == "serial" and "serial" or "book",
        access = "subscription",
        shelf_state = shelf_state(card, percent),
        progress = percent and { percent = percent } or nil,
        read_at = type(card.accessed_at) == "number" and card.accessed_at or nil,
        in_library = true,
        extra = { card = card.uuid },
    })
end

-- A book as the REST API gives it outside a card (/books/{id}, an author's books, a series'
-- parts) -> Book; in the library only if Yandex says it has a card for it.
function Cards.rest_book(b)
    if type(b) ~= "table" or type(b.uuid) ~= "string" then
        return nil, Err.new("invalid", "a book without uuid")
    end
    local card = type(b.library_card_uuid) == "string" and b.library_card_uuid or nil
    return Book.new({
        provider = "yandex",
        id = b.uuid,
        title = b.title,
        authors = authors(b),
        cover = cover(b),
        kind = b.source_type == "serial" and "serial" or "book",
        access = "subscription",
        in_library = card ~= nil,
        extra = { card = card },
    })
end

return Cards
