-- Book covers on disk: covers/<provider>/<id>.jpg|.png. Screens ask for the file and show a
-- plain stand-in until "cover_ready"(ref) comes. Downloads are jobs, two at a time; whatever is
-- not a JPEG or PNG, or is bigger than 6 MB, is dropped and not asked for again this run; one
-- missed for lack of network is asked for again after the network comes back or the Kindle wakes.
-- The http given here carries no credentials of any service.
local Err = require("pereplet.core.err")

local Covers = {}
Covers.__index = Covers

local MAX_BYTES = 6 * 1024 * 1024
local PARALLEL = 2
local TIMEOUT = 60

-- deps: app (events, jobs), http, dir, fs.
function Covers.new(deps)
    local self = setmetatable({
        app = deps.app,
        http = deps.http,
        dir = deps.dir,
        fs = deps.fs,
        queue = {},
        known = {}, -- ref -> "queued" | "loading" | "failed" | "offline"
        active = 0,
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

function Covers:path(book)
    local base = self:base(book)
    for _, ext in ipairs({ ".jpg", ".png" }) do
        if self.fs:exists(base .. ext) then
            return base .. ext
        end
    end
    return nil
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
