-- Books on the device, for sources "in parts" (core/provider.lua): the parts as files, an EPUB
-- built from them with stubs for chapters still to come, and the rest fetched in the background.
--
--   <dir>/<provider>/<id>/parts/...   the files of the book, by their path inside the EPUB
--   book.json    what the book is made of (written once, when it is first described)
--   missing.json pictures and other files the service does not have (404), not asked for again
--   book.epub    what the reader opens;  epub.json: its stubs
--   book.epub.next, next.json         a newer build, put in place by swap() when the reader can
--   whole        every file is here: the book opens without network
--   crc.json     the parts' CRC-32, counted once (a part never changes once saved)
--
-- A book that is one file (a source of kind "file": LitRes's FB3) is simpler:
--   book.json    { format = "file", provider, id, version, ext, previous }: version is the
--                service's id of the file, previous the one it replaced (a new edition)
--   book.fb3     what the reader opens, whole: it opens without network
--   fb3index.json  the tree of its text (core/fb3/path.lua), for positions
--   install.json   while an edition goes in: the book.json it ends with. Written once the new
--                  file (book.fb3.tmp) and tree (fb3index.next) are complete; from then on the
--                  edition is put in place even if the power goes meanwhile (finish_install).
-- A new edition is fetched on opening, with network; the old file stays until the new one is in.
--
-- Each file has one writer, so the app and its jobs never write the same file at once.
-- Events: book_parts(ref) (a file arrived), book_whole(ref), book_rest_ended(ref, complete, err,
-- retrying) (the rest job is over, whatever came of it: after its build, if there was one;
-- retrying: it goes on by itself later).
local Assemble = require("lacet.core.epub.assemble")
local Book = require("lacet.core.book")
local Archive = require("lacet.infra.archive")
local Err = require("lacet.core.err")
local Fb3Path = require("lacet.core.fb3.path")
local Opf = require("lacet.core.epub.opf")
local Package = require("lacet.core.fb3.package")
local Paths = require("lacet.core.epub.paths")
local Random = require("lacet.infra.random")
local Zip = require("lacet.core.epub.zip")

local Books = {}
Books.__index = Books

local FORMAT = 1
local MAX_FAILURES = 5
local FIRST_DOCS = 4
local TIMEOUT = 120 -- seconds without news from a job
-- A one-file book comes in one request that may take its five minutes on slow Kindle Wi-Fi
-- (providers/litres/client.lua); the job says nothing meanwhile, so it gets those and a margin.
local FILE_TIMEOUT = 330
-- Seconds before the rest goes on after the service asked to wait (HTTP 429).
local RETRY_AFTER = 60

-- A path with its links resolved (KOReader's realpath on the device); as it is if that fails.
local function default_realpath(path)
    local ok, util = pcall(require, "ffi/util")
    local real = ok and util.realpath and util.realpath(path)
    return real or path
end

-- deps: app (providers, jobs, events, scheduler), dir, fs, json (core Json), unzip (path, name
-- -> bytes | nil, Err: a file out of a ZIP; infra/archive by default), realpath (path -> path).
function Books.new(deps)
    return setmetatable({
        app = deps.app,
        dir = deps.dir,
        fs = deps.fs,
        json = deps.json,
        realpath = deps.realpath or default_realpath,
        unzip = deps.unzip or Archive.read,
        state = {}, -- ref -> { waiters = {cb}, rest = bool }
    }, Books)
end

local function safe(s)
    return (tostring(s):gsub("[^%w%-_]", "_"))
end

function Books:base(ref)
    local provider, id = Book.parse_ref(ref)
    return self.dir .. "/" .. safe(provider) .. "/" .. safe(id)
end

function Books:file(ref)
    local meta = self:meta(ref)
    if meta and meta.format == "file" then
        return self:base(ref) .. "/book." .. (meta.ext or "fb3")
    end
    return self:base(ref) .. "/book.epub"
end

function Books:read_json(path)
    if not self.fs:exists(path) then
        return nil
    end
    local data = self.fs:read(path)
    return data and self.json:decode(data) or nil
end

-- Whole or not at all; the temporary name is the writer's own (a build and an opening of one
-- book may write the same file at once).
function Books:write_json(path, t)
    local data = assert(self.json:encode(t))
    self.fs:mkdir_p(path:match("^(.*)/"))
    local tmp = path
        .. ".tmp."
        .. Random.bytes(4):gsub(".", function(c)
            return string.format("%02x", c:byte())
        end)
    local ok, err = self.fs:write(tmp, data)
    if ok then
        ok, err = self.fs:rename(tmp, path)
    end
    if not ok then
        self.fs:remove(tmp)
        error(err or ("cannot write " .. path))
    end
end

local function stubs_of(t)
    local out = {}
    for _, pair in ipairs(type(t) == "table" and t.stubs or {}) do
        out[pair[1]] = pair[2]
    end
    return out
end

local function stubs_list(map)
    local out = {}
    for i, path in pairs(map) do
        out[#out + 1] = { i, path }
    end
    table.sort(out, function(a, b)
        return a[1] < b[1]
    end)
    return out
end

-- What the book is made of (book.json), or nil.
function Books:meta(ref)
    local meta = self:read_json(self:base(ref) .. "/book.json")
    return type(meta) == "table" and (meta.format == FORMAT or meta.format == "file") and meta or nil
end

-- The tree of a one-file book's text (core/fb3/path.lua), or nil. One made by an older version
-- of the app is built again from the book, once.
function Books:index(ref)
    local base = self:base(ref)
    local index = self:read_json(base .. "/fb3index.json")
    if type(index) ~= "table" then
        return nil
    end
    if index.v ~= Fb3Path.VERSION then
        local file = self:file(ref)
        local types = self.unzip(file, "[Content_Types].xml")
        local rels = self.unzip(file, "fb3/_rels/description.xml.rels")
        local body = self.unzip(file, Package.body_path(types, rels))
        local fresh = body and Fb3Path.index(body)
        if not fresh then
            return index
        end
        self:write_json(base .. "/fb3index.json", fresh)
        index = fresh
    end
    return index
end

-- The file a new edition replaced, when the last opening brought one; else nil.
function Books:previous(ref)
    local meta = self:meta(ref)
    return meta and meta.format == "file" and meta.previous or nil
end

-- The ref of a file the reader has open, if it is one of these books. KOReader may name it by
-- its real path (history), the app by the data dir's: both are compared resolved.
function Books:ref_of(file)
    if type(file) ~= "string" then
        return nil
    end
    local dir = (self.realpath(self.dir) or self.dir) .. "/"
    local real = self.realpath(file) or file
    if real:sub(1, #dir) == dir then
        file = real
    elseif file:sub(1, #self.dir + 1) ~= self.dir .. "/" then
        return nil
    end
    local meta = self:read_json(file:match("^(.*)/[^/]*$") .. "/book.json")
    if type(meta) ~= "table" or type(meta.provider) ~= "string" or type(meta.id) ~= "string" then
        return nil
    end
    return Book.ref(meta.provider, meta.id)
end

-- The reader has moved the book's place to the new edition: no longer news.
function Books:forget_previous(ref)
    local meta = self:meta(ref)
    if meta and meta.previous ~= nil then
        meta.previous = nil
        self:write_json(self:base(ref) .. "/book.json", meta)
    end
end

-- Here whole: a book in parts once every file came (the `whole` mark), a one-file book once it
-- is in (its tree, fb3index.json, goes in with it). No JSON read: covers ask on every paint.
function Books:whole(ref)
    local base = self:base(ref)
    return self.fs:exists(base .. "/whole") == true or self.fs:exists(base .. "/fb3index.json") == true
end

-- The stubs of book.epub: { [spine_index] = path }.
function Books:stubs(ref)
    return stubs_of(self:read_json(self:base(ref) .. "/epub.json"))
end

-- The stubs book.epub.next would bring, and whether there is one; nothing is moved.
function Books:next_stubs(ref)
    local base = self:base(ref)
    if not self.fs:exists(base .. "/book.epub.next") or not self.fs:exists(base .. "/next.json") then
        return self:stubs(ref), false
    end
    return stubs_of(self:read_json(base .. "/next.json")), true
end

-- The file ends as our ZIPs end (the end of central directory, no comment): written whole.
function Books:valid_epub(file)
    local f = self.fs:open(file, "rb")
    if not f then
        return false
    end
    local ok = f:seek("end", -22) ~= nil and f:read(4) == "PK\5\6"
    f:close()
    return ok
end

-- Puts book.epub.next in place (the reader reloads after this). Returns the stubs now, and
-- whether anything changed.
function Books:swap(ref)
    local base = self:base(ref)
    if not self.fs:exists(base .. "/book.epub.next") or not self.fs:exists(base .. "/next.json") then
        return self:stubs(ref), false
    end
    if not self.fs:rename(base .. "/book.epub.next", base .. "/book.epub") then
        return self:stubs(ref), false
    end
    self.fs:rename(base .. "/next.json", base .. "/epub.json")
    return self:stubs(ref), true
end

-- Below: work done inside jobs. -------------------------------------------------------------

local function part(base, path)
    return base .. "/parts/" .. Paths.storage(path)
end

-- Parts whose names differ from an earlier one in case only: FAT32 would keep one file for both.
-- They are not fetched, and the book is whole without them.
local function clashes(files)
    local seen, out = {}, {}
    for _, path in ipairs(files) do
        local key = path:lower()
        if seen[key] then
            out[path] = true
        end
        seen[key] = true
    end
    return out
end

function Books:has(base, path)
    return self.fs:exists(part(base, path))
end

-- true, or nil, Err("io") (a full disk, say): the caller goes on without the part.
function Books:save(base, path, data)
    local full = part(base, path)
    self.fs:mkdir_p(full:match("^(.*)/"))
    local ok, err = self.fs:write(full .. ".tmp", data)
    if ok then
        ok, err = self.fs:rename(full .. ".tmp", full)
    end
    if not ok then
        self.fs:remove(full .. ".tmp")
        return nil, Err.new("io", path .. ": " .. tostring(err))
    end
    return true
end

local function container_for(opf)
    return '<?xml version="1.0" encoding="UTF-8"?>\n'
        .. '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        .. '<rootfiles><rootfile full-path="'
        .. opf
        .. '" media-type="application/oebps-package+xml"/></rootfiles></container>\n'
end

-- First sight of a book: what it is made of, into book.json; the description files into parts.
function Books:describe(base, p, book)
    local src = p.open(book.id)
    local d, err = src.describe()
    if not d then
        return nil, err
    end
    local opf_path = Paths.resolve(nil, Opf.rootfile(d.container))
    local opf = opf_path and Opf.parse(d.opf, opf_path)
    if not opf or #opf.spine == 0 then
        return nil, Err.new("invalid", "the book's OPF is not usable")
    end
    local meta = {
        format = FORMAT,
        provider = book.provider,
        id = book.id,
        state = d.state,
        opf = opf_path,
        spine = {},
        docs = {},
        files = {},
        css = {},
        cover = opf.cover and opf.items[opf.cover].path or nil,
    }
    for _, id in ipairs(opf.order) do
        local item = opf.items[id]
        meta.files[#meta.files + 1] = item.path
        if Opf.is_document(item) then
            meta.docs[item.path] = true
        end
        if item.media_type == "text/css" then
            meta.css[#meta.css + 1] = item.path
        end
    end
    for _, id in ipairs(opf.spine) do
        meta.spine[#meta.spine + 1] = opf.items[id].path
    end
    meta.clash = clashes(meta.files)
    -- The description first: book.json only once it is all here, or the next opening starts over.
    local saved, serr = self:save(base, "META-INF/container.xml", d.container or container_for(opf_path))
    if saved then
        saved, serr = self:save(base, opf_path, d.opf)
    end
    if saved and opf.ncx then
        meta.ncx = opf.items[opf.ncx].path
        if d.ncx then
            saved, serr = self:save(base, meta.ncx, d.ncx)
        end
    end
    if not saved then
        return nil, serr
    end
    self:write_json(base .. "/book.json", meta)
    return meta, src
end

-- Fetches a part unless it is here (or clashes in case with another). Returns true, or nil, Err.
function Books:ensure(base, src, path, meta)
    if self:has(base, path) or (meta and meta.clash and meta.clash[path]) then
        return true
    end
    local data, err = src.fetch(path)
    if not data then
        return nil, err
    end
    return self:save(base, path, data)
end

-- The stylesheets and the first pictures a chapter names, as paths inside the book.
local function needs(html, from, files)
    local known, out = {}, {}
    for _, f in ipairs(files) do
        known[f] = true
    end
    local function add(href)
        local path = href and Paths.resolve(from, Opf.decode(href))
        if path and known[path] then
            out[#out + 1] = path
        end
    end
    for tag in html:gmatch("<link%s[^>]*>") do
        if tag:lower():find("stylesheet", 1, true) then
            add(tag:match("href%s*=%s*[\"']([^\"']+)"))
        end
    end
    -- <img src> in HTML, <image href> (xlink:href) in SVG: the first three, in order.
    local pictures = {}
    for at, tag in html:gmatch("()(<img%s[^>]*>)") do
        pictures[#pictures + 1] = { at, tag:match("src%s*=%s*[\"']([^\"']+)") }
    end
    for at, tag in html:gmatch("()(<image%s[^>]*>)") do
        pictures[#pictures + 1] = { at, tag:match("href%s*=%s*[\"']([^\"']+)") }
    end
    table.sort(pictures, function(a, b)
        return a[1] < b[1]
    end)
    for i = 1, math.min(3, #pictures) do
        add(pictures[i][2])
    end
    return out
end

Books.needs = needs -- for the tests

-- Writes `name` (book.epub or book.epub.next) from the parts, its stubs into `state_name`.
function Books:build(base, meta, name, state_name)
    local plan = Assemble.plan(meta, function(path)
        return self:has(base, path)
    end)
    local tmp = base .. "/" .. name .. ".tmp"
    local f = assert(self.fs:open(tmp, "wb"))
    local zip = Zip.writer(function(s)
        assert(f:write(s))
    end)
    -- A part never changes once saved: its CRC is counted once, then kept in crc.json.
    local crcs = self:read_json(base .. "/crc.json") or {}
    local counted = false
    for _, e in ipairs(plan.entries) do
        if e.from then
            local data = assert(self.fs:read(part(base, e.from)))
            if not crcs[e.from] then
                crcs[e.from] = Zip.crc32(data)
                counted = true
            end
            zip:add(e.name, data, crcs[e.from])
        else
            zip:add(e.name, e.data or e.stub)
        end
    end
    zip:close()
    -- A file the disk did not take whole is not put in place.
    assert(f:close())
    assert(self.fs:rename(tmp, base .. "/" .. name))
    if counted then
        self:write_json(base .. "/crc.json", crcs)
    end
    self:write_json(base .. "/" .. state_name, { stubs = stubs_list(plan.stubs) })
    return plan.stubs
end

-- The open job: the description, the chapter to open at, its styles and first pictures.
function Books:prepare(book, report)
    report = report or function() end
    local base = self:base(book.ref)
    local p = self.app.providers:get(book.provider)
    local meta = self:read_json(base .. "/book.json")
    local src, err
    local done = 0
    local function step()
        done = done + 1
        report(done)
    end
    if type(meta) == "table" and meta.format == FORMAT then
        src = p.open(book.id, meta.state)
    else
        meta, src = self:describe(base, p, book)
        if not meta then
            return nil, src
        end
        step()
    end
    if not meta.target then
        local first, seen = nil, 0
        for i, path in ipairs(meta.spine) do
            if meta.docs[path] then
                seen = seen + 1
                local ok, ferr = self:ensure(base, src, path, meta)
                if not ok then
                    return nil, ferr
                end
                step()
                first = first or i
                if Assemble.has_text(self.fs:read(part(base, path))) then
                    meta.target = i
                    break
                end
                if seen >= FIRST_DOCS then
                    break
                end
            end
        end
        meta.target = meta.target or first or 1
        self:write_json(base .. "/book.json", meta)
    end
    local target = meta.spine[meta.target]
    local ok
    ok, err = self:ensure(base, src, target, meta)
    if not ok then
        return nil, err
    end
    -- A picture (or stylesheet) the service has not got is not asked for again.
    local missing = self:read_json(base .. "/missing.json") or {}
    for _, path in ipairs(needs(self.fs:read(part(base, target)), target, meta.files)) do
        if missing[path] then
            ok = true
        else
            ok, err = self:ensure(base, src, path, meta)
        end
        if not ok and err.kind == "auth" then
            return nil, err
        end
        step()
    end
    self:build(base, meta, "book.epub", "epub.json")
    return { file = base .. "/book.epub" }
end

-- The rest job: everything else, nearest to the reader first.
function Books:fetch_rest(ref, report)
    local base = self:base(ref)
    local meta = self:read_json(base .. "/book.json")
    if type(meta) ~= "table" then
        return nil, Err.new("invalid", "no book.json")
    end
    local p = self.app.providers:get(meta.provider)
    local src = p.open(meta.id, meta.state)
    -- A picture the service has not got stays missing; a chapter is asked for again each run (a
    -- book is not «whole» with a stub in it).
    local missing = self:read_json(base .. "/missing.json") or {}
    for path in pairs(missing) do
        if meta.docs[path] then
            missing[path] = nil
        end
    end
    local order, seen = {}, {}
    local function want(path)
        if path and not seen[path] then
            seen[path] = true
            order[#order + 1] = path
        end
    end
    for _, path in ipairs(meta.css) do
        want(path)
    end
    want(meta.cover)
    local target = meta.target or 1
    for i = target, #meta.spine do
        if meta.docs[meta.spine[i]] then
            want(meta.spine[i])
        end
    end
    for i = target - 1, 1, -1 do
        if meta.docs[meta.spine[i]] then
            want(meta.spine[i])
        end
    end
    for _, path in ipairs(meta.files) do
        want(path)
    end
    local clash = meta.clash or {}
    local fetched, failures, retry_after, last_err = 0, 0, nil, nil
    for _, path in ipairs(order) do
        if not missing[path] and not clash[path] and not self:has(base, path) then
            local data, err = src.fetch(path)
            if data then
                data, err = self:save(base, path, data)
            end
            if not data then
                last_err = err
            end
            if data then
                fetched, failures = fetched + 1, 0
                report(fetched)
            elseif err.kind == "rate_limit" then
                -- The service asks to wait: no more this run; the rest goes on later.
                retry_after = RETRY_AFTER
                break
            elseif err.kind == "not_found" then
                missing[path] = true
                self:write_json(base .. "/missing.json", missing)
            elseif err.kind == "auth" or err.kind == "denied" then
                return nil, err
            else
                failures = failures + 1
                if failures >= MAX_FAILURES then
                    break
                end
            end
        end
    end
    local complete = true
    for _, path in ipairs(meta.files) do
        if not self:has(base, path) and not clash[path] and (meta.docs[path] or not missing[path]) then
            complete = false
        end
    end
    if complete then
        self.fs:write(base .. "/whole", "1\n")
    end
    -- Why it is not whole, for the waiting screen (a plain table: it crosses from the job).
    local why = not complete and last_err and { kind = last_err.kind, detail = tostring(last_err.detail) }
        or nil
    return { complete = complete, fetched = fetched, retry_after = retry_after, why = why }
end

-- The file job: the book's file, its tree, then put in place. A failure leaves what was here.
function Books:fetch_file(book)
    self:finish_install(book.ref)
    local base = self:base(book.ref)
    local p = self.app.providers:get(book.provider)
    local src = p.open(book.id, book.extra)
    local data, err = src.fetch()
    if not data then
        return nil, err
    end
    local ext = src.format or "fb3"
    local tmp = base .. "/book." .. ext .. ".tmp"
    self.fs:mkdir_p(base)
    assert(self.fs:write(tmp, data))
    local function give_up(e)
        self.fs:remove(tmp)
        return nil, e
    end
    local types = self.unzip(tmp, "[Content_Types].xml")
    local rels = self.unzip(tmp, "fb3/_rels/description.xml.rels")
    local body
    body, err = self.unzip(tmp, Package.body_path(types, rels))
    if not body then
        return give_up(Err.new("invalid", "not an FB3 book: " .. tostring(err)))
    end
    local index
    index, err = Fb3Path.index(body)
    if not index then
        return give_up(err)
    end
    local old = self:meta(book.ref)
    local before = old and old.format == "file" and old.version or nil
    self:write_json(base .. "/fb3index.next", index)
    -- From here the new edition goes in whatever happens: a file, its tree and its version
    -- are never paired with another edition's.
    self:write_json(base .. "/install.json", {
        format = "file",
        provider = book.provider,
        id = book.id,
        version = src.version,
        ext = ext,
        previous = (before ~= nil and before ~= src.version) and before or nil,
    })
    self:finish_install(book.ref)
    return { file = base .. "/book." .. ext }
end

-- Puts in place an edition whose install.json is written: each step is a rename, safe to do
-- again, and book.json goes last. Nothing to do without install.json.
function Books:finish_install(ref)
    local base = self:base(ref)
    local meta = self:read_json(base .. "/install.json")
    if type(meta) ~= "table" then
        return
    end
    local file = base .. "/book." .. (meta.ext or "fb3")
    if self.fs:exists(file .. ".tmp") then
        assert(self.fs:rename(file .. ".tmp", file))
    end
    if self.fs:exists(base .. "/fb3index.next") then
        assert(self.fs:rename(base .. "/fb3index.next", base .. "/fb3index.json"))
    end
    self:write_json(base .. "/book.json", meta)
    self.fs:remove(base .. "/install.json")
end

-- On the UI loop. ---------------------------------------------------------------------------

-- Whether the service gives this book as one file.
function Books:is_file(book)
    local meta = self:meta(book.ref)
    if meta then
        return meta.format == "file"
    end
    local p = self.app.providers:get(book.provider)
    local src = p and p.open(book.id)
    return type(src) == "table" and src.kind == "file"
end

-- A one-file book: here and current -> at once; a new edition -> fetched, the old one if that
-- fails; not here -> fetched. A book the service no longer gives opens only if it is here.
function Books:open_file(book, cb)
    local ref = book.ref
    local st = self.state[ref]
    self:finish_install(ref)
    local meta = self:meta(ref)
    local file = self:file(ref)
    local have = meta ~= nil and meta.format == "file" and self.fs:exists(file)
    local wanted = type(book.extra) == "table" and book.extra.release_file_id or nil
    if book.access == "unavailable" or (have and (wanted == nil or wanted == meta.version)) then
        return self:later(function()
            if have then
                cb(file)
            else
                cb(nil, Err.new("denied", "not in the subscription"))
            end
        end)
    end
    st.waiters = { cb }
    self.app.jobs:submit({
        name = "book.open." .. ref,
        timeout = FILE_TIMEOUT,
        fn = function()
            return self:fetch_file(book)
        end,
        on_done = function(res, err)
            local waiters = st.waiters
            st.waiters = nil
            for _, w in ipairs(waiters) do
                if res then
                    w(res.file)
                elseif have then
                    w(file)
                else
                    w(nil, err)
                end
            end
        end,
    })
end

function Books:later(fn)
    self.app.scheduler:next_tick(fn)
end

-- cb(file) or cb(nil, Err). A book that is here whole opens without a job and without network.
function Books:open(book, cb)
    local ref = book.ref
    local st = self.state[ref] or {}
    self.state[ref] = st
    if st.waiters then
        st.waiters[#st.waiters + 1] = cb
        return
    end
    if self.app.providers:get(book.provider) and self:is_file(book) then
        return self:open_file(book, cb)
    end
    local file = self:file(ref)
    if self:whole(ref) then
        self:swap(ref)
        -- A broken book.epub (a power cut, a bad card) is built again from the parts below.
        if next(self:stubs(ref)) == nil and self:valid_epub(file) then
            return self:later(function()
                cb(file)
            end)
        end
    end
    if not self.app.providers:get(book.provider) then
        return self:later(function()
            cb(nil, Err.new("invalid", "no service " .. tostring(book.provider)))
        end)
    end
    st.waiters = { cb }
    self.app.jobs:submit({
        name = "book.open." .. ref,
        timeout = TIMEOUT,
        fn = function(_, report)
            return self:prepare(book, report)
        end,
        on_done = function(res, err)
            local waiters = st.waiters
            st.waiters = nil
            for _, w in ipairs(waiters) do
                if res then
                    w(res.file)
                else
                    w(nil, err)
                end
            end
            if res and not self:whole(ref) then
                self:rest(ref)
            end
        end,
    })
end

function Books:rest(ref)
    local st = self.state[ref] or {}
    self.state[ref] = st
    if st.rest then
        return
    end
    st.rest = true
    self.app.jobs:submit({
        name = "book.rest." .. ref,
        timeout = TIMEOUT,
        fn = function(_, report)
            return self:fetch_rest(ref, report)
        end,
        on_progress = function()
            self.app.events:emit("book_parts", ref)
        end,
        on_done = function(res, err)
            st.rest = false
            if res and res.retry_after then
                self.app.scheduler:schedule_in(res.retry_after, function()
                    self:rest(ref)
                end)
            end
            local function ended()
                local why = err or (res and res.why and Err.new(res.why.kind, res.why.detail)) or nil
                -- retrying: the service asked to wait, the rest goes on by itself (429).
                local retrying = res ~= nil and res.retry_after ~= nil
                self.app.events:emit(
                    "book_rest_ended",
                    ref,
                    res ~= nil and res.complete == true,
                    why,
                    retrying
                )
            end
            if not res or (res.fetched == 0 and not res.complete) then
                return ended()
            end
            -- The newer build comes from the app's one queue of builds, never from two jobs.
            self:rebuild(ref, function()
                self.app.events:emit("book_parts", ref)
                if res.complete then
                    self.app.events:emit("book_whole", ref)
                end
                ended()
            end)
        end,
    })
end

-- The book opens without anything to download: here whole, and for a one-file book the edition
-- the library names (or one the service no longer gives). No waiting screen for it.
function Books:ready(book)
    if not self:whole(book.ref) then
        return false
    end
    local meta = self:meta(book.ref)
    if not (meta and meta.format == "file") then
        -- What open() asks too: no stubs in what it would hand over (the newer build, if there
        -- is one: open() swaps it in), and that file whole.
        local stubs, has_next = self:next_stubs(book.ref)
        local file = has_next and (self:base(book.ref) .. "/book.epub.next") or self:file(book.ref)
        return next(stubs) == nil and self:valid_epub(file)
    end
    local wanted = type(book.extra) == "table" and book.extra.release_file_id or nil
    return book.access == "unavailable" or wanted == nil or wanted == meta.version
end

-- Parts of a book in parts that are here (or that the service has not got: a picture), and
-- how many it has; nil without its book.json. What the waiting screen counts.
function Books:progress(ref)
    local base = self:base(ref)
    local meta = self:read_json(base .. "/book.json")
    if type(meta) ~= "table" or meta.format ~= FORMAT then
        return nil
    end
    local missing = self:read_json(base .. "/missing.json") or {}
    local done = 0
    for _, path in ipairs(meta.files) do
        if self:has(base, path) or (meta.clash or {})[path] or (missing[path] and not meta.docs[path]) then
            done = done + 1
        end
    end
    return done, #meta.files
end

-- Opens a book whole: what the waiting screen waits for. l.progress(done, total) as parts
-- come, l.partial(file) once the first chapters are built (with stubs: what «Читать сейчас»
-- opens), l.done(file) once the book is here whole and book.epub has no stubs, l.failed(err,
-- file | nil). A book that is here whole, or one file (LitRes), goes straight to done or failed.
-- handle.stop(): no more calls; whatever is downloading goes on.
function Books:open_whole(book, l)
    local ref, events = book.ref, self.app.events
    local live, tokens, partial = true, {}, nil
    local function finish()
        live = false
        for _, t in ipairs(tokens) do
            events:off(t)
        end
        tokens = {}
    end
    local function progress()
        local done, total = self:progress(ref)
        if live and done and l.progress then
            l.progress(done, total)
        end
    end
    local function fail(err)
        finish()
        l.failed(err or Err.new("server", "the book did not come whole"), partial)
    end
    self:open(book, function(file, err)
        if not live then
            return
        end
        if not file then
            return fail(err)
        end
        if next(self:stubs(ref)) == nil then
            finish()
            return l.done(file)
        end
        partial = file
        if l.partial then
            l.partial(file)
        end
        if not live then
            return
        end
        progress()
        tokens[#tokens + 1] = events:on("book_parts", function(r)
            if r == ref then
                progress()
            end
        end)
        tokens[#tokens + 1] = events:on("book_rest_ended", function(r, complete, rerr, retrying)
            if r ~= ref or not live then
                return
            end
            if not complete and retrying then
                return -- the service asked to wait: the rest goes on by itself, and so does the wait
            end
            if complete then
                self:swap(ref)
                if next(self:stubs(ref)) == nil and self.fs:exists(self:file(ref)) then
                    finish()
                    return l.done(self:file(ref))
                end
            end
            fail(rerr)
        end)
        self:rest(ref)
    end)
    return { stop = finish }
end

-- A newer build (book.epub.next) from what is here, without network; cb(stubs of it).
-- One build of a book at a time: what is asked for meanwhile waits, and gets the next build.
function Books:rebuild(ref, cb)
    local st = self.state[ref] or {}
    self.state[ref] = st
    st.queue = st.queue or {}
    st.queue[#st.queue + 1] = cb or function() end
    if not st.building then
        self:build_next(ref)
    end
end

function Books:build_next(ref)
    local st = self.state[ref]
    local waiting = st.queue
    st.queue = {}
    st.building = true
    local base = self:base(ref)
    self.app.jobs:submit({
        name = "book.build." .. ref,
        timeout = TIMEOUT,
        fn = function()
            local meta = self:read_json(base .. "/book.json")
            if type(meta) ~= "table" then
                return nil, Err.new("invalid", "no book.json")
            end
            return { stubs = stubs_list(self:build(base, meta, "book.epub.next", "next.json")) }
        end,
        on_done = function(res, err)
            st.building = false
            for _, cb in ipairs(waiting) do
                cb(res and stubs_of(res) or nil, err)
            end
            if #st.queue > 0 then
                self:build_next(ref)
            end
        end,
    })
end

-- The part at `path` of the book as it came (a chapter's XHTML), or nil.
function Books:read_part(ref, path)
    local base = self:base(ref)
    if not self:has(base, path) then
        return nil
    end
    return self.fs:read(part(base, path))
end

-- Whether the part at `path` of the book is on the device (a stub's chapter has come).
function Books:arrived(ref, path)
    return self:has(self:base(ref), path)
end

return Books
