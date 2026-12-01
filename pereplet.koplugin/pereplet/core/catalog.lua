-- What a search or a showcase gives besides books: a link to an author, a series or a serial,
-- which opens a list of its own (or, for a serial, not yet). A Book (core/book) stands for a
-- book; a Link for the rest, and screens tell them apart with Catalog.is_link.
local Err = require("pereplet.core.err")

local Catalog = {}

local KINDS = { author = true, series = true, serial = true }

-- f: kind, provider, id, title, subtitle («Автор · 14 произведений»), cover = { url } | nil.
-- -> Link | nil, Err
function Catalog.link(f)
    if type(f) ~= "table" then
        return nil, Err.new("invalid", "link: not a table")
    end
    if not KINDS[f.kind] then
        return nil, Err.new("invalid", "link kind " .. tostring(f.kind))
    end
    for _, k in ipairs({ "provider", "id", "title" }) do
        if type(f[k]) ~= "string" or f[k] == "" then
            return nil, Err.new("invalid", "link without " .. k)
        end
    end
    return {
        link = true, -- the mark: a plain field, so a link kept as JSON stays a link
        kind = f.kind,
        provider = f.provider,
        id = f.id,
        title = f.title,
        subtitle = f.subtitle,
        cover = f.cover,
        ref = f.provider .. ":" .. f.kind .. ":" .. f.id,
    }
end

function Catalog.is_link(x)
    return type(x) == "table" and x.link == true
end

local NAMED = {
    amp = "&",
    lt = "<",
    gt = ">",
    quot = '"',
    apos = "'",
    nbsp = "\194\160",
    laquo = "«",
    raquo = "»",
    mdash = "—",
    ndash = "–",
    hellip = "…",
    bdquo = "„",
    ldquo = "“",
    rdquo = "”",
}

local function utf8(n)
    if n < 0x80 then
        return string.char(n)
    elseif n < 0x800 then
        return string.char(0xC0 + math.floor(n / 0x40), 0x80 + n % 0x40)
    elseif n < 0x10000 then
        return string.char(0xE0 + math.floor(n / 0x1000), 0x80 + math.floor(n / 0x40) % 0x40, 0x80 + n % 0x40)
    end
    return string.char(
        0xF0 + math.floor(n / 0x40000),
        0x80 + math.floor(n / 0x1000) % 0x40,
        0x80 + math.floor(n / 0x40) % 0x40,
        0x80 + n % 0x40
    )
end

local function entity(name)
    local hex = name:match("^#[xX](%x+)$")
    if hex then
        return utf8(tonumber(hex, 16))
    end
    local dec = name:match("^#(%d+)$")
    if dec then
        return utf8(tonumber(dec))
    end
    return NAMED[name]
end

-- A service's annotation as text. HTML (LitRes): paragraphs apart by a blank line, a br a line
-- break, tags gone, entities letters. Plain text (Yandex): its lines kept, runs of spaces one.
-- nil when nothing is left.
function Catalog.plain(html)
    if type(html) ~= "string" then
        return nil
    end
    local s
    if html:find("<", 1, true) then
        s = html:gsub("%s+", " ") -- HTML: its tags make the lines
    else
        s = html:gsub("\r\n?", "\n"):gsub("[ \t]+", " ") -- plain text: its own lines stay
    end
    s = s:gsub("<[bB][rR]%s*/?>", "\n")
    s = s:gsub("</?[pP][^>]*>", "\n\n")
    s = s:gsub("<[^>]*>", "")
    s = s:gsub("&(#?%w+);", function(name)
        return entity(name)
    end)
    s = s:gsub(" *\n *", "\n"):gsub("\n\n\n+", "\n\n")
    s = s:match("^%s*(.-)%s*$")
    return s ~= "" and s or nil
end

-- 1 книга, 3 книги, 5 книг.
function Catalog.count(n, one, few, many)
    local d10, d100 = n % 10, n % 100
    local word = many
    if d10 == 1 and d100 ~= 11 then
        word = one
    elseif d10 >= 2 and d10 <= 4 and (d100 < 12 or d100 > 14) then
        word = few
    end
    return n .. " " .. word
end

return Catalog
