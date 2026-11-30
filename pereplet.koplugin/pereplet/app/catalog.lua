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

-- deps: app (providers, jobs, store, events, library).
function Catalog.new(deps)
    return setmetatable({ app = deps.app, found = {}, generation = 0, last_query = nil }, Catalog)
end

function Catalog:run(name, fn, done)
    self.app.jobs:submit({
        name = name,
        timeout = TIMEOUT,
        fn = fn,
        on_done = done,
    })
end

-- One job per signed-in service. A search started later wins: what an older one brings is
-- dropped.
function Catalog:search(query)
    self.generation = self.generation + 1
    local generation = self.generation
    self.last_query = query
    self.found = {}
    for _, p in ipairs(self.app.providers:connected()) do
        self.found[p.id] = { busy = true }
        self:run("catalog.search." .. p.id, function()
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
    self.app.events:emit("search_changed")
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
    if kind == "section" and (not p or not p.section) then
        -- A section that comes whole (Yandex): its list is what the showcase gave.
        return self.app.scheduler:next_tick(function()
            cb({ items = source.items or {} })
        end)
    end
    if not p then
        return self.app.scheduler:next_tick(function()
            cb(nil, Err.new("invalid", "no service " .. tostring(source.provider)))
        end)
    end
    self:run("catalog.page." .. p.id, function()
        if kind == "search" then
            return p.search(source.query, nil, cursor)
        elseif kind == "purchase_only" then
            return p.search(source.query, "purchase_only", cursor)
        elseif kind == "section" then
            return p.section(source.id, cursor)
        elseif kind == "author" then
            return p.author_books(source.id, cursor)
        elseif kind == "series" then
            return p.series_books(source.id, cursor)
        end
        return nil, Err.new("invalid", "list kind " .. tostring(kind))
    end, cb)
end

local function cache_name(provider_id)
    return "showcase/" .. provider_id .. ".json"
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
