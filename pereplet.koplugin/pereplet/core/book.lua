-- The book as every screen sees it, whichever service it comes from. A provider turns its
-- own answers into these; screens never look at a service's raw data.
local Err = require("pereplet.core.err")

local Book = {}

local KINDS = { book = true, serial = true, comic = true }
local ACCESS = { subscription = true, owned = true, purchase_only = true, free = true, unavailable = true }
local SHELF = { reading = true, want = true, finished = true }

-- "provider:id" is the one key for a book everywhere: files, caches, settings.
function Book.ref(provider, id)
    return provider .. ":" .. id
end

function Book.parse_ref(ref)
    if type(ref) ~= "string" then
        return nil
    end
    local provider, id = ref:match("^([^:]+):(.+)$")
    if not provider then
        return nil
    end
    return provider, id
end

local function invalid(what)
    return nil, Err.new("invalid", what)
end

function Book.new(f)
    for _, k in ipairs({ "provider", "id", "title" }) do
        if type(f[k]) ~= "string" or f[k] == "" then
            return invalid("book without " .. k)
        end
    end
    if f.provider:find(":", 1, true) then
        return invalid("provider with a colon: " .. f.provider)
    end
    local kind = f.kind or "book"
    if not KINDS[kind] then
        return invalid("book kind " .. tostring(kind))
    end
    if f.access ~= nil and not ACCESS[f.access] then
        return invalid("book access " .. tostring(f.access))
    end
    if f.shelf_state ~= nil and not SHELF[f.shelf_state] then
        return invalid("book shelf_state " .. tostring(f.shelf_state))
    end
    if f.read_at ~= nil and type(f.read_at) ~= "number" then
        return invalid("book read_at " .. tostring(f.read_at))
    end
    return {
        ref = Book.ref(f.provider, f.id),
        provider = f.provider,
        id = f.id,
        title = f.title,
        authors = f.authors or {},
        cover = f.cover,
        kind = kind,
        access = f.access,
        shelf_state = f.shelf_state,
        progress = f.progress,
        in_library = f.in_library == true,
        read_at = f.read_at, -- unix time it was last opened, anywhere
        downloaded = f.downloaded == true, -- its file is on the device
        series = f.series,
        extra = f.extra or {},
    }
end

return Book
