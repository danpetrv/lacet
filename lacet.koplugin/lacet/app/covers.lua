-- Book covers on disk: covers/<provider>/<id>.jpg|.png. Screens ask for the file and show a
-- plain stand-in until "cover_ready"(ref) comes. Downloads are jobs, two at a time; whatever is
-- not a JPEG or PNG, is bigger than 6 MB or than MAX_SIDE pixels a side, is dropped and not asked
-- for again this run; one missed for lack of network is asked for again after the network comes
-- back or the Kindle wakes. A cover is drawn from a copy scaled to its cell (sized), made once.
-- The http given here carries no credentials of any service.
local Err = require("lacet.core.err")
local ImageSize = require("lacet.core.image_size")

local Covers = {}
Covers.__index = Covers

local MAX_BYTES = 6 * 1024 * 1024
local MAX_SIDE = 4000
local PARALLEL = 2
local TIMEOUT = 60

-- Draws `src` at w x h into the PNG `dst`, as an ImageWidget of that size would draw it.
local function scale(src, dst, w, h)
    local ImageWidget = require("ui/widget/imagewidget")
    local ok, err = pcall(function()
        local image = ImageWidget:new({ file = src, width = w, height = h, file_do_cache = false })
        image:_render()
        image._bb:writePNG(dst)
        image:free()
    end)
    if not ok then
        return nil, err
    end
    return true
end

-- deps: app (events, jobs), http, dir, fs, scale (src, dst, w, h -> true | nil, err; KOReader's
-- by default).
function Covers.new(deps)
    local self = setmetatable({
        app = deps.app,
        http = deps.http,
        dir = deps.dir,
        fs = deps.fs,
        scale = deps.scale or scale,
        queue = {},
        known = {}, -- ref -> "queued" | "loading" | "failed" | "offline"
        active = 0,
        full_waiting = {}, -- ref -> callbacks waiting for the big cover's job
    }, Covers)
    -- Covers missed for lack of network get another chance when it is back.
    local retry = function()
        for ref, state in pairs(self.known) do
            if state == "offline" then
                self.known[ref] = nil
            end
        end
    end
    self.app.events:on("network", retry)
    self.app.events:on("resume", retry)
    return self
end

local function safe(s)
    return (tostring(s):gsub("[^%w%-_]", "_"))
end

function Covers:base(book)
    return self.dir .. "/" .. safe(book.provider) .. "/" .. safe(book.id)
end

local function on_disk(fs, base)
    for _, ext in ipairs({ ".jpg", ".png" }) do
        if fs:exists(base .. ext) then
            return base .. ext
        end
    end
    return nil
end

function Covers:path(book)
    return on_disk(self.fs, self:base(book))
end

-- The cover as a copy scaled to w x h (<id>.<w>x<h>.png), made the first time it is asked for;
-- nil while there is no cover, or if the copy cannot be made (then draw the cover itself).
function Covers:sized(book, w, h)
    local src = self:path(book)
    if not src then
        return nil
    end
    local copy = self:base(book) .. "." .. w .. "x" .. h .. ".png"
    if self.fs:exists(copy) then
        return copy
    end
    if not self.scale(src, copy .. ".tmp", w, h) or not self.fs:rename(copy .. ".tmp", copy) then
        self.fs:remove(copy .. ".tmp")
        return nil
    end
    return copy
end

-- The big cover (for the sleep screen), beside the small one: <id>.full.jpg|.png.
function Covers:full_path(book)
    return on_disk(self.fs, self:base(book) .. ".full")
end

local function kind_of(data)
    if data:sub(1, 3) == "\255\216\255" then
        return ".jpg"
    end
    if data:sub(1, 8) == "\137PNG\r\n\26\n" then
        return ".png"
    end
    return nil
end

-- Inside the job: fetch, check, write atomically.
local function download(http, fs, url, base)
    local res, err =
        http:request({ url = url, max_bytes = MAX_BYTES, timeout = { block = 15, total = TIMEOUT } })
    if not res then
        return nil, err
    end
    if res.status ~= 200 then
        return nil, Err.new("server", "cover: HTTP " .. res.status)
    end
    local data = res.body or ""
    if #data > MAX_BYTES then
        return nil, Err.new("server", "cover: too large")
    end
    local ext = kind_of(data)
    if not ext or #data < 32 then
        return nil, Err.new("server", "cover: not an image")
    end
    local w, h = ImageSize.of(data)
    if w and (w > MAX_SIDE or h > MAX_SIDE) then
        return nil, Err.new("server", "cover: " .. w .. "x" .. h .. " is too big")
    end
    local dir = base:match("^(.*)/[^/]+$")
    local ok, ferr = fs:mkdir_p(dir)
    if ok then
        ok, ferr = fs:write(base .. ext .. ".tmp", data)
    end
    if ok then
        ok, ferr = fs:rename(base .. ext .. ".tmp", base .. ext)
    end
    if not ok then
        fs:remove(base .. ext .. ".tmp")
        return nil, Err.new("io", ferr)
    end
    return { file = base .. ext }
end

function Covers:start(book)
    self.active = self.active + 1
    self.known[book.ref] = "loading"
    local http, fs, url, base = self.http, self.fs, book.cover.url, self:base(book)
    self.app.jobs:submit({
        name = "cover." .. book.ref,
        timeout = TIMEOUT + 10,
        fn = function()
            return download(http, fs, url, base)
        end,
        on_done = function(res, err)
            self.active = self.active - 1
            if res then
                self.known[book.ref] = nil
                self.app.events:emit("cover_ready", book.ref)
            elseif err and err.kind == "network" then
                self.known[book.ref] = "offline"
            else
                self.known[book.ref] = "failed"
            end
            self:pump()
        end,
    })
end

function Covers:pump()
    while self.active < PARALLEL and #self.queue > 0 do
        self:start(table.remove(self.queue, 1))
    end
end

-- The big cover of a book, for the sleep screen: its URLs in turn, the first that gives a
-- picture is kept. cb(path) or cb(nil, Err); one job per book, whoever asks meanwhile waits for
-- it. Not remembered as failed: the next book opened asks again.
function Covers:fetch_full(book, cb)
    local have = self:full_path(book)
    if have then
        cb(have)
        return
    end
    local waiting = self.full_waiting[book.ref]
    if waiting then
        waiting[#waiting + 1] = cb
        return
    end
    local urls = type(book.cover) == "table" and book.cover.full
    if type(urls) ~= "table" or #urls == 0 then
        cb(nil, Err.new("invalid", "cover: no big one"))
        return
    end
    waiting = { cb }
    self.full_waiting[book.ref] = waiting
    local http, fs, base = self.http, self.fs, self:base(book) .. ".full"
    self.app.jobs:submit({
        name = "cover.full." .. book.ref,
        timeout = #urls * (TIMEOUT + 10),
        fn = function()
            local last
            for _, url in ipairs(urls) do
                local res, err = download(http, fs, url, base)
                if res then
                    return res
                end
                -- Without network the next URL would fail the same way.
                if err and err.kind == "network" then
                    return nil, err
                end
                last = err
            end
            return nil, last
        end,
        on_done = function(res, err)
            self.full_waiting[book.ref] = nil
            for _, f in ipairs(waiting) do
                if res then
                    f(res.file)
                else
                    f(nil, err)
                end
            end
        end,
    })
end

-- The covers these books need, in this order; ones on disk or already asked for are skipped.
function Covers:want(books)
    for _, b in ipairs(books) do
        local url = type(b.cover) == "table" and b.cover.url
        if type(url) == "string" and not self.known[b.ref] and not self:path(b) then
            self.known[b.ref] = "queued"
            self.queue[#self.queue + 1] = b
        end
    end
    self:pump()
end

return Covers
