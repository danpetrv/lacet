-- Search, showcases and a book's card over every signed-in service. The network work of the
-- providers runs in jobs; screens hear "search_changed" and "showcase_changed" and read again,
-- or get a callback. Only read() and want() write to an account, and only when pressed.
--
-- A showcase is kept on the device (showcase/<provider>.json): without network it is the one
-- shown, marked as not fresh.
local Err = require("pereplet.core.err")

local Catalog = {}
Catalog.__index = Catalog

local TIMEOUT = 60 -- seconds: a page of a catalog, not a book
local EMPTY_PAGES = 3
local MAX_AGE = 6 * 3600 -- seconds a shown showcase stays fresh

local function cache_name(provider_id)
    return "showcase/" .. provider_id .. ".json"
end

-- deps: app (providers, jobs, store, events, library, clock).
function Catalog.new(deps)
    local self = setmetatable({
        app = deps.app,
        found = {},
        generation = 0,
        last_query = nil,
        views = {}, -- provider id -> the showcase shown: { res, info, busy, at, stale }
        jobs_of_search = {},
    }, Catalog)
    local events = self.app.events
    -- The network is back: a showcase that failed is loaded again when next shown.
    events:on("network", function()
        for _, v in pairs(self.views) do
            if v.info and v.info.err then
                v.stale = true
            end
        end
    end)
    -- Signed in or out (maybe as someone else): the showcase of before is not this account's.
    local function forget(id)
        self.views[id] = nil
        local p = id and self.app.providers:get(id)
        if p and p.account():state() == "signed_out" then
            self.app.store:remove(cache_name(id))
        end
    end
    events:on("account_changed", forget)
    events:on("signed_out", forget)
    return self
end

function Catalog:run(name, fn, done)
    return self.app.jobs:submit({
        name = name,
        timeout = TIMEOUT,
        fn = fn,
        on_done = done,
    })
end

-- One job per signed-in service. A search started later wins: what an older one brings is
-- dropped.
function Catalog:search_one(p)
    local generation, query = self.generation, self.last_query
    self.found[p.id] = { busy = true }
    self.jobs_of_search[#self.jobs_of_search + 1] = self:run("catalog.search." .. p.id, function()
        return p.search(query)
    end, function(res, err)
        if generation ~= self.generation then
            return
        end
        if res then
            self.found[p.id] = {
                busy = false,
                items = res.items or {},
                total = res.total,
                others = res.others,
                next = res.next,
            }
        else
            self.found[p.id] = { busy = false, err = err }
        end
        self.app.events:emit("search_changed", p.id)
    end)
end

function Catalog:search(query)
    -- What the search before still has to do is no longer wanted: its jobs go, and what they
    -- bring late is dropped.
    for _, id in ipairs(self.jobs_of_search or {}) do
        self.app.jobs:cancel(id)
    end
    self.jobs_of_search = {}
    self.generation = self.generation + 1
    self.last_query = query
    self.found = {}
    for _, p in ipairs(self.app.providers:connected()) do
        self:search_one(p)
    end
    self.app.events:emit("search_changed")
end

-- A service signed in since the last search is searched too (the screen asks when it is built).
function Catalog:catch_up()
    if not self.last_query then
        return
    end
    for _, p in ipairs(self.app.providers:connected()) do
        if not self.found[p.id] then
            self:search_one(p)
        end
    end
end

-- { [provider_id] = { busy, items, total, others, next, err } } of the last search.
function Catalog:results()
    return self.found
end

function Catalog:query()
    return self.last_query
end

-- One page of a list. source: { provider, kind = "search" | "purchase_only" | "section" |
-- "author" | "series", query | id, items (a section: what the showcase gave) }.
-- cb(res, err), res = { items, next }.
function Catalog:page(source, cursor, cb)
    local p = self.app.providers:get(source.provider)
    local kind = source.kind
    -- A showcase section: its first page is what the showcase gave (source.items, source.next);
    -- the service gives the rest, if it can.
    if kind == "section" and (cursor == nil and source.items or not p or not p.section) then
        local first = cursor == nil and source.items
        return self.app.scheduler:next_tick(function()
            cb({
                items = first and source.items or {},
                next = first and p and p.section and source.next or nil,
            })
        end)
    end
    if not p then
        return self.app.scheduler:next_tick(function()
            cb(nil, Err.new("invalid", "no service " .. tostring(source.provider)))
        end)
    end
    local function one(at)
        if kind == "search" then
            return p.search(source.query, nil, at)
        elseif kind == "purchase_only" then
            return p.search(source.query, "purchase_only", at)
        elseif kind == "section" then
            return p.section(source.id, at)
        elseif kind == "author" then
            return p.author_books(source.id, at)
        elseif kind == "series" then
            return p.series_books(source.id, at)
        end
        return nil, Err.new("invalid", "list kind " .. tostring(kind))
    end
    -- A page with nothing to show (all audio, or nothing bought on it) is passed over in the same
    -- job; EMPTY_PAGES of them in a row end the list: the service is not combed to its end.
    self:run("catalog.page." .. p.id, function()
        local at = cursor
        for _ = 1, EMPTY_PAGES do
            local res, err = one(at)
            if not res then
                return nil, err
            end
            if #(res.items or {}) > 0 or res.next == nil then
                return res
            end
            at = res.next
        end
        return { items = {} }
    end, cb)
end

-- cb(res, info): first with the kept showcase (info.cached = true), if there is one; then with
-- the fresh one (info.cached = false, and "showcase_changed" is said). Without network: the kept
-- one again with info.err, or nil and info.err when nothing is kept.
function Catalog:showcase(provider_id, cb)
    local p = self.app.providers:get(provider_id)
    local kept = self.app.store:read(cache_name(provider_id))
    if type(kept) ~= "table" or type(kept.sections) ~= "table" then
        kept = nil
    end
    if kept then
        cb(kept, { cached = true })
    end
    if not p or not p.showcase then
        return
    end
    self:run("catalog.showcase." .. provider_id, function()
        return p.showcase()
    end, function(res, err)
        if not res then
            return cb(kept, { cached = kept ~= nil, err = err })
        end
        local fresh = { sections = res.sections or {}, note = res.note, at = os.time() }
        self.app.store:write(cache_name(provider_id), fresh)
        cb(fresh, { cached = false })
        self.app.events:emit("showcase_changed", provider_id)
    end)
end

-- The showcase a screen shows: { res, info = { cached, err }, busy }. It is loaded the first
-- time, again when it is MAX_AGE old (KOReader runs for days), and again after a failure once the
-- network is back. Every change is said with "showcase_changed".
function Catalog:showcase_view(provider_id)
    local v = self.views[provider_id]
    local now = self.app.clock:now()
    if v and (v.busy or not (v.stale or (v.at and now - v.at >= MAX_AGE))) then
        return v
    end
    v = v or {}
    self.views[provider_id] = v
    v.busy, v.stale = true, false
    local sync = true
    self:showcase(provider_id, function(res, info)
        if v ~= self.views[provider_id] then
            return -- forgotten meanwhile (the account changed)
        end
        v.res, v.info = res or v.res, info
        if not info.cached or info.err then
            v.busy = false
            v.at = self.app.clock:now()
        end
        if not sync and info.err then
            self.app.events:emit("showcase_changed", provider_id)
        end
    end)
    sync = false
    if not (self.app.providers:get(provider_id) or {}).showcase then
        v.busy = false
    end
    return v
end

-- cb(details, err): a book's card (core/provider.lua, Details).
function Catalog:details(provider_id, id, cb)
    local p = self.app.providers:get(provider_id)
    self:run("catalog.book." .. provider_id, function()
        return p.book(id)
    end, cb)
end

-- «Читать»: the service takes the book into its library (Yandex: a card), and it is in the
-- device's library at once, so its positions go. cb(book, err): the book to open.
function Catalog:read(book, cb)
    local p = self.app.providers:get(book.provider)
    self:run("catalog.take." .. book.provider, function()
        return p.take(book.id)
    end, function(taken, err)
        if taken then
            self.app.library:add(taken)
        end
        cb(taken, err)
    end)
end

-- «Хочу прочитать». cb(true) or cb(nil, err); the library is read again to show it.
function Catalog:want(book, cb)
    local p = self.app.providers:get(book.provider)
    self:run("catalog.want." .. book.provider, function()
        return p.want(book.id)
    end, function(ok, err)
        if ok then
            self.app.library:refresh({ force = true })
        end
        cb(ok, err)
    end)
end

return Catalog
