-- A LitRes list item (an "art": users/me/arts, …/in-progress, …/finished) as a Book. Only text
-- books: audio (art_type 1) and PDF (4) are not for this app.
--
-- How the book is had: bought (my_art_status 1) is always ours; else by the subscription, when
-- LitRes says so for this user; else it is not to be had now, and the reason is told by the
-- subscription: ended, or on while the book left it.
local Book = require("pereplet.core.book")
local Err = require("pereplet.core.err")

local Arts = {}

local CDN = "https://cdn.litres.ru"
local MOSCOW = 3 * 3600 -- LitRes writes Moscow time without a zone; Moscow has no DST

-- Days since 1970-01-01 of a civil date (proleptic Gregorian).
local function days(y, m, d)
    y = m <= 2 and y - 1 or y
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

-- "2026-11-29T09:16:49" (Moscow) -> unix time, or nil.
function Arts.moscow(s)
    if type(s) ~= "string" then
        return nil
    end
    local y, m, d, hh, mm, ss = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)")
    if not y then
        return nil
    end
    local t = days(tonumber(y), tonumber(m), tonumber(d)) * 86400
        + tonumber(hh) * 3600
        + tonumber(mm) * 60
        + tonumber(ss)
    return t - MOSCOW
end

local function authors(a)
    local out = {}
    for _, p in ipairs(type(a.persons) == "table" and a.persons or {}) do
        if type(p) == "table" and p.role == "author" and type(p.full_name) == "string" then
            out[#out + 1] = { name = p.full_name }
        end
    end
    return out
end

local function access(a, active)
    if a.my_art_status == 1 then
        return "owned"
    end
    local status = a.art_subscription_status_for_user
    if status == "active_subscription" then
        return "subscription"
    end
    if active and status ~= "no_subscription" and a.is_available_with_subscription == true then
        return "subscription"
    end
    return "unavailable", active and "left_subscription" or "subscription_ended"
end

-- opts: active (the user's subscription is on), shelf ("reading" | "finished" | "want" | nil:
-- the list it came in), cdn (where covers come from; LitRes's own by default), catalog (it was
-- found, not listed: not in the library, and what is not to be had is "purchase_only").
-- -> Book; nil for what is not a text book; nil, Err for what is not a book at all.
function Arts.to_book(a, opts)
    opts = opts or {}
    if type(a) ~= "table" then
        return nil, Err.new("invalid", "litres: not an art")
    end
    if a.art_type ~= 0 then
        return nil
    end
    if type(a.id) ~= "number" and type(a.id) ~= "string" then
        return nil, Err.new("invalid", "litres: an art without id")
    end
    local id = tostring(a.id)
    local how, reason = access(a, opts.active == true)
    -- Found, or deferred to buy later: what is not to be had now can only be bought.
    if (opts.catalog or opts.shelf == "want") and how == "unavailable" then
        how, reason = "purchase_only", nil
    end
    local extra = {
        release_file_id = a.release_file_id,
        owned = how == "owned" or nil,
        reason = reason,
    }
    local shelf = opts.shelf
    if a.is_finished == true then
        shelf = "finished"
    end
    local percent
    if type(a.read_percent) == "number" then
        percent = math.max(0, math.min(100, math.floor(a.read_percent)))
    end
    local cdn = opts.cdn or CDN
    return Book.new({
        provider = "litres",
        id = id,
        title = a.title,
        authors = authors(a),
        cover = {
            url = cdn .. "/pub/c/cover_415/" .. id .. ".jpg",
            full = { cdn .. "/pub/c/cover/" .. id .. ".jpg" },
        },
        access = how,
        shelf_state = shelf,
        progress = percent and { percent = percent } or nil,
        read_at = Arts.moscow(a.read_at),
        in_library = not opts.catalog,
        extra = extra,
    })
end

return Arts
