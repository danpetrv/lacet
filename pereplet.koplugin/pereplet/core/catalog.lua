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

return Catalog
