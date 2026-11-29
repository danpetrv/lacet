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
                        -- The window covers the whole screen whatever the screen's height:
                        -- otherwise what was there before stays under a short one.
                        local h = shell[1]:getSize().h
                        local sh = require("device").screen:getHeight()
                        check(h == sh, id .. ": the window is " .. h .. " high of " .. sh)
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

local function settings_screen()
    return require("pereplet.ui.screens.settings")
end

local function ctx()
    return { app = app(), shell = app().shell }
end

-- The phone's part: open the sign-in link (the mock remembers the PKCE challenge).
local function phone_opens(url)
    local http = require("socket.http")
    local _, code = http.request(url)
    return code
end

scenarios[#scenarios + 1] = {
    name = "signin_bad_code",
    run = function(done)
        app().shell:show("settings")
        check(shows("Войти ›"), "no «Войти ›» in settings")
        settings_screen().actions.sign_in(ctx())
        local screen = app().shell:top()
        local res, err = pcall(function()
            check(
                screen.url and screen.url:find("code_challenge=", 1, true),
                "no sign-in link: " .. tostring(screen.url)
            )
            check(phone_opens(screen.url) == 200, "the mock did not take the link")
            shot("signin-qr")
            screen.submit(ctx(), "zzz999")
        end)
        if not res then
            return done(res, err)
        end
        after(
            function()
                return screen.status == "Код не подошёл"
            end,
            30,
            "no «Код не подошёл»",
            function()
                check(shows("Код не подошёл"), table.concat(texts(app().shell[1]), " | "))
                check(
                    app().providers:get("yandex").account():state() == "signed_out",
                    "signed in with a bad code"
                )
                shot("signin-bad-code")
            end
        )(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "signin_with_code",
    run = function(done)
        local screen = app().shell:top()
        screen.submit(ctx(), " ABC 123 ")
        after(
            function()
                return #app().library:books() == 12 and app().shell.current == "library"
            end,
            40,
            "not signed in, or no library after it",
            function()
                local creds = app().credentials:get("yandex")
                check(creds.access == "mock-access" and creds.refresh == "mock-refresh", "tokens not kept")
                app().shell:show("settings")
                check(
                    shows("Вход выполнен") and shows("Выйти"),
                    table.concat(texts(app().shell[1]), " | ")
                )
                shot("settings-signed-in")
            end
        )(done)
    end,
}

-- Signed in (again) as if by the sign-in screen: the library comes from the mock, covers too.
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
                -- The service's letter sits in the cover's bottom right corner.
                local function covers(w, out)
                    if type(w) ~= "table" then
                        return out
                    end
                    if w.badge then
                        out[#out + 1] = w
                    end
                    for _, c in ipairs(w) do
                        covers(c, out)
                    end
                    return out
                end
                local found = covers(app().shell[1], {})
                check(#found >= 5, "covers with a letter: " .. #found)
                for _, g in ipairs(found) do
                    local size, bsize, off = g:getSize(), g.badge:getSize(), g.badge.overlap_offset
                    check(
                        off and off[1] == size.w - bsize.w and off[2] == size.h - bsize.h,
                        "the letter is not bottom right"
                    )
                end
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
        app().library:close()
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

-- Reading. --------------------------------------------------------------------------------
local function reader()
    return require("apps/reader/readerui").instance
end

local function library_book(id)
    for _, b in ipairs(app().library:books()) do
        if b.id == id then
            return b
        end
    end
end

local function fragment_html(n)
    return reader().document:getHTMLFromXPointer("/body/DocFragment[" .. n .. "]", 0) or ""
end

local function current_fragment()
    return tonumber((reader().document:getXPointer() or ""):match("DocFragment%[(%d+)%]"))
end

local Reading = require("pereplet.ui.screens.reading")

scenarios[#scenarios + 1] = {
    name = "open_book",
    run = function(done)
        -- Slow files: the book opens before the rest of it has come.
        mock("POST", "/test/slow?ms=1500")
        local book = library_book("book-01")
        Reading.open(app(), book)
        -- A second tap while it opens (e-ink is slow, people tap twice): ignored.
        local second = Reading.open(app(), book)
        if second ~= false then
            return done(false, "a second tap while opening was not ignored")
        end
        after(
            function()
                return reader() and reader().document and app().reading_session ~= nil
            end,
            60,
            "the book never opened",
            function()
                check(
                    reader().document.file == app().books:file(book.ref),
                    "file " .. tostring(reader().document.file)
                )
                local n = current_fragment()
                check(
                    fragment_html(n):find("ветер пах солью", 1, true),
                    "not at the first chapter with text: " .. tostring(n)
                )
                check(
                    next(app().books:stubs(book.ref)) ~= nil,
                    "no stubs: the rest came too soon to see them"
                )
                shot("reader-open")
            end
        )(done)
    end,
}

-- The rest arrives while the reader is on chapter 1, right before a stub: the book is rebuilt
-- and reloaded by itself, and stays at chapter 1.
scenarios[#scenarios + 1] = {
    name = "rest_arrives",
    run = function(done)
        mock("POST", "/test/slow?ms=0")
        local ref = library_book("book-01").ref
        local session = app().reading_session
        local ch1 = session:fragment_of("OEBPS/Text/ch 1.xhtml")
        local ch3 = session:fragment_of("OEBPS/Text/ch3.xhtml")
        after(
            function()
                local s = app().reading_session
                return app().books:whole(ref)
                    and s
                    and s ~= session
                    and reader()
                    and reader().document
                    and next(app().books:stubs(ref)) == nil
            end,
            60,
            "the book was not reloaded once whole",
            function()
                local seen = {}
                for n = 1, 8 do
                    local h = fragment_html(n):gsub("<[^>]*>", " "):gsub("%s+", " ")
                    seen[#seen + 1] = n .. "=" .. h:sub(1, 60)
                end
                check(
                    fragment_html(ch3):find("Глава третья", 1, true),
                    "ch3=" .. ch3 .. " " .. table.concat(seen, " | ")
                )
                check(
                    current_fragment() == ch1,
                    "after the reload at fragment " .. tostring(current_fragment())
                )
                shot("reader-whole")
            end
        )(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "back_to_library",
    run = function(done)
        reader():onClose()
        after(
            function()
                return not reader() and UIManager:isWidgetShown(app().shell)
            end,
            30,
            "the library did not come back",
            function()
                check(app().shell.current == "library", "tab " .. tostring(app().shell.current))
                local caption = require("pereplet.ui.kit.cover").caption(library_book("book-01"), app())
                check(caption:find("скачана", 1, true), caption)
            end
        )(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "open_denied",
    run = function(done)
        Reading.last_message = nil
        Reading.open(app(), library_book("book-05"))
        after(
            function()
                return Reading.last_message ~= nil
            end,
            30,
            "no message",
            function()
                check(
                    Reading.last_message
                        == "Эта книга недоступна по вашей подписке",
                    Reading.last_message
                )
                check(not reader(), "a reader opened")
            end
        )(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "serial_not_yet",
    run = function(done)
        Reading.last_message = nil
        Reading.open(app(), library_book("book-12"))
        after(
            function()
                return Reading.last_message ~= nil
            end,
            10,
            "no message",
            function()
                check(
                    Reading.last_message == "Сериалы — в следующих версиях",
                    Reading.last_message
                )
                check(not reader(), "a reader opened")
            end
        )(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "open_offline_whole",
    run = function(done)
        mock("POST", "/test/down")
        Reading.open(app(), library_book("book-01"))
        after(
            function()
                return reader() and reader().document
            end,
            30,
            "a whole book did not open without the service",
            function()
                mock("POST", "/test/up")
                check(fragment_html(1) ~= "", "empty book")
                reader():onClose()
            end
        )(function(ok, err)
            mock("POST", "/test/up")
            if not ok then
                return done(ok, err)
            end
            after(function()
                return not reader() and UIManager:isWidgetShown(app().shell)
            end, 30, "no library after closing", function() end)(done)
        end)
    end,
}

scenarios[#scenarios + 1] = {
    name = "sign_out_clears_library",
    run = function(done)
        local res, err = pcall(function()
            app().shell:show("settings")
            local question = settings_screen().sign_out_question(app().providers:get("yandex"))
            check(question == "Выйти из Яндекс Книг?", question)
            settings_screen().actions.sign_out(ctx(), "yandex", false)
            check(app().providers:get("yandex").account():state() == "signed_out", "still signed in")
            check(app().credentials:get("yandex") == nil, "credentials kept")
            check(#app().library:books() == 0, "books left: " .. #app().library:books())
        end)
        if not res then
            return done(res, err)
        end
        -- The settings repaint on the account event, a moment later.
        after(
            function()
                return shows("Войти ›")
            end,
            5,
            "settings still say signed in",
            function()
                app().shell:show("library")
                check(
                    shows("Войдите в Яндекс Книги в Настройках"),
                    table.concat(texts(app().shell[1]), " | ")
                )
            end
        )(done)
    end,
}

-- Nothing on the device yet: the screen says why, not «Здесь пока пусто».
scenarios[#scenarios + 1] = {
    name = "library_tells_why_empty",
    run = function(done)
        local res, err = pcall(function()
            app().credentials:set("yandex", { expired = true })
            app().shell:show("library")
            check(
                shows("Яндекс Книги: сессия истекла"),
                table.concat(texts(app().shell[1]), " | ")
            )
            check(shows("Войти снова"), "no «Войти снова»")
            shot("library-expired-empty")
            -- Signed in, but the first fetch fails.
            app().credentials:set("yandex", { access = "mock-access", refresh = "mock-refresh" })
            mock("POST", "/test/down")
            app().library:refresh({ force = true })
        end)
        if not res then
            mock("POST", "/test/up")
            return done(res, err)
        end
        after(
            function()
                return app().library:last_error("yandex") ~= nil and not app().library:refreshing()
            end,
            30,
            "the fetch never failed",
            function()
                mock("POST", "/test/up")
                app().shell:show("library")
                check(
                    shows("Не удалось загрузить библиотеку"),
                    table.concat(texts(app().shell[1]), " | ")
                )
                check(shows("Повторить"), "no «Повторить»")
                shot("library-failed-empty")
            end
        )(done)
    end,
}

-- The session ends by itself (the refresh token is refused): the person is told.
scenarios[#scenarios + 1] = {
    name = "session_end_is_announced",
    run = function(done)
        app().credentials:set("yandex", { access = "stale", refresh = "refused" })
        app().shell.last_notice = nil
        app().library:refresh({ force = true })
        after(
            function()
                return app().shell.last_notice ~= nil
            end,
            30,
            "no notice of the ended session",
            function()
                check(
                    app().shell.last_notice
                        == "Яндекс Книги: сессия истекла. Войдите снова в Настройках",
                    tostring(app().shell.last_notice)
                )
                check(app().providers:get("yandex").account():state() == "expired", "not expired")
                -- An expired account can be left without signing in first.
                local dialog = settings_screen().actions.expired_choice(ctx(), "yandex")
                local said = table.concat(texts(dialog), " | ")
                check(said:find("Войти снова", 1, true) and said:find("Выйти", 1, true), said)
                UIManager:close(dialog)
                app().credentials:clear("yandex")
            end
        )(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "check_updates_now",
    run = function(done)
        app().shell:show("settings")
        local answer
        local res, err = pcall(function()
            check(
                shows("Проверить сейчас") and shows("Вкл"),
                table.concat(texts(app().shell[1]), " | ")
            )
            settings_screen().actions.toggle_updates(ctx())
            check(shows("Выкл") and not app().updater:enabled(), "the switch did not turn off")
            settings_screen().actions.toggle_updates(ctx())
            check(app().updater:enabled(), "the switch did not turn back on")
            shot("settings")
            settings_screen().actions.check_now(ctx(), function(text)
                answer = text
            end)
        end)
        if not res then
            return done(res, err)
        end
        after(
            function()
                return answer ~= nil
            end,
            60,
            "no answer from the check",
            function()
                local known = {
                    ["Скачана версия 0.2.0, встанет при перезапуске"] = true,
                    ["Проверка уже идёт"] = true,
                }
                check(known[answer], "answer: " .. tostring(answer))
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
