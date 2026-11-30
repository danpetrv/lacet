-- «Перейти туда?»: what to do with the position the service has for a book.
--
-- The service's position is news when someone else moved it: it is neither the one this device
-- last agreed on (sent or accepted) nor one of those it sent since (an answer may be lost, and
-- our own position coming back is no reason to ask). News far from where the reader is (more
-- than a page, either way) is a question; a book with no place here yet just goes there.
-- Positions are compared by their start: an EPUB CFI (core/epub/cfi.lua) or a LitRes FB3 path
-- (core/fb3/path.lua), which is a point already.
local Cfi = require("pereplet.core.epub.cfi")
local Fb3Path = require("pereplet.core.fb3.path")

local Choice = {}

local KEEP = 20

local function start_of(s)
    return Cfi.start(s) or (Fb3Path.parse(s) and s) or nil
end

local function same_place(a, b)
    local x = start_of(a)
    return x ~= nil and x == start_of(b)
end

function Choice.is_news(server_start, last_seen, sent)
    if not start_of(server_start) then
        return false
    end
    if same_place(server_start, last_seen) then
        return false
    end
    for _, s in ipairs(sent or {}) do
        if same_place(server_start, s) then
            return false
        end
    end
    return true
end

-- t: server_start, last_seen, sent (starts), has_local (the book has a place here),
-- pages_apart (between the two). -> "go" (silently) | "ask" | "stay".
function Choice.decide(t)
    if not start_of(t.server_start) then
        return "stay"
    end
    if not t.has_local then
        return "go"
    end
    if not Choice.is_news(t.server_start, t.last_seen, t.sent) then
        return "stay"
    end
    if (t.pages_apart or 0) > 1 then
        return "ask"
    end
    return "stay"
end

-- The starts sent from here, the latest last; a start sent again moves to the end.
function Choice.remember_sent(sent, point)
    local start = start_of(point)
    local out = {}
    for _, s in ipairs(sent or {}) do
        if s ~= start then
            out[#out + 1] = s
        end
    end
    if start then
        out[#out + 1] = start
    end
    while #out > KEEP do
        table.remove(out, 1)
    end
    return out
end

return Choice
