local Updater = require("lacet.platform.updater")
local Jobs = require("lacet.infra.jobs")
local JobsSync = require("lacet.infra.jobs_sync")
local Http = require("lacet.infra.http")
local Clock = require("support.clock")
local tmp = require("support.tmp")
local json = require("support.json")

local DIGEST = string.rep("ab", 32)
local URL = "https://github.com/me/lacet/releases/latest/download"

local function manifest(over)
    local m = {
        version = "0.2.0",
        koreader = "v2026.07.1",
        sha256 = DIGEST,
        files = { "main.lua", "_meta.lua", "lacet/VERSION" },
    }
    for k, v in pairs(over or {}) do
        m[k] = v
    end
    return m
end

-- A plugin archive the fake unpack "extracts": writes the given files into dest.
local function plugin_files(version, missing)
    local files = {
        ["main.lua"] = "return {}",
        ["_meta.lua"] = "return {}",
        ["lacet/VERSION"] = version .. "\n",
    }
    if missing then
        files[missing] = nil
    end
    return files
end

local function setup(opts)
    opts = opts or {}
    local clock = Clock.new()
    local dir = tmp.dir()
    local served = {
        [URL .. "/lacet-manifest.json"] = {
            200,
            {},
            type(opts.manifest) == "string" and opts.manifest or json.encode(opts.manifest or manifest()),
        },
        -- The stub for copies before 0.9.0: never this updater's business.
        [URL .. "/manifest.json"] = { 200, {}, json.encode(manifest({ version = "9.9.9" })) },
        [URL .. "/lacet-update.tar"] = { 200, {}, opts.archive or "ARCHIVE" },
        ["https://github.com/me/lacet/releases/download/v0.2.0/lacet-update.tar"] = {
            200,
            {},
            opts.archive or "ARCHIVE",
        },
    }
    local http = Http.new({
        transport = function(req)
            local r = served[req.url]
            if not r then
                return nil, "refused"
            end
            return r[1], r[2], r[3]
        end,
    })
    local u = Updater.new({
        http = http,
        jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock }),
        json = json,
        fs = tmp.fs(),
        version = opts.version or "0.1.0",
        koreader = "v2026.07.1",
        releases_url = URL,
        dir = dir,
        sync = opts.sync,
        sha256 = function(data)
            return data == (opts.archive or "ARCHIVE") and DIGEST or string.rep("00", 32)
        end,
        list = function()
            local names = { "./", "./lacet/" }
            for path in pairs(opts.files or plugin_files("0.2.0")) do
                names[#names + 1] = "./" .. path
            end
            for _, extra in ipairs(opts.extra_entries or {}) do
                names[#names + 1] = extra
            end
            return names
        end,
        unpack = function(_, dest)
            for path, body in pairs(opts.files or plugin_files("0.2.0")) do
                local full = dest .. "/" .. path
                os.execute("mkdir -p '" .. full:match("^(.*)/") .. "'")
                tmp.write(full, body)
            end
            return true
        end,
    })
    return u, clock, dir
end

describe("Updater.decide", function()
    local state = { version = "0.1.0", koreader = "v2026.07.1" }

    it("decide download for a newer version", function()
        expect(Updater.decide(manifest(), state)):to_be("download")
    end)

    it("decide none for the same or older version", function()
        expect(Updater.decide(manifest({ version = "0.1.0" }), state)):to_be("none")
        expect(Updater.decide(manifest({ version = "0.0.9" }), state)):to_be("none")
    end)

    it("decide none for the version that failed here before", function()
        expect(Updater.decide(manifest(), { version = "0.1.0", koreader = "v2026.07.1", bad = "0.2.0" })):to_be(
            "none"
        )
    end)

    it("decide manual when the release needs another KOReader", function()
        expect(Updater.decide(manifest({ koreader = "v2027.01" }), state)):to_be("manual")
    end)

    it("decide none on a development build, which has no version", function()
        expect(Updater.decide(manifest(), { version = "dev", koreader = "v2026.07.1" })):to_be("none")
    end)
end)

describe("Updater.validate", function()
    it("accepts a full manifest", function()
        expect(Updater.validate(manifest())):to_be(true)
    end)

    it("validate rejects bad sha", function()
        local ok, err = Updater.validate(manifest({ sha256 = "xyz" }))
        expect(ok):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)

    it("rejects a bad version, a missing KOReader or file list", function()
        expect((Updater.validate(manifest({ version = "latest" })))):to_be_nil()
        expect((Updater.validate(manifest({ koreader = 5 })))):to_be_nil()
        expect((Updater.validate(manifest({ files = {} })))):to_be_nil()
        expect((Updater.validate(manifest({ files = { "../evil" } })))):to_be_nil()
        expect((Updater.validate("nope"))):to_be_nil()
    end)
end)

describe("Updater check and download", function()
    it("check fetches and validates the manifest", function()
        local u, clock = setup()
        local got
        u:check(function(m, err)
            got = { m = m, err = err }
        end)
        clock:advance(1)
        expect(got.err):to_be_nil()
        expect(got.m.version):to_be("0.2.0")
    end)

    it("asks for lacet-manifest.json, never manifest.json", function()
        local u, clock = setup()
        local asked = {}
        local request = u.http.request
        u.http.request = function(self, req)
            asked[#asked + 1] = req.url
            return request(self, req)
        end
        local got
        u:check(function(m)
            got = m
        end)
        clock:advance(1)
        expect(#asked):to_be(1)
        expect(asked[1]):to_be(URL .. "/lacet-manifest.json")
        expect(got.version):to_be("0.2.0")
    end)

    it("download stages the new version and marks it ready", function()
        local u, clock, dir = setup()
        local got
        u:download(manifest(), function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.err):to_be_nil()
        expect(got.ok):to_be(true)
        expect(tmp.read(dir .. "/pending/ready")):to_be("0.2.0\n")
        expect(tmp.read(dir .. "/pending/main.lua")):to_be("return {}")
        expect(tmp.read(dir .. "/staging/main.lua")):to_be_nil()
    end)

    it("download digest mismatch", function()
        local u, clock, dir = setup()
        local got
        u:download(manifest({ sha256 = string.rep("cd", 32) }), function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.ok):to_be_nil()
        expect(got.err.kind):to_be("invalid")
        expect(tmp.read(dir .. "/pending/ready")):to_be_nil()
    end)

    it("stage rejects missing files", function()
        local u, clock, dir = setup({ files = plugin_files("0.2.0", "_meta.lua") })
        local got
        u:download(manifest(), function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.ok):to_be_nil()
        expect(got.err.detail:find("_meta.lua", 1, true) ~= nil):to_be(true)
        expect(tmp.read(dir .. "/pending/ready")):to_be_nil()
    end)

    it("stage rejects an archive whose VERSION disagrees with the manifest", function()
        local u, clock = setup({ files = plugin_files("0.3.0") })
        local got
        u:download(manifest(), function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.ok):to_be_nil()
        expect(got.err.kind):to_be("invalid")
    end)

    it("stage rejects a main.lua that does not load", function()
        local files = plugin_files("0.2.0")
        files["main.lua"] = "return {"
        local u, clock = setup({ files = files })
        local got
        u:download(manifest(), function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.ok):to_be_nil()
        expect(got.err.detail:find("main.lua", 1, true) ~= nil):to_be(true)
    end)
end)

describe("Updater archive of the release", function()
    it("downloads the archive the manifest names, not whatever is latest by then", function()
        local u, clock, dir = setup()
        local asked = {}
        local request = u.http.request
        u.http.request = function(self, req)
            asked[#asked + 1] = req.url
            return request(self, req)
        end
        local got
        u:download(
            manifest({
                archive = "https://github.com/me/lacet/releases/download/v0.2.0/lacet-update.tar",
            }),
            function(ok, err)
                got = { ok = ok, err = err }
            end
        )
        clock:advance(1)
        expect(got.ok):to_be(true)
        expect(asked[1]):to_be("https://github.com/me/lacet/releases/download/v0.2.0/lacet-update.tar")
        expect(tmp.read(dir .. "/pending/ready")):to_be("0.2.0\n")
    end)

    it("refuses an archive address that is not a string", function()
        expect((Updater.validate(manifest({ archive = 5 })))):to_be_nil()
    end)
end)

describe("Updater staging reaches the disk", function()
    it("syncs the staged files before marking them ready, and the mark after", function()
        local seen = {}
        local dir
        local u, clock, d = setup({
            sync = function()
                seen[#seen + 1] = tmp.read(dir .. "/pending/ready") and "ready" or "not ready"
            end,
        })
        dir = d
        u:download(manifest(), function() end)
        clock:advance(1)
        expect(seen[1]):to_be("not ready")
        expect(seen[#seen]):to_be("ready")
    end)
end)

describe("Updater.check_listing", function()
    local files = { "main.lua", "lacet/core/book.lua" }

    it("accepts the listed files and the directories they sit in", function()
        expect(
            Updater.check_listing(
                { "./", "./main.lua", "lacet/", "./lacet/core/", "lacet/core/book.lua" },
                files
            )
        ):to_be(true)
    end)

    it("refuses paths that climb out or start at the root", function()
        for _, bad in ipairs({ "../x", "/etc/passwd", "./lacet/../../x", "lacet/core/../../../x" }) do
            local ok, err = Updater.check_listing({ "./main.lua", bad }, files)
            expect(ok):to_be_nil()
            expect(err.kind):to_be("invalid")
        end
    end)

    it("refuses a file the manifest does not list", function()
        local ok, err = Updater.check_listing({ "./main.lua", "./evil.lua" }, files)
        expect(ok):to_be_nil()
        expect(err.detail:find("evil.lua", 1, true) ~= nil):to_be(true)
    end)

    it("staging refuses an archive with an entry outside the manifest", function()
        local u, clock, dir = setup({ extra_entries = { "./../../outside" } })
        local got
        u:download(manifest(), function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.ok):to_be_nil()
        expect(got.err.kind):to_be("invalid")
        expect(tmp.read(dir .. "/pending/ready")):to_be_nil()
    end)
end)

describe("Updater confirmation", function()
    it("confirm on healthy: a trial version becomes the version", function()
        local u, _, dir = setup()
        tmp.write(dir .. "/trial", "0.2.0\n")
        tmp.write(dir .. "/trial.retry", "1\n")
        expect(u:confirm()):to_be("0.2.0")
        expect(tmp.read(dir .. "/trial")):to_be_nil()
        expect(tmp.read(dir .. "/trial.retry")):to_be_nil()
        expect(u:confirm()):to_be_nil()
    end)

    it("confirm on clean exit is the same call: nothing left to roll back", function()
        local u, _, dir = setup()
        tmp.write(dir .. "/trial", "0.2.0\n")
        u:confirm()
        expect(tmp.read(dir .. "/trial")):to_be_nil()
    end)

    it("reads the version that failed here before", function()
        local u, _, dir = setup()
        expect(u:state().bad):to_be_nil()
        tmp.write(dir .. "/bad", "0.2.0\n")
        expect(u:state().bad):to_be("0.2.0")
        expect(u:state().version):to_be("0.1.0")
    end)
end)

describe("Updater.attach", function()
    local Events = require("lacet.core.events")

    local function attached(opts)
        local u, clock, dir = setup(opts)
        local events, notes = Events.new(), {}
        local online = true
        u:attach(events, {
            online = function()
                return online
            end,
            notify = function(text)
                notes[#notes + 1] = text
            end,
            now = function()
                return clock:now()
            end,
        })
        return {
            u = u,
            clock = clock,
            dir = dir,
            events = events,
            notes = notes,
            offline = function()
                online = false
            end,
        }
    end

    it("confirm on healthy, and says which version is now installed", function()
        local t = attached()
        tmp.write(t.dir .. "/trial", "0.1.0\n")
        t.events:emit("healthy")
        expect(tmp.read(t.dir .. "/trial")):to_be_nil()
        expect(t.notes[1]):to_be("Установлена версия 0.1.0")
    end)

    it("confirm on clean exit", function()
        local t = attached()
        tmp.write(t.dir .. "/trial", "0.1.0\n")
        t.events:emit("exit", true)
        expect(tmp.read(t.dir .. "/trial")):to_be_nil()
    end)

    it("an unclean exit confirms nothing", function()
        local t = attached()
        tmp.write(t.dir .. "/trial", "0.1.0\n")
        t.events:emit("exit", false)
        expect(tmp.read(t.dir .. "/trial")):to_be("0.1.0\n")
    end)

    it("a healthy start online checks, downloads and says it will install next time", function()
        local t = attached()
        t.events:emit("healthy")
        t.clock:advance(1)
        expect(tmp.read(t.dir .. "/pending/ready")):to_be("0.2.0\n")
        expect(t.notes[#t.notes]):to_be(
            "Скачана версия 0.2.0, встанет при перезапуске"
        )
    end)

    it("checks at most once a day", function()
        local t = attached({ manifest = manifest({ version = "0.1.0" }) })
        t.events:emit("healthy")
        t.clock:advance(1)
        local first = tmp.read(t.dir .. "/checked")
        expect(first ~= nil):to_be(true)
        t.u:maybe_check()
        t.clock:advance(3600)
        expect(tmp.read(t.dir .. "/checked")):to_be(first)
        t.clock:advance(86400)
        t.u:maybe_check()
        t.clock:advance(1)
        expect(tmp.read(t.dir .. "/checked") ~= first):to_be(true)
    end)

    it("does not turn Wi-Fi on for a check", function()
        local t = attached()
        t.offline()
        t.events:emit("healthy")
        t.clock:advance(1)
        expect(tmp.read(t.dir .. "/checked")):to_be_nil()
    end)

    it("a release for another KOReader is announced, not downloaded", function()
        local t = attached({ manifest = manifest({ koreader = "v2027.01" }) })
        t.events:emit("healthy")
        t.clock:advance(1)
        expect(tmp.read(t.dir .. "/pending/ready")):to_be_nil()
        expect(t.notes[#t.notes]):to_be(
            "Вышла версия 0.2.0: установите её вручную"
        )
    end)

    it("checks when the network comes up and on waking, not only at start", function()
        local t = attached()
        t.offline()
        t.events:emit("healthy")
        t.clock:advance(1)
        expect(tmp.read(t.dir .. "/checked")):to_be_nil()
        t.u.opts.online = function()
            return true
        end
        t.events:emit("network")
        t.clock:advance(1)
        expect(tmp.read(t.dir .. "/pending/ready")):to_be("0.2.0\n")
        os.remove(t.dir .. "/checked")
        os.execute("rm -rf '" .. t.dir .. "/pending'")
        t.events:emit("resume")
        t.clock:advance(1)
        expect(tmp.read(t.dir .. "/checked") ~= nil):to_be(true)
    end)

    it("a failed check is not stamped, so the next chance tries again", function()
        local t = attached({ manifest = "not json" })
        t.events:emit("healthy")
        t.clock:advance(1)
        expect(tmp.read(t.dir .. "/checked")):to_be_nil()
    end)

    it("check now: ignores the daily stamp, answers what it found", function()
        local t = attached({ manifest = manifest({ version = "0.1.0" }) })
        t.events:emit("healthy")
        t.clock:advance(1)
        local answer
        t.u:check_now(function(text)
            answer = text
        end)
        t.clock:advance(1)
        expect(answer):to_be("Установлена последняя версия")
    end)

    it("check now downloads a newer version and says when it will be in place", function()
        local t = attached()
        local answer
        t.u:check_now(function(text)
            answer = text
        end)
        t.clock:advance(1)
        expect(answer):to_be(
            "Скачана версия 0.2.0, встанет при перезапуске"
        )
        expect(tmp.read(t.dir .. "/pending/ready")):to_be("0.2.0\n")
    end)

    it("check now: a failure is said, not hidden", function()
        local t = attached({ manifest = "not json" })
        local answer
        t.u:check_now(function(text)
            answer = text
        end)
        t.clock:advance(1)
        expect(answer):to_be("Не удалось проверить обновления")
    end)

    it("automatic checks can be switched off, and back on", function()
        local t = attached()
        expect(t.u:enabled()):to_be(true)
        t.u:set_enabled(false)
        expect(t.u:enabled()):to_be(false)
        t.events:emit("healthy")
        t.events:emit("network")
        t.clock:advance(1)
        expect(tmp.read(t.dir .. "/checked")):to_be_nil()
        -- By hand it still works.
        local answer
        t.u:check_now(function(text)
            answer = text
        end)
        t.clock:advance(1)
        expect(answer ~= nil):to_be(true)
        t.u:set_enabled(true)
        expect(t.u:enabled()):to_be(true)
    end)

    it("check now while a check is running still answers", function()
        local t = attached()
        t.u.checking = true
        local answer
        t.u:check_now(function(text)
            answer = text
        end)
        expect(answer):to_be("Проверка уже идёт")
    end)
end)
