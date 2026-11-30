-- «Литрес» behind the provider contract (core/provider.lua): sign-in by email and password, the
-- library (four lists), a book as one FB3 file, the reading position as LitRes's FB3 path, and
-- the catalog (providers/litres/catalog.lua). Nothing here ever buys anything.
local Arts = require("pereplet.providers.litres.arts")
local Err = require("pereplet.core.err")
local LCatalog = require("pereplet.providers.litres.catalog")
local Random = require("pereplet.infra.random")

local Litres = {}

local ID = "litres"
local LIMIT = 50

-- The lists, in the order a book's shelf is taken from: the first list it is in wins.
local LISTS = {
    { path = "users/me/arts/in-progress", shelf = "reading" },
    { path = "users/me/arts" },
    { path = "users/me/arts/finished", shelf = "finished" },
    { path = "wishlist/arts", shelf = "want" }, -- «Отложено»
}

-- unix time -> "2026-11-30T14:46:40+00:00"
local function iso(t)
    return os.date("!%Y-%m-%dT%H:%M:%S", t) .. "+00:00"
end

-- "2026-11-30T14:24:53+00:00" -> unix time (UTC only, as LitRes writes created_at).
local function unix(s)
    if type(s) ~= "string" or not s:match("[Zz]$") and not s:match("%+00:?00$") then
        return nil
    end
    return Arts.moscow(s) and Arts.moscow(s) + 3 * 3600 or nil
end

-- deps: client (providers/litres/client.lua), credentials, cdn (where covers come from), uuid
-- (tests). Network work (library, sign_in, positions, what a source fetches) belongs in a job.
function Litres.new(deps)
    local client, credentials = deps.client, deps.credentials
    local uuid = deps.uuid or Random.uuid4
    -- The server's position as last read in this process: a push right after a pull (the
    -- outbox does both in one job) needs no second read.
    local seen = {}

    local account = {}

    function account:state()
        local c = credentials:get(ID)
        if c and type(c.sid) == "string" and not c.expired then
            return "signed_in"
        end
        if c and c.expired then
            return "expired"
        end
        return "signed_out"
    end

    -- The email last signed in with, to fill the form again.
    function account:login()
        local c = credentials:get(ID)
        return c and type(c.login) == "string" and c.login or nil
    end

    function account:sign_in(email, password)
        return client:login(email, password)
    end

    function account:sign_out()
        return credentials:clear(ID)
    end

    local p = {
        id = ID,
        title = "Литрес",
        title_genitive = "Литреса",
        badge = "Л",
        capabilities = { search_kinds = true, showcase = true, add_to_library = true },
    }

    function p.account()
        return account
    end

    -- cursor: { list, next (LitRes's next_page link), active, seen } — one pass over the three
    -- lists; the subscription is read once, at its start.
    function p.library(cursor, report)
        if not cursor then
            local me, err = client:get("users/me")
            if not me then
                return nil, err
            end
            local sub = type(me.data) == "table" and me.data.subscription
            cursor =
                { list = 1, active = type(sub) == "table" and sub.is_active == true, seen = {}, page = 0 }
        end
        local list = LISTS[cursor.list]
        local payload, err = client:get(cursor.next or (list.path .. "?limit=" .. LIMIT))
        if not payload then
            return nil, err
        end
        cursor.page = (cursor.page or 0) + 1
        if report then
            report(cursor.page)
        end
        local items = {}
        for _, a in ipairs(type(payload.data) == "table" and payload.data or {}) do
            local book = Arts.to_book(a, { active = cursor.active, shelf = list.shelf, cdn = deps.cdn })
            if book and not cursor.seen[book.id] then
                cursor.seen[book.id] = true
                items[#items + 1] = book
            end
        end
        local nxt = type(payload.pagination) == "table" and payload.pagination.next_page or nil
        local after
        if type(nxt) == "string" and nxt ~= "" and nxt ~= cursor.next then
            after = {
                list = cursor.list,
                next = nxt,
                active = cursor.active,
                seen = cursor.seen,
                page = cursor.page,
            }
        elseif cursor.list < #LISTS then
            after = { list = cursor.list + 1, active = cursor.active, seen = cursor.seen, page = cursor.page }
        end
        return { items = items, next = after }
    end

    local catalog = LCatalog.new({ client = client, cdn = deps.cdn })
    for _, m in ipairs({
        "search",
        "showcase",
        "section",
        "author_books",
        "series_books",
        "book",
        "take",
        "want",
    }) do
        p[m] = function(...)
            return catalog[m](catalog, ...)
        end
    end

    -- state: what the library knows of the book (its Book's extra: release_file_id, owned). A
    -- book it knows nothing of asks its card first.
    function p.open(id, state)
        state = type(state) == "table" and state or {}
        local src = { kind = "file", format = "fb3", version = state.release_file_id }
        local owned = state.owned == true
        function src.fetch()
            if not src.version then
                local card, err = client:get("arts/" .. id)
                if not card then
                    return nil, err
                end
                local d = type(card.data) == "table" and card.data or {}
                if d.release_file_id == nil then
                    return nil, Err.new("server", "litres: no file for the book")
                end
                src.version, owned = d.release_file_id, d.my_art_status == 1
            end
            local how = owned and "download_book" or "download_book_subscr"
            return client:download(
                client.site .. "/" .. how .. "/" .. id .. "/" .. tostring(src.version) .. "/book.fb3"
            )
        end
        return src
    end

    local function bookmark(id)
        return "users/me/arts/" .. id .. "/fb3/autobookmark"
    end

    -- -> { start (an FB3 path | nil), percent, accessed_at, version }; {} when there is none.
    function p.pull_position(id)
        local payload, err = client:get(bookmark(id))
        if not payload then
            if err.kind == "not_found" then
                seen[id] = {}
                return {}
            end
            return nil, err
        end
        local d = type(payload.data) == "table" and payload.data or {}
        seen[id] = d
        return {
            start = type(d.xpointer) == "string" and d.xpointer or nil,
            percent = type(d.percent) == "number" and d.percent or nil,
            accessed_at = unix(d.created_at),
        }
    end

    -- pos: start (an FB3 path), percent, read_at (unix).
    function p.push_position(id, pos)
        if type(pos) ~= "table" or type(pos.start) ~= "string" then
            return nil, Err.new("invalid", "no position")
        end
        local server = seen[id]
        if not server then
            local _, err = p.pull_position(id)
            if err then
                return nil, err
            end
            server = seen[id]
        end
        local function post(now)
            return client:post(bookmark(id), {
                id = type(now.id) == "string" and now.id or uuid(),
                version = (tonumber(now.version) or 0) + 1,
                created_at = iso(pos.read_at or os.time()),
                xpointer = pos.start,
                percent = pos.percent or 0,
                is_epub = false,
                device_name = "Kindle",
            })
        end
        local done, err = post(server)
        if not done and err.status == 409 then
            -- Someone wrote after we read: theirs stands. The outbox tries again later, reads it
            -- and asks «Перейти туда?» if it is news.
            seen[id] = nil
            return nil, err
        end
        if not done then
            -- The same place as the server's: nothing to change, nothing failed.
            if
                err.status == 400
                and err.type == "BadEndpointUsage"
                and (err.info or ""):find("doubled", 1, true)
            then
                return true
            end
            return nil, err
        end
        seen[id] = type(done.data) == "table" and done.data or nil
        return true
    end

    return p
end

return Litres
