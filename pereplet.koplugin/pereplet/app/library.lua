-- The library of every connected service as one list of Books. What it last got is kept in
-- library.json, so the books are there at once after a start, with or without network. A
-- refresh runs one job per service; screens hear "library_changed" and read again.
--
-- A book opened from search or a showcase is added here at once (add): the service may not list
-- it until a position reaches it, and only the library's books have their positions sent. It is
-- kept under "added" until the service lists it itself.
--
-- Events: library_changed(provider_id), signed_out(provider_id) (the session ended by itself),
-- library_failed(provider_id, err) (no network, the service is down).
local Shelves = require("pereplet.core.shelves")

local Library = {}
Library.__index = Library

local FILE = "library.json"
local EVERY = 5 * 60 -- seconds between automatic refreshes
local MAX_PAGES = 100
local TIMEOUT = 120 -- seconds without news from the job

-- deps: app (providers, jobs, store, events, clock).
function Library.new(deps)
    local self = setmetatable({
        app = deps.app,
        by_provider = {}, -- id -> { books = {Book}, at = time }
        running = 0,
        last_ok = nil,
        errors = {},
        generation = {}, -- id -> n, bumped by a sign-out: older results are dropped
    }, Library)
    self:load()
    local refresh = function()
        self:refresh()
    end
    self.tokens = {}
    for _, name in ipairs({ "started", "network", "resume" }) do
        self.tokens[#self.tokens + 1] = self.app.events:on(name, refresh)
    end
    return self
end

-- Stops listening to the app's events (a library replaced by another).
function Library:close()
    for _, token in ipairs(self.tokens) do
        self.app.events:off(token)
    end
    self.tokens = {}
end

-- The shape of library.json; a file of another format is not read (0.2.0 wrote format 1
-- without saying so).
local FORMAT = 1

local function is_book(b, provider_id)
    return type(b) == "table"
        and b.provider == provider_id
        and type(b.id) == "string"
        and type(b.title) == "string"
        and b.ref == provider_id .. ":" .. b.id
end

function Library:load()
    local t = self.app.store:read(FILE)
    if type(t) ~= "table" or (t.format or 1) ~= FORMAT or type(t.providers) ~= "table" then
        return
    end
    for id, entry in pairs(t.providers) do
        if type(entry) == "table" and type(entry.books) == "table" then
            local books = {}
            for _, b in ipairs(entry.books) do
                if is_book(b, id) then
                    books[#books + 1] = b
                end
            end
            local added = {}
            for _, b in ipairs(type(entry.added) == "table" and entry.added or {}) do
                if is_book(b, id) then
                    added[#added + 1] = b
                end
            end
            self.by_provider[id] = { books = books, at = entry.at, added = added }
        end
    end
end

function Library:save()
    self.app.store:write(FILE, { format = FORMAT, providers = self.by_provider })
end

-- A service shows its books while signed in, and after its session ended by itself (until
-- the person signs out or in again). Never signed in, or signed out: nothing of it.
local function visible(p)
    return p.account():state() ~= "signed_out"
end

local function refs(books)
    local set = {}
    for _, b in ipairs(books or {}) do
        set[b.ref] = true
    end
    return set
end

function Library:books()
    local out = {}
    for _, p in ipairs(self.app.providers:all()) do
        local entry = self.by_provider[p.id]
        if entry and visible(p) then
            for _, b in ipairs(entry.books) do
                out[#out + 1] = b
            end
            for _, b in ipairs(entry.added or {}) do
                out[#out + 1] = b
            end
        end
    end
    return out
end

-- A book of the library by its ref, or nil.
function Library:find(ref)
    for _, b in ipairs(self:books()) do
        if b.ref == ref then
            return b
        end
    end
    return nil
end

-- A book from search or a showcase, there to be read: in the library at once.
function Library:add(book)
    local entry = self.by_provider[book.provider] or { books = {} }
    entry.added = entry.added or {}
    local have = refs(entry.books)
    for ref in pairs(refs(entry.added)) do
        have[ref] = true
    end
    if have[book.ref] then
        return
    end
    entry.added[#entry.added + 1] = book
    self.by_provider[book.provider] = entry
    self:save()
    self.app.events:emit("library_changed", book.provider)
end

function Library:shelves()
    return Shelves.of(self:books())
end

function Library:last_error(provider_id)
    return self.errors[provider_id]
end

function Library:refreshing()
    return self.running > 0
end

-- Inside the job: every page of one service. report(n) is the job's progress: while pages keep
-- coming, the job's timeout keeps counting from the last one.
local function fetch(p, report)
    local items, cursor, pages = {}, nil, 0
    repeat
        local res, err = p.library(cursor, report)
        if not res then
            return nil, err
        end
        for _, b in ipairs(res.items or {}) do
            items[#items + 1] = b
        end
        cursor, pages = res.next, pages + 1
    until cursor == nil or pages >= MAX_PAGES
    return { items = items }
end

function Library:done(p, generation, res, err)
    self.running = self.running - 1
    self:apply(p, generation, res, err)
    if self.running == 0 and self.force_after then
        self.force_after = nil
        self:refresh({ force = true })
    end
end

function Library:apply(p, generation, res, err)
    if generation ~= (self.generation[p.id] or 0) then
        return -- started before a sign-out: what it brings is no longer wanted
    end
    local events = self.app.events
    if res then
        self.errors[p.id] = nil
        self.last_ok = self.app.clock:now()
        local listed = refs(res.items)
        local added = {}
        for _, b in ipairs((self.by_provider[p.id] or {}).added or {}) do
            if not listed[b.ref] then
                added[#added + 1] = b
            end
        end
        self.by_provider[p.id] = { books = res.items or {}, at = os.time(), added = added }
        self:save()
        events:emit("library_changed", p.id)
    elseif err and err.kind == "auth" then
        self.errors[p.id] = err
        events:emit("signed_out", p.id)
    else
        self.errors[p.id] = err
        events:emit("library_failed", p.id, err)
    end
end

-- opts.force: by hand, or right after signing in; otherwise at most every five minutes
-- after the last refresh that worked.
function Library:refresh(opts)
    local force = opts and opts.force
    if self.running > 0 then
        -- One more round after this one: what was asked for may be news the running one misses.
        self.force_after = self.force_after or force
        return
    end
    if not force and self.last_ok and self.app.clock:now() - self.last_ok < EVERY then
        return
    end
    for _, p in ipairs(self.app.providers:connected()) do
        self.running = self.running + 1
        local generation = self.generation[p.id] or 0
        self.app.jobs:submit({
            name = "library." .. p.id,
            timeout = TIMEOUT,
            fn = function(_, report)
                return fetch(p, report)
            end,
            on_done = function(res, err)
                self:done(p, generation, res, err)
            end,
        })
    end
end

-- Signing out by hand: the service's books leave the device's library too.
function Library:sign_out(provider_id)
    self.generation[provider_id] = (self.generation[provider_id] or 0) + 1
    local p = self.app.providers:get(provider_id)
    if p then
        p.account():sign_out()
    end
    self.by_provider[provider_id] = nil
    self.errors[provider_id] = nil
    self:save()
    self.app.events:emit("library_changed", provider_id)
end

return Library
