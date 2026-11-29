-- Where one reads a Yandex book. The shared position (the one other devices open at) moves only
-- by ProgressUpdated; the library card keeps the percent and the reading state, and its cfi
-- field is ignored when written. So a push is two writes, as the phone makes them: GraphQL,
-- then the card. Network work: call inside a job.
--
-- ctx (what the app knows of the book): extra.card (the card's uuid), state.document (the
-- book's document uuid, from its description), finished (the book is on «Прочитано»: its state
-- is not touched).
local Cfi = require("pereplet.core.epub.cfi")
local Err = require("pereplet.core.err")
local Graphql = require("pereplet.providers.yandex.graphql")
local Url = require("pereplet.core.url")

local Positions = {}
Positions.__index = Positions

function Positions.new(deps)
    return setmetatable({ client = deps.client }, Positions)
end

local function card_of(ctx)
    local card = ctx and type(ctx.extra) == "table" and ctx.extra.card
    return type(card) == "string" and card or nil
end

-- -> { start (a point, nil when the card has none), cfi (as on the card), percent, accessed_at }
function Positions:pull(_, ctx)
    local card = card_of(ctx)
    if not card then
        return nil, Err.new("invalid", "no library card")
    end
    local data, err = self.client:get("/profile/library_cards/" .. Url.encode(card))
    if not data then
        return nil, err
    end
    local c = data.library_card
    if type(c) ~= "table" then
        return nil, Err.new("server", "library_card: no card")
    end
    local cfi = type(c.cfi) == "string" and c.cfi or nil
    return {
        start = Cfi.start(cfi),
        cfi = cfi,
        percent = type(c.progress) == "number" and c.progress or nil,
        accessed_at = type(c.accessed_at) == "number" and c.accessed_at or nil,
    }
end

-- pos: cfi = { start, end_ } (points), percent, read_at, session, timespent_ms.
function Positions:push(id, pos, ctx)
    local card = card_of(ctx)
    local document = ctx and type(ctx.state) == "table" and ctx.state.document
    if not card or type(document) ~= "string" then
        return nil, Err.new("invalid", "no library card or document")
    end
    local start = type(pos.cfi) == "table" and Cfi.parse(pos.cfi.start)
    if not start then
        return nil, Err.new("invalid", "no position")
    end
    local ok, err = self.client:graphql(Graphql.progress({
        cfi = pos.cfi,
        document = document,
        book = id,
        read_at = pos.read_at or os.time(),
        session = pos.session,
        timespent_ms = math.max(1000, pos.timespent_ms or 0),
    }))
    if not ok then
        return nil, err
    end
    local fields = {
        { "lc[progress]", tostring(math.floor(pos.percent or 0)) },
        { "lc[cfi]", Cfi.range(start.spine, start.start, start.start) },
    }
    -- A finished book stays finished: reading it again here does not make it «Читаю».
    if not ctx.finished then
        fields[#fields + 1] = { "lc[state]", "reading" }
    end
    ok, err = self.client:form("PUT", "/profile/library_cards/" .. Url.encode(card), fields)
    if not ok then
        return nil, err
    end
    return true
end

return Positions
