-- The reading position on its way to the service. A position is written to the outbox the
-- moment it is taken, so a flat battery, sleep or no Wi-Fi lose nothing; it goes in a job a
-- minute after a page turn, at sleep, when a book closes, when the network comes back and when
-- the library refreshes, and after a restart.
--
-- Before a position goes, the service's one is read: if someone else moved it since we last
-- agreed (core/position_choice.lua), ours does not overwrite it. It waits marked as a conflict
-- until the reader asks «Перейти туда?» and the answer comes (agree). What we send is noted as
-- sent before the request: an answer lost on the way must not make our own position look new.
--
-- Files (under the app's store, one writer: this object on the UI loop):
--   outbox/index.json                 { refs = {…} } with a position waiting
--   outbox/<provider>/<id>.json       { ref, start, end_, percent, read_at, session, timespent_ms, seq,
--                                       conflict } (v0.6 wrote the points as cfi = { start, end_ })
--   outbox/<provider>/<id>.state.json { last_seen = start, sent = { starts } }
-- Events: position_sent(ref), position_conflict(ref).
--
-- A point is the service's own form of a place: an EPUB CFI for Yandex, an FB3 path for LitRes.
-- A book the service no longer gives (access "unavailable") is not talked about at all: its
-- position waits here until the book is back.
local Book = require("pereplet.core.book")
local Choice = require("pereplet.core.position_choice")
local Random = require("pereplet.infra.random")

local Sync = {}
Sync.__index = Sync

local DELAY = 60 -- seconds after a page turn
local MIN_STEP, MAX_STEP = 1, 300 -- seconds one update may add to the time read
local TIMEOUT = 60

-- deps: app (providers, jobs, events, clock, scheduler, library, books), store, delay (seconds
-- after a page turn, a minute by default), uuid (tests).
function Sync.new(deps)
    local self = setmetatable({
        app = deps.app,
        store = deps.store,
        uuid = deps.uuid or Random.uuid4,
        delay = deps.delay or DELAY,
        sessions = {}, -- ref -> { id, last = time }
        sending = {}, -- ref -> true while a job runs
        again = {},
    }, Sync)
    self.tick = function()
        self.timer = nil
        self:send_all()
    end
    local send_all = function()
        self:send_all()
    end
    self.tokens = {}
    for _, name in ipairs({ "started", "network", "resume", "suspend", "library_changed" }) do
        self.tokens[#self.tokens + 1] = self.app.events:on(name, send_all)
    end
    return self
end

function Sync:close()
    for _, token in ipairs(self.tokens) do
        self.app.events:off(token)
    end
    self.tokens = {}
    if self.timer then
        self.app.scheduler:unschedule(self.timer)
        self.timer = nil
    end
end

local function safe(s)
    return (tostring(s):gsub("[^%w%-_]", "_"))
end

local function name(ref, suffix)
    local provider, id = Book.parse_ref(ref)
    return "outbox/" .. safe(provider) .. "/" .. safe(id) .. suffix
end

function Sync:read(rel)
    local v = self.store:read(rel)
    return type(v) == "table" and v or nil
end

function Sync:index()
    local t = self:read("outbox/index.json")
    return t and type(t.refs) == "table" and t.refs or {}
end

function Sync:set_index(ref, present)
    local refs, out, had = self:index(), {}, false
    for _, r in ipairs(refs) do
        if r == ref then
            had = true
            if present then
                out[#out + 1] = r
            end
        else
            out[#out + 1] = r
        end
    end
    if present and not had then
        out[#out + 1] = ref
    end
    if had ~= present then
        self.store:write("outbox/index.json", { refs = out })
    end
end

-- The position waiting to go, or nil.
function Sync:pending(ref)
    local entry = self:read(name(ref, ".json"))
    if entry and not entry.start and type(entry.cfi) == "table" then
        entry.start, entry.end_, entry.cfi = entry.cfi.start, entry.cfi.end_, nil
    end
    return entry
end

-- What this device last agreed on with the service: { last_seen, sent }.
function Sync:state(ref)
    local s = self:read(name(ref, ".state.json")) or {}
    s.sent = type(s.sent) == "table" and s.sent or {}
    return s
end

function Sync:set_state(ref, s)
    self.store:write(name(ref, ".state.json"), { last_seen = s.last_seen, sent = s.sent })
end

-- A book opened: a new reading session (the service counts them).
function Sync:begin(ref)
    local s = { id = self.uuid(), last = self.app.clock:now() }
    self.sessions[ref] = s
    return s.id
end

-- position: { start, end_, percent } (points). Written at once; sent a minute later.
function Sync:put(ref, position)
    if not (position and position.start) then
        return
    end
    local now = self.app.clock:now()
    local session = self.sessions[ref]
    if not session then
        session = { id = self.uuid() }
        self.sessions[ref] = session
    end
    local step = MIN_STEP
    if session.last then
        step = math.max(MIN_STEP, math.min(MAX_STEP, now - session.last))
    end
    session.last = now
    local old = self:pending(ref) or {}
    local entry = {
        ref = ref,
        start = position.start,
        end_ = position.end_ or position.start,
        percent = position.percent,
        read_at = now,
        session = session.id,
        timespent_ms = (old.timespent_ms or 0) + step * 1000,
        seq = (old.seq or 0) + 1,
        conflict = old.conflict,
    }
    self.store:write(name(ref, ".json"), entry)
    self:set_index(ref, true)
    if not self.timer then
        self.timer = self.tick
        self.app.scheduler:schedule_in(self.delay, self.tick)
    end
end

-- The book's file changed (a new edition): the position waiting to go was taken in the old one;
-- it goes as the new points at the same place (the caller finds them by its percent).
-- -> true if there was one.
function Sync:rebase(ref, point)
    local entry = self:pending(ref)
    if not (entry and point and point.start) then
        return false
    end
    entry.start, entry.end_ = point.start, point.end_ or point.start
    entry.seq = (entry.seq or 0) + 1
    self.store:write(name(ref, ".json"), entry)
    return true
end

function Sync:drop(ref)
    self.store:remove(name(ref, ".json"))
    self:set_index(ref, false)
end

-- What the app knows of the book, for the service: its Book's extra, its description's state;
-- available: false when the service no longer gives the book (then nothing goes either way).
function Sync:context(ref)
    local book
    for _, b in ipairs(self.app.library and self.app.library:books() or {}) do
        if b.ref == ref then
            book = b
            break
        end
    end
    local meta = self.app.books and self.app.books:meta(ref)
    return {
        extra = book and book.extra,
        state = meta and meta.state,
        finished = book ~= nil and book.shelf_state == "finished",
        available = not (book and book.access == "unavailable"),
    },
        book ~= nil
end

local function connected(app, provider_id)
    local p = app.providers:get(provider_id)
    if p and p.account():state() == "signed_in" then
        return p
    end
    return nil
end

function Sync:send_all()
    for _, ref in ipairs(self:index()) do
        self:send(ref)
    end
end

function Sync:send(ref)
    if self.sending[ref] then
        self.again[ref] = true
        return
    end
    local entry = self:pending(ref)
    if not entry or entry.conflict then
        if not entry then
            self:set_index(ref, false)
        end
        return
    end
    local provider_id, id = Book.parse_ref(ref)
    local p = connected(self.app, provider_id)
    local ctx, known = self:context(ref)
    if not p or not known or not ctx.available then
        return
    end
    local state = self:state(ref)
    -- Noted before the request: if the answer is lost, our own position coming back is no news.
    state.sent = Choice.remember_sent(state.sent, entry.start)
    self:set_state(ref, state)
    self.sending[ref] = true
    local position = {
        start = entry.start,
        end_ = entry.end_,
        percent = entry.percent,
        read_at = entry.read_at,
        session = entry.session,
        timespent_ms = entry.timespent_ms,
    }
    self.app.jobs:submit({
        name = "position.send." .. ref,
        timeout = TIMEOUT,
        fn = function()
            local server, err = p.pull_position(id, ctx)
            if not server then
                return nil, err
            end
            if Choice.is_news(server.start, state.last_seen, state.sent) then
                return { conflict = true, start = server.start }
            end
            local ok, perr = p.push_position(id, position, ctx)
            if not ok then
                return nil, perr
            end
            return { sent = true }
        end,
        on_done = function(res)
            self.sending[ref] = nil
            self:sent(ref, entry, res)
            if self.again[ref] then
                self.again[ref] = nil
                if res and res.sent then
                    self:send(ref)
                end
            end
        end,
    })
end

function Sync:sent(ref, entry, res)
    if not res then
        return
    end
    local now = self:pending(ref)
    if res.conflict then
        if now then
            now.conflict = true
            self.store:write(name(ref, ".json"), now)
        end
        self.app.events:emit("position_conflict", ref)
        return
    end
    local state = self:state(ref)
    state.last_seen = entry.start
    self:set_state(ref, state)
    if now and now.seq == entry.seq then
        self:drop(ref)
    elseif now then
        -- A newer position was put while this one was on its way: keep it, with only the
        -- reading time not sent yet.
        now.timespent_ms = math.max(MIN_STEP * 1000, (now.timespent_ms or 0) - (entry.timespent_ms or 0))
        self.store:write(name(ref, ".json"), now)
    end
    self.app.events:emit("position_sent", ref)
end

-- The service's position for the book, in a job: cb(server) or cb(nil, Err).
function Sync:pull(ref, cb)
    local provider_id, id = Book.parse_ref(ref)
    local p = connected(self.app, provider_id)
    local ctx, known = self:context(ref)
    if not p or not known or not ctx.available then
        return
    end
    self.app.jobs:submit({
        name = "position.pull." .. ref,
        timeout = TIMEOUT,
        fn = function()
            return p.pull_position(id, ctx)
        end,
        on_done = cb,
    })
end

-- What to do with the service's position: "go" | "ask" | "stay" (core/position_choice.lua).
function Sync:choice(ref, server_start, has_local, pages_apart)
    local s = self:state(ref)
    return Choice.decide({
        server_start = server_start,
        last_seen = s.last_seen,
        sent = s.sent,
        has_local = has_local,
        pages_apart = pages_apart,
    })
end

-- The service's position `start` is agreed on: the reader went there ("go") or stayed ("stay").
-- Going drops ours; staying sends ours now.
function Sync:agree(ref, start, answer)
    local state = self:state(ref)
    state.last_seen = start
    self:set_state(ref, state)
    local entry = self:pending(ref)
    if answer == "go" then
        if entry then
            self:drop(ref)
        end
        return
    end
    if entry and entry.conflict then
        entry.conflict = nil
        self.store:write(name(ref, ".json"), entry)
    end
    self:send(ref)
end

return Sync
