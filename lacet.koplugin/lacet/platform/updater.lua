-- Updates over the air from the project's GitHub releases. The app only downloads and stages
-- a new version (in a background job); apply-update.sh puts it in place on the next start,
-- and this module confirms it once the new version has shown it works.
--
-- A release carries lacet-manifest.json { version, koreader, sha256, files } and the plugin as
-- lacet-update.tar ("archive" in the manifest: its address in that very release). Its
-- manifest.json is a stub for copies before 0.9.0, which read that name: not for this module.
local Err = require("lacet.core.err")
local Version = require("lacet.core.version")

local Updater = {}
Updater.__index = Updater

Updater.MANIFEST = "lacet-manifest.json"

local MAX_ARCHIVE = 20 * 1024 * 1024

local function safe_path(p)
    if type(p) ~= "string" or p == "" or p:sub(1, 1) == "/" then
        return false
    end
    for part in p:gmatch("[^/]+") do
        if part == ".." then
            return false
        end
    end
    return true
end

function Updater.validate(m)
    if type(m) ~= "table" then
        return nil, Err.new("invalid", "manifest is not an object")
    end
    if not Version.parse(m.version) then
        return nil, Err.new("invalid", "manifest version " .. tostring(m.version))
    end
    if type(m.koreader) ~= "string" or m.koreader == "" then
        return nil, Err.new("invalid", "manifest without koreader")
    end
    if type(m.sha256) ~= "string" or not m.sha256:match("^%x+$") or #m.sha256 ~= 64 then
        return nil, Err.new("invalid", "manifest sha256")
    end
    if m.archive ~= nil and (type(m.archive) ~= "string" or not m.archive:match("^https?://")) then
        return nil, Err.new("invalid", "manifest archive " .. tostring(m.archive))
    end
    if type(m.files) ~= "table" or #m.files == 0 then
        return nil, Err.new("invalid", "manifest without files")
    end
    for _, f in ipairs(m.files) do
        if not safe_path(f) then
            return nil, Err.new("invalid", "manifest file " .. tostring(f))
        end
    end
    return true
end

-- Every entry of the archive must be one of the manifest's files or a directory on the way
-- to one; nothing absolute, nothing that climbs out with "..".
function Updater.check_listing(entries, files)
    local allowed = {}
    for _, f in ipairs(files) do
        allowed[f] = true
        local dir = f:match("^(.*)/[^/]+$")
        while dir do
            allowed[dir] = true
            dir = dir:match("^(.*)/[^/]+$")
        end
    end
    for _, raw in ipairs(entries) do
        local e = raw:gsub("^%./", ""):gsub("/$", "")
        if raw:sub(1, 1) == "/" or e:find("%.%.") then
            return nil, Err.new("invalid", "archive entry " .. raw)
        end
        if e ~= "" and e ~= "." and not allowed[e] then
            return nil, Err.new("invalid", "archive entry not in the manifest: " .. raw)
        end
    end
    return true
end

-- state: { version, koreader, bad } -> "none" | "manual" | "download"
function Updater.decide(m, state)
    if not Version.parse(state.version) or not Version.newer(m.version, state.version) then
        return "none"
    end
    if m.version == state.bad then
        return "none"
    end
    if m.koreader ~= state.koreader then
        -- The release needs another KOReader: only a full reinstall brings it.
        return "manual"
    end
    return "download"
end

-- deps: http, jobs, json (codec with encode/decode), fs, version, koreader, releases_url,
-- dir (the update directory), sha256(data) -> hex, unpack(tar_path, dest) -> true | nil, msg.
function Updater.new(deps)
    local self = setmetatable({}, Updater)
    for k, v in pairs(deps) do
        self[k] = v
    end
    self.sync = self.sync or function()
        os.execute("sync")
    end
    -- KOReader's own tar (its directory is the working one), as its own updater uses it: the
    -- Kindle's busybox tar may fail on FAT32 trying to set owners and modes.
    local own_tar = io.open("./tar", "r")
    if own_tar then
        own_tar:close()
    end
    local tar_bin = own_tar and "./tar --no-same-owner --no-same-permissions" or "tar"
    self.list = self.list
        or function(tar)
            local p = io.popen(tar_bin .. " -tf '" .. tar .. "' 2>/dev/null")
            if not p then
                return nil
            end
            local names = {}
            for line in p:lines() do
                names[#names + 1] = line
            end
            p:close()
            return names
        end
    self.unpack = self.unpack
        or function(tar, dest)
            local code = os.execute(tar_bin .. " -xf '" .. tar .. "' -C '" .. dest .. "' 2>/dev/null")
            if code ~= 0 and code ~= true then
                return nil, "tar failed: " .. tostring(code)
            end
            return true
        end
    return self
end

local function read_line(fs, path)
    local s = fs:exists(path) and fs:read(path)
    return s and s:match("^%s*(.-)%s*$") or nil
end

function Updater:state()
    return { version = self.version, koreader = self.koreader, bad = read_line(self.fs, self.dir .. "/bad") }
end

function Updater:check(cb)
    local http, json, url = self.http, self.json, self.releases_url .. "/" .. Updater.MANIFEST
    self.jobs:submit({
        name = "update-check",
        timeout = 60,
        fn = function()
            local res, err = http:request({ url = url, max_bytes = 64 * 1024 })
            if not res then
                return nil, err
            end
            if res.status ~= 200 then
                return nil, Err.new("server", "manifest: HTTP " .. res.status)
            end
            local m = json.decode(res.body)
            local ok, verr = Updater.validate(m)
            if not ok then
                return nil, verr
            end
            return m
        end,
        on_done = cb,
    })
end

-- Downloads, checks and stages the plugin of manifest m into <dir>/pending.
function Updater:download(m, cb)
    local self_ = self
    self.jobs:submit({
        name = "update-download",
        timeout = 600,
        fn = function()
            return self_:fetch_and_stage(m)
        end,
        on_done = cb,
    })
end

local function rm_rf(path)
    os.execute("rm -rf '" .. path .. "'")
end

function Updater:fetch_and_stage(m)
    local ok, err = Updater.validate(m)
    if not ok then
        return nil, err
    end
    local res
    -- The archive of the manifest's own release: "latest" may have moved on since.
    local archive = m.archive or (self.releases_url .. "/lacet-update.tar")
    res, err = self.http:request({ url = archive, max_bytes = MAX_ARCHIVE })
    if not res then
        return nil, err
    end
    if res.status ~= 200 then
        return nil, Err.new("server", "archive: HTTP " .. res.status)
    end
    if self.sha256(res.body):lower() ~= m.sha256:lower() then
        return nil, Err.new("invalid", "archive digest does not match the manifest")
    end
    local fs, dir = self.fs, self.dir
    local staging, tar = dir .. "/staging", dir .. "/lacet-update.tar"
    rm_rf(staging)
    rm_rf(dir .. "/pending")
    local made, merr = fs:mkdir_p(staging)
    if not made then
        return nil, Err.new("io", merr)
    end
    local wrote, werr = fs:write(tar, res.body)
    if not wrote then
        return nil, Err.new("io", werr)
    end
    local entries = self.list(tar)
    if not entries or #entries == 0 then
        fs:remove(tar)
        return nil, Err.new("io", "cannot list the archive")
    end
    local listed, lerr = Updater.check_listing(entries, m.files)
    if not listed then
        fs:remove(tar)
        return nil, lerr
    end
    local unpacked, uerr = self.unpack(tar, staging)
    fs:remove(tar)
    if not unpacked then
        rm_rf(staging)
        return nil, Err.new("io", uerr)
    end
    -- A digest that matches does not prove the disk took every file.
    for _, f in ipairs(m.files) do
        if not fs:exists(staging .. "/" .. f) then
            rm_rf(staging)
            return nil, Err.new("io", "missing after unpacking: " .. f)
        end
    end
    if read_line(fs, staging .. "/lacet/VERSION") ~= m.version then
        rm_rf(staging)
        return nil, Err.new("invalid", "archive VERSION differs from the manifest")
    end
    if not loadfile(staging .. "/main.lua") then
        rm_rf(staging)
        return nil, Err.new("invalid", "main.lua of the new version does not load")
    end
    -- Every file on the disk before "ready" says so: a hard reset must not install a copy
    -- whose files never left the page cache.
    self.sync()
    local moved, mverr = fs:rename(staging, dir .. "/pending")
    if not moved then
        rm_rf(staging)
        return nil, Err.new("io", mverr)
    end
    local marked, rerr = fs:write(dir .. "/pending/ready", m.version .. "\n")
    if not marked then
        return nil, Err.new("io", rerr)
    end
    self.sync()
    return true
end

local DAY = 24 * 60 * 60

-- Hooks the updater to the app's events. opts: online() (cheap, never turns Wi-Fi on),
-- notify(text), now() (seconds).
function Updater:attach(events, opts)
    self.opts = opts
    events:on("healthy", function()
        local version = self:confirm()
        if version then
            opts.notify("Установлена версия " .. version)
        end
        self:maybe_check()
    end)
    events:on("exit", function(clean)
        if clean then
            self:confirm()
        end
    end)
    -- A Kindle can stay up for weeks: look again whenever the network comes up or it wakes.
    events:on("network", function()
        self:maybe_check()
    end)
    events:on("resume", function()
        self:maybe_check()
    end)
end

-- Looks for a release and acts on it. report(text) gets what to tell the person; stamp: write
-- the day's mark (automatic checks), so the next one waits a day.
function Updater:run_check(report, stamp)
    if self.checking then
        report(nil, "Проверка уже идёт")
        return
    end
    self.checking = true
    local now = self.opts and self.opts.now() or os.time()
    self:check(function(m, err)
        self.checking = false
        if not m then
            -- Not stamped: the next chance (network, waking, start) tries again.
            print("lacet: update check failed: " .. tostring(err))
            report(nil, "Не удалось проверить обновления")
            return
        end
        if stamp then
            self.fs:mkdir_p(self.dir)
            self.fs:write(self.dir .. "/checked", tostring(now) .. "\n")
        end
        local what = Updater.decide(m, self:state())
        if what == "download" then
            self:download(m, function(ok, derr)
                if ok then
                    report(
                        "Скачана версия "
                            .. m.version
                            .. ", встанет при перезапуске"
                    )
                else
                    print("lacet: update download failed: " .. tostring(derr))
                    report(nil, "Не удалось скачать версию " .. m.version)
                end
            end)
        elseif what == "manual" then
            report("Вышла версия " .. m.version .. ": установите её вручную")
        else
            report(nil, "Установлена последняя версия")
        end
    end)
end

-- Once a day, if the network is already up and checks are on: look for a release and stage it.
-- Only news is shown; "nothing new" and failures stay quiet.
function Updater:maybe_check()
    local opts = self.opts
    if not self:enabled() or not opts.online() then
        return
    end
    local last = tonumber(read_line(self.fs, self.dir .. "/checked") or "")
    if last and opts.now() - last < DAY then
        return
    end
    self:run_check(function(news)
        if news then
            opts.notify(news)
        end
    end, true)
end

-- «Проверить сейчас»: whatever the day's mark; answer(text) always gets a word.
function Updater:check_now(answer)
    self:run_check(function(news, quiet)
        answer(news or quiet)
    end, true)
end

-- Automatic checks are on unless the person switched them off (a mark in the update directory).
function Updater:enabled()
    return not self.fs:exists(self.dir .. "/off")
end

function Updater:set_enabled(on)
    if on then
        self.fs:remove(self.dir .. "/off")
    else
        self.fs:mkdir_p(self.dir)
        self.fs:write(self.dir .. "/off", "off\n")
    end
end

-- The running version works: nothing for the next start to roll back.
-- Returns the confirmed version, or nil if there was nothing on trial.
function Updater:confirm()
    local path = self.dir .. "/trial"
    local version = read_line(self.fs, path)
    if not version then
        return nil
    end
    self.fs:remove(path)
    self.fs:remove(path .. ".retry")
    return version
end

return Updater
