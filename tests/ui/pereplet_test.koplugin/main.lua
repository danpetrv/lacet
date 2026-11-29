-- Drives the real app inside KOReader: runs each scenario, writes results.json and, if all
-- passed, a PASS file into $PEREPLET_TEST_OUT, then quits KOReader.
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")

local OUT = os.getenv("PEREPLET_TEST_OUT")

local Test = WidgetContainer:extend({ name = "pereplet_test", is_doc_only = false })

local started = false
local results = {}

local function log(...)
    logger.info("[driver]", ...)
    print("[driver]", ...)
end

local function write(path, text)
    local f = assert(io.open(path, "w"))
    f:write(text)
    f:close()
end

local function check(cond, what)
    if not cond then
        error(what, 2)
    end
end

-- Waits for cond() up to `seconds`, then calls k(ok).
local function wait_for(cond, seconds, k)
    local deadline = os.time() + seconds
    local function poll()
        local ok, v = pcall(cond)
        if ok and v then
            return k(true)
        end
        if os.time() >= deadline then
            return k(false)
        end
        UIManager:scheduleIn(0.2, poll)
    end
    poll()
end

local function app()
    return require("pereplet.app.app").instance()
end

-- Every text shown in a widget tree, in order.
local function texts(w, out)
    out = out or {}
    if type(w) ~= "table" then
        return out
    end
    if type(w.text) == "string" then
        out[#out + 1] = w.text
    end
    for _, child in ipairs(w) do
        texts(child, out)
    end
    return out
end

local function shows(text)
    for _, t in ipairs(texts(app().shell[1])) do
        if t == text then
            return true
        end
    end
    return false
end

local function shot(name)
    UIManager:forceRePaint()
    require("device").screen:shot(OUT .. "/" .. name .. ".png")
end

-- The mock server, asked directly (as the phone would, or to switch it off).
local function mock(method, path)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local chunks = {}
    local _, code = http.request({
        method = method,
        url = os.getenv("PEREPLET_YANDEX_URL") .. path,
        sink = ltn12.sink.table(chunks),
    })
    return code, table.concat(chunks)
end

-- Runs body() (which may error) after cond() holds, then reports.
local function after(cond, seconds, what, body)
    return function(done)
        wait_for(cond, seconds, function(ok)
            local res, err = pcall(function()
                check(ok, what)
                body()
            end)
            done(res, err)
        end)
    end
end

local scenarios = {}

scenarios[#scenarios + 1] = {
    name = "shell_tabs",
    run = function(done)
        wait_for(
            function()
                return app() and app().shell and UIManager:isWidgetShown(app().shell)
            end,
            20,
            function(ok)
                local res, err = pcall(function()
                    check(ok, "the app window never appeared")
                    local shell = app().shell
                    check(shell.current == "library", "starts on " .. tostring(shell.current))
                    local titles = {
                        library = "Мои книги",
                        showcase = "Витрины",
                        search = "Поиск",
                        settings = "Настройки",
                    }
                    for _, id in ipairs({ "showcase", "search", "settings", "library" }) do
                        shell:show(id)
                        check(shell.current == id, "tab " .. id .. " not current")
                        check(shell:title() == titles[id], id .. " title is " .. tostring(shell:title()))
                        UIManager:forceRePaint()
                        require("device").screen:shot(OUT .. "/tab-" .. id .. ".png")
                    end
                    local labels = shell.tabbar:labels()
                    check(
                        table.concat(labels, "|")
                            == "Библиотека|Витрины|Поиск|Настройки",
                        table.concat(labels, "|")
                    )
                end)
                done(res, err)
            end
        )
    end,
}

scenarios[#scenarios + 1] = {
    name = "healthy_written",
    run = function(done)
        wait_for(
            function()
                return app() and app().was_healthy
            end,
            20,
            function(ok)
                local res, err = pcall(function()
                    check(ok, "the app never became healthy")
                    local h = app().store:read("health.json")
                    check(h and h.version == app().version, "health.json missing or wrong")
                end)
                done(res, err)
            end
        )
    end,
}

scenarios[#scenarios + 1] = {
    name = "library_empty_says_sign_in",
    run = function(done)
        local res, err = pcall(function()
            app().shell:show("library")
            check(
                shows("Войдите в Яндекс Книги в Настройках"),
                table.concat(texts(app().shell[1]), " | ")
            )
            shot("library-signed-out")
        end)
        done(res, err)
    end,
}

-- Signed in as if by the sign-in screen: the library comes from the mock, covers too.
scenarios[#scenarios + 1] = {
    name = "library_shows_cards",
    run = function(done)
        app().credentials:set("yandex", { access = "mock-access", refresh = "mock-refresh" })
        app().library:refresh({ force = true })
        app().shell:show("library")
        after(
            function()
                local s = app().library:shelves()
                local covers = app().covers
                for i = 1, math.min(4, #s.reading) do
                    if not covers:path(s.reading[i]) then
                        return false
                    end
                end
                return #s.all == 12 and not app().shell.refresh_pending
            end,
            40,
            "the library or its covers never came",
            function()
                local s = app().library:shelves()
                check(#s.reading == 4, "reading " .. #s.reading)
                local pct = {}
                for i, b in ipairs(s.reading) do
                    pct[i] = b.progress.percent
                end
                check(table.concat(pct, ",") == "17,54,8,91", "percents " .. table.concat(pct, ","))
                app().shell:refresh()
                for _, t in ipairs({
                    "Читаю · 4",
                    "Все книги · 12",
                    "Прочитанные · 2",
                    "17%",
                    "91%",
                    "Читать",
                    "Анна Каренина",
                }) do
                    check(shows(t), "no «" .. t .. "» in " .. table.concat(texts(app().shell[1]), " | "))
                end
                check(
                    not shows("Записки охотника. Хорь и Калиныч"),
                    "an episode is shown"
                )
                shot("library-books")
            end
        )(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "shelf_paging",
    run = function(done)
        local res, err = pcall(function()
            local shell = app().shell
            local Shelf = require("pereplet.ui.screens.shelf")
            shell:push(Shelf.screen("all"))
            local list = shell:top().list
            check(list.per_page < 12, "all 12 fit on one page: " .. list.per_page)
            local pages = list:pages()
            check(shows("Все книги · 12"), "heading")
            check(shows("1 / " .. pages), "no 1 / " .. pages)
            shot("shelf-all-1")
            list:go(2)
            check(shell:top().list.page == 2, "page " .. shell:top().list.page)
            check(shows("2 / " .. pages), "no 2 / " .. pages)
            shot("shelf-all-2")
            shell:pop()
            check(shell:title() == "Мои книги", "back to " .. tostring(shell:title()))
        end)
        done(res, err)
    end,
}

-- The service is down at the next start: the books come from the disk all the same.
scenarios[#scenarios + 1] = {
    name = "offline_cached",
    run = function(done)
        mock("POST", "/test/down")
        local Library = require("pereplet.app.library")
        app().library = Library.new({ app = app() })
        local res, err = pcall(function()
            check(#app().library:books() == 12, "cache has " .. #app().library:books())
        end)
        if not res then
            mock("POST", "/test/up")
            return done(res, err)
        end
        app().library:refresh({ force = true })
        after(
            function()
                return app().library:last_error("yandex") ~= nil
            end,
            30,
            "the refresh never failed",
            function()
                mock("POST", "/test/up")
                app().shell:show("library")
                check(#app().library:books() == 12, "books after the failure " .. #app().library:books())
                check(shows("Все книги · 12"), table.concat(texts(app().shell[1]), " | "))
                shot("library-offline")
            end
        )(done)
    end,
}

local function exists(path)
    local f = io.open(path, "r")
    if f then
        f:close()
        return true
    end
    return false
end

-- Real http over sockets, a real child process, KOReader's sha256 and tar: the whole path.
scenarios[#scenarios + 1] = {
    name = "update_offered_and_staged",
    run = function(done)
        local u = app().updater
        if not u then
            return done(false, "no updater (PEREPLET_UPDATE_URL not set?)")
        end
        u.opts.online = function()
            return true
        end
        os.remove(u.dir .. "/checked")
        u:maybe_check()
        wait_for(
            function()
                return exists(u.dir .. "/pending/ready")
            end,
            60,
            function(ok)
                local res, err = pcall(function()
                    check(ok, "the new version was not staged")
                    local f = io.open(u.dir .. "/pending/pereplet/VERSION")
                    local v = f:read("*l")
                    f:close()
                    check(v == "0.2.0", "staged version " .. tostring(v))
                end)
                done(res, err)
            end
        )
    end,
}

-- Its own updater and directory, so the check the start made cannot get in the way.
scenarios[#scenarios + 1] = {
    name = "update_digest_mismatch_rejected",
    run = function(done)
        local Updater = require("pereplet.platform.updater")
        local u = app().updater
        local bad = Updater.new({
            http = u.http,
            jobs = u.jobs,
            json = u.json,
            fs = u.fs,
            version = u.version,
            koreader = u.koreader,
            releases_url = (u.releases_url:gsub("/releases$", "/releases-bad")),
            dir = OUT .. "/bad-update",
            sha256 = u.sha256,
        })
        local result
        bad:check(function(m, err)
            if not m then
                result = { err = err }
                return
            end
            bad:download(m, function(ok, derr)
                result = { ok = ok, err = derr }
            end)
        end)
        wait_for(
            function()
                return result ~= nil
            end,
            60,
            function(ok)
                local res, err = pcall(function()
                    check(ok, "no answer")
                    check(not result.ok, "a wrong digest was accepted")
                    check(result.err and result.err.kind == "invalid", "error: " .. tostring(result.err))
                    check(not exists(OUT .. "/bad-update/pending/ready"), "something was staged")
                end)
                done(res, err)
            end
        )
    end,
}

local function finish()
    local lines, all = {}, true
    for _, r in ipairs(results) do
        lines[#lines + 1] =
            string.format('  {"name": %q, "ok": %s, "error": %q}', r.name, tostring(r.ok), r.err or "")
        all = all and r.ok
    end
    write(OUT .. "/results.json", "[\n" .. table.concat(lines, ",\n") .. "\n]\n")
    if all then
        write(OUT .. "/PASS", "")
    end
    log(all and "all passed" or "FAILED")
    UIManager:quit(0)
end

local function run(i)
    local s = scenarios[i]
    if not s then
        return finish()
    end
    log("scenario", s.name)
    s.run(function(ok, err)
        results[#results + 1] = { name = s.name, ok = ok, err = not ok and tostring(err) or nil }
        log(s.name, ok and "ok" or ("FAIL " .. tostring(err)))
        UIManager:nextTick(function()
            run(i + 1)
        end)
    end)
end

function Test:init()
    if started or not OUT or self.ui.document then
        return
    end
    started = true
    UIManager:scheduleIn(1, function()
        run(1)
    end)
end

return Test
