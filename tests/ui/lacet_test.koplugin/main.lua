-- Drives the real app inside KOReader: runs each scenario, writes results.json and, if all
-- passed, a PASS file into $LACET_TEST_OUT, then quits KOReader.
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")

local OUT = os.getenv("LACET_TEST_OUT")

local Test = WidgetContainer:extend({ name = "lacet_test", is_doc_only = false })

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
    return require("lacet.app.app").instance()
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
        url = os.getenv("LACET_YANDEX_URL") .. path,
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

-- Chains steps: each is function(done) -> calls done(ok, err).
local function steps(list)
    return function(done)
        local function go(i)
            if not list[i] then
                return done(true)
            end
            list[i](function(ok, err)
                if not ok then
                    return done(ok, err)
                end
                go(i + 1)
            end)
        end
        go(1)
    end
end

local function step(fn)
    return function(done)
        done(pcall(fn))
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
                shows("Войдите в Яндекс Книги или Литрес в Настройках"),
                table.concat(texts(app().shell[1]), " | ")
            )
            shot("library-signed-out")
        end)
        done(res, err)
    end,
}

local function settings_screen()
    return require("lacet.ui.screens.settings")
end

-- The settings (in the app window, or in another one) turned to the page that has this text;
-- false if no page has it.
local function settings_to(text, window)
    local shell = window or app().shell
    for page = 1, 6 do
        shell.settings_page = page
        shell:refresh()
        for _, t in ipairs(texts(shell[1])) do
            if t == text then
                return true
            end
        end
    end
    shell.settings_page = 1
    shell:refresh()
    return false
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
            local Shelf = require("lacet.ui.screens.shelf")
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
        local Library = require("lacet.app.library")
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

local Reading = require("lacet.ui.screens.reading")

-- The app's own screens have the status strip at the top, as the reading panels do: the time,
-- Wi-Fi, the battery (as in the old app).
scenarios[#scenarios + 1] = {
    name = "status_strip_on_app_screens",
    run = function(done)
        done(pcall(function()
            local Status = require("lacet.ui.kit.status")
            local shell = app().shell
            local function strip(w)
                if type(w) ~= "table" then
                    return nil
                end
                if w.owner == shell and w.paintTo == Status.paintTo then
                    return w
                end
                for _, c in ipairs(w) do
                    local found = strip(c)
                    if found then
                        return found
                    end
                end
                return nil
            end
            for _, id in ipairs({ "library", "showcase", "search", "settings" }) do
                shell:show(id)
                UIManager:forceRePaint()
                local s = strip(shell)
                check(s, "no status strip on " .. id)
                check(s.dimen.y == 0, id .. ": the strip is not at the top: y " .. tostring(s.dimen.y))
            end
            shell:show("library")
            UIManager:forceRePaint()
            shot("library-status")
        end))
    end,
}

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
        if not (Reading.waiting and Reading.waiting.line:find("Скачиваю книгу", 1, true)) then
            return done(false, "no waiting screen: " .. tostring(Reading.waiting and Reading.waiting.line))
        end
        -- «Читать сейчас» once the first chapters are in: the book with stubs, as before.
        steps({
            after(
                function()
                    return Reading.waiting and Reading.waiting.can_read_now
                end,
                60,
                "«Читать сейчас» never came",
                function()
                    UIManager:forceRePaint()
                    shot("waiting")
                    -- Parts come every moment: the line redraws at most once a second, its box only.
                    local w, dirty = Reading.waiting, {}
                    local set_dirty = UIManager.setDirty
                    UIManager.setDirty = function(self, widget, mode, region)
                        if widget == w then
                            dirty[#dirty + 1] = region or false
                        end
                        return set_dirty(self, widget, mode, region)
                    end
                    for i = 1, 10 do
                        w:set_progress(i, 30)
                    end
                    UIManager.setDirty = set_dirty
                    check(#dirty <= 1, "the waiting screen redrew " .. #dirty .. " times in a row")
                    check(dirty[1] ~= false, "the whole screen refreshed for one line")
                    check(w.line == "Скачиваю книгу… 10 из 30", w.line)
                    Reading.read_now()
                end
            ),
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
            ),
        })(done)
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

-- The reading screen. ------------------------------------------------------------------
local Geom = require("ui/geometry")
local Event = require("ui/event")

local function screen_size()
    local screen = require("device").screen
    return screen:getWidth(), screen:getHeight()
end

local function tap_at(x, y)
    UIManager:forceRePaint()
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap",
        pos = Geom:new({ x = math.floor(x), y = math.floor(y), w = 0, h = 0 }),
        time = require("ui/time").now(),
    }))
    UIManager:forceRePaint()
end

-- Counts the panels asked for, instead of showing them.
local function spy_chrome()
    local view = app().reading_view
    check(view, "no reading view on the book")
    local spy = { n = 0 }
    view.open_panels = function()
        spy.n = spy.n + 1
    end
    return spy
end

local function quick(name, body)
    scenarios[#scenarios + 1] = {
        name = name,
        run = function(done)
            done(pcall(body))
        end,
    }
end

quick("tap_center_opens_chrome", function()
    local W, H = screen_size()
    local spy = spy_chrome()
    local page = reader().document:getCurrentPage()
    tap_at(W / 2, H / 2)
    check(spy.n == 1, "panels asked " .. spy.n .. " times")
    check(reader().document:getCurrentPage() == page, "the page turned")
end)

quick("tap_sides_turn_pages", function()
    local W, H = screen_size()
    spy_chrome()
    local doc = reader().document
    local page = doc:getCurrentPage()
    tap_at(W * 0.9, H / 2)
    check(doc:getCurrentPage() == page + 1, "right third: page " .. doc:getCurrentPage())
    tap_at(W * 0.1, H / 2)
    check(doc:getCurrentPage() == page, "left: page " .. doc:getCurrentPage())
    tap_at(W * 0.9, H / 2)
    tap_at(W * 0.29, H / 2)
    check(doc:getCurrentPage() == page, "between a quarter and a third: page " .. doc:getCurrentPage())
end)

quick("tap_top_opens_chrome", function()
    local W, H = screen_size()
    local spy = spy_chrome()
    tap_at(W * 0.85, H * 0.1)
    check(spy.n == 1, "top: panels asked " .. spy.n .. " times")
end)

quick("tap_corner_bookmarks", function()
    local W, H = screen_size()
    spy_chrome()
    local ui = reader()
    check(not ui.bookmark:isPageBookmarked(), "already bookmarked")
    tap_at(W * 0.97, H * 0.02)
    check(ui.bookmark:isPageBookmarked(), "no bookmark after the tap")
    shot("reader-bookmark")
    tap_at(W * 0.97, H * 0.02)
    check(not ui.bookmark:isPageBookmarked(), "the bookmark stayed")
end)

quick("tap_footer_cycles_progress", function()
    local W, H = screen_size()
    spy_chrome()
    G_reader_settings:saveSetting("lacet_progress", "percent")
    local footer = reader().view.footer
    check(footer:genFooterText():match("^%d+%%$"), "percent: " .. tostring(footer:genFooterText()))
    tap_at(W / 2, H - 3)
    check(
        G_reader_settings:readSetting("lacet_progress") == "page",
        tostring(G_reader_settings:readSetting("lacet_progress"))
    )
    check(footer:genFooterText():match("^%d+$"), "page: " .. tostring(footer:genFooterText()))
    G_reader_settings:saveSetting("lacet_progress", "percent")
end)

quick("tap_link_still_follows", function()
    local spy = spy_chrome()
    local ui = reader()
    ui.rolling:onGotoXPointer("/body/DocFragment[3]")
    UIManager:forceRePaint()
    local link
    for _, l in ipairs(ui.document:getPageLinks() or {}) do
        link = link or l
    end
    check(link, "no link on the chapter's page")
    local page = ui.document:getCurrentPage()
    -- The middle of the link's first line (start_y / end_y are the top of it).
    local seg = link.segments and link.segments[1]
    local x = seg and (seg.x0 + seg.x1) / 2 or (link.start_x + link.end_x) / 2
    local y = seg and (seg.y0 + seg.y1) / 2 or link.start_y + 5
    tap_at(x, y)
    local found = ui.document:getLinkFromPosition({ x = math.floor(x), y = math.floor(y) })
    check(
        spy.n == 0,
        string.format(
            "the panels came instead of the link at %d,%d (document sees a link there: %s)",
            x,
            y,
            tostring(found and found ~= "" and found)
        )
    )
    check(ui.document:getCurrentPage() ~= page, "the link was not followed")
    ui.link:onGoBackLink()
end)

quick("menu_key_opens_chrome", function()
    local spy = spy_chrome()
    reader().menu:onPressMenu()
    check(spy.n == 1, "Menu: panels asked " .. spy.n .. " times")
end)

-- The panels. ---------------------------------------------------------------------------
local function topmost()
    local stack = UIManager._window_stack
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if not w.toast then
            return w
        end
    end
end

local function says(widget, text)
    for _, t in ipairs(texts(widget)) do
        if t == text then
            return true
        end
    end
    return false
end

local function open_chrome()
    app().reading_view.open_panels = nil -- back to the real panels after the spies
    app().reading_view:panels()
    UIManager:forceRePaint()
    local chrome = topmost()
    check(chrome and chrome.name == "LacetChrome", "no panels: " .. tostring(chrome and chrome.name))
    return chrome
end

quick("chrome_layout", function()
    local W, H = screen_size()
    app().reading_view.open_panels = nil -- the real panels, after the spies
    tap_at(W / 2, H / 2)
    local chrome = topmost()
    check(chrome and chrome.name == "LacetChrome", "a tap in the middle did not bring the panels")
    for _, t in ipairs({
        "Оглавление",
        "Заметки",
        "Поиск",
        "Текст",
        "Маяк на краю карты",
        "Тестовый Автор",
    }) do
        check(says(chrome, t), "no «" .. t .. "» in " .. table.concat(texts(chrome), " | "))
    end
    local found
    for _, t in ipairs(texts(chrome)) do
        found = found or t:match("^%d+%% от всей книги$")
    end
    check(found, "no «N% от всей книги»")
    -- «⋯» for the menu, as in the Yandex Books app.
    local function icons(w, out)
        if type(w) == "table" then
            if w.name and w.size and w.callback then
                out[#out + 1] = w.name
            end
            for _, c in ipairs(w) do
                icons(c, out)
            end
        end
        return out
    end
    local names = table.concat(icons(chrome, {}), ",")
    check(names:find("ellipsis", 1, true) and not names:find("menu", 1, true), "icons: " .. names)
    shot("reader-chrome")
    tap_at(W / 2, H / 2) -- between the panels: they go
    check(topmost() ~= chrome, "the panels stayed after a tap on the page")
end)

quick("chrome_menu_bookmark", function()
    local chrome = open_chrome()
    chrome:show_menu()
    UIManager:forceRePaint()
    local menu = topmost()
    check(
        says(menu, "Поставить закладку")
            and says(menu, "Перейти на страницу")
            and says(menu, "Настройки"),
        "menu: " .. table.concat(texts(menu), " | ")
    )
    shot("reader-menu")
    UIManager:close(menu)
    chrome:menu_action("bookmark")
    check(reader().bookmark:isPageBookmarked(), "not bookmarked")
    reader().bookmark:onToggleBookmark()
end)

quick("chrome_slider_jumps", function()
    local chrome = open_chrome()
    local doc = reader().document
    local before = doc:getCurrentPage()
    chrome:jump(0.9)
    check(doc:getCurrentPage() > before, "the slider did not move the book: " .. doc:getCurrentPage())
    chrome:jump(0)
    check(doc:getCurrentPage() <= 2, "back to the start: page " .. doc:getCurrentPage())
    chrome:close()
end)

quick("chrome_settings_window", function()
    local chrome = open_chrome()
    chrome:menu_action("settings")
    UIManager:forceRePaint()
    local window = topmost()
    check(window and window.name == "LacetWindow", "no settings window: " .. tostring(window and window.name))
    local ok = says(window, "Настройки") and settings_to("Проверить сейчас", window)
    if not ok then
        window:close()
    end
    check(ok, table.concat(texts(window), " | "))
    shot("reader-settings")
    window:close()
    check(topmost() ~= window, "the window stayed")
end)

-- The clock in the status strip goes on while a panel stays open.
quick("status_clock_ticks", function()
    local Status = require("lacet.ui.kit.status")
    local chrome = open_chrome()
    UIManager:forceRePaint()
    check(Status.tick_now() >= 1, "the open panel's clock is not repainted")
    chrome:close()
    UIManager:forceRePaint()
    check(Status.tick_now() == 0, "a closed panel's clock is still repainted")
end)

quick("toc_opens_and_jumps", function()
    app().reading_view:show_toc()
    UIManager:forceRePaint()
    local toc = topmost()
    check(toc and toc.name == "LacetToc", "no table of contents: " .. tostring(toc and toc.name))
    for _, t in ipairs({
        "Оглавление",
        "Глава первая. Берег",
        "Глава третья. Огонь",
    }) do
        check(says(toc, t), "no «" .. t .. "» in " .. table.concat(texts(toc), " | "))
    end
    shot("reader-toc")
    -- A long title takes two lines, and what does not fit ends with «…».
    local long
    local function find(w)
        if type(w) ~= "table" then
            return
        end
        if
            w.text
            and type(w.text) == "string"
            and w.text:find("^Глава четвёртая")
            and w.getSize
        then
            long = w
        end
        for _, c in ipairs(w) do
            find(c)
        end
    end
    find(toc)
    check(long, "no row of chapter 4")
    check(long:getSize().h >= 2 * require("lacet.ui.kit.base").px(18), "chapter 4 is on one line")
    check(long.height_overflow_show_ellipsis == true, "no ellipsis for a title that does not fit")
    local ch3
    for i, row in ipairs(toc.rows) do
        if row.title == "Глава третья. Огонь" then
            ch3 = i
        end
    end
    toc:choose(ch3)
    check(topmost() ~= toc, "the table of contents stayed")
    check(current_fragment() == 5, "not at chapter 3: fragment " .. tostring(current_fragment()))
end)

quick("notes_list_and_delete", function()
    local ui = reader()
    local annotations = ui.annotation.annotations
    while #annotations > 0 do
        ui.bookmark:removeItemByIndex(1)
    end
    ui.rolling:onGotoXPointer("/body/DocFragment[2]")
    ui.bookmark:onToggleBookmark()
    ui.rolling:onGotoXPointer("/body/DocFragment[3]")
    ui.bookmark:onToggleBookmark()
    check(#annotations == 2, "two bookmarks: " .. #annotations)
    app().reading_view:show_notes()
    UIManager:forceRePaint()
    local notes = topmost()
    check(notes and notes.name == "LacetNotes", "no notes: " .. tostring(notes and notes.name))
    check(says(notes, "Заметки"), table.concat(texts(notes), " | "))
    local pages = 0
    for _, t in ipairs(texts(notes)) do
        pages = pages + (t:find("стр. %d+") and 1 or 0)
    end
    check(pages == 2, "rows with a page: " .. pages .. " in " .. table.concat(texts(notes), " | "))
    shot("reader-notes")
    notes:remove(1, false)
    check(#annotations == 1, "after the delete: " .. #annotations)
    notes:close()
    ui.bookmark:removeItemByIndex(1)
end)

-- A highlight shows the highlighted text, its note (if any) under it: as in the old app.
quick("notes_show_text_and_note", function()
    local ui = reader()
    local annotations = ui.annotation.annotations
    while #annotations > 0 do
        ui.bookmark:removeItemByIndex(1)
    end
    local xp = "/body/DocFragment[2]/body/p[1]/text().0"
    annotations[1] = {
        drawer = "lighten",
        text = "Ветер пах солью",
        note = "Моя заметка",
        chapter = "Глава первая",
        pageno = 3,
        page = xp,
        pos0 = xp,
        pos1 = xp,
    }
    annotations[2] = {
        drawer = "lighten",
        text = "Без заметки",
        chapter = "Глава первая",
        pageno = 4,
        page = xp,
        pos0 = xp,
        pos1 = xp,
    }
    app().reading_view:show_notes()
    UIManager:forceRePaint()
    local notes = topmost()
    local all = texts(notes)
    local seen = {}
    for _, t in ipairs(all) do
        seen[t] = true
    end
    check(seen["Ветер пах солью"], "no highlighted text: " .. table.concat(all, " | "))
    check(seen["Моя заметка"], "no note under it: " .. table.concat(all, " | "))
    check(
        seen["Без заметки"],
        "no text of the highlight without a note: " .. table.concat(all, " | ")
    )
    shot("reader-notes-text")
    notes:close()
    annotations[2], annotations[1] = nil, nil
end)

local function open_text_panel()
    app().reading_view:show_text_panel()
    UIManager:forceRePaint()
    local panel = topmost()
    check(panel and panel.name == "LacetTextPanel", "no «Аа»: " .. tostring(panel and panel.name))
    return panel
end

quick("text_panel_size_and_font", function()
    local ui = reader()
    local panel = open_text_panel()
    check(says(panel, "ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ"), table.concat(texts(panel), " | "))
    shot("reader-text-panel")
    local size = ui.document.configurable.font_size
    panel:step_size(1)
    check(
        ui.document.configurable.font_size == size + 1,
        "size " .. tostring(ui.document.configurable.font_size)
    )
    panel:step_size(-1)
    local face = ui.font.font_face
    panel:step_font(1)
    check(ui.font.font_face ~= face, "the font stayed " .. tostring(face))
    panel:step_font(-1)
    check(ui.font.font_face == face, "the font did not come back: " .. tostring(ui.font.font_face))
    panel:set_spacing(3)
    check(
        ui.document.configurable.line_spacing == 130,
        "spacing " .. tostring(ui.document.configurable.line_spacing)
    )
    panel:set_spacing(2)
    panel:set_margins(3)
    check(
        ui.document.configurable.h_page_margins[1] == 35,
        "margins " .. tostring(ui.document.configurable.h_page_margins[1])
    )
    panel:set_margins(2)
    panel:close()
end)

quick("text_panel_more_page", function()
    local Style = require("lacet.reader.style")
    local panel = open_text_panel()
    panel:show_more()
    for _, t in ipairs({
        "Выравнивание",
        "Переносы",
        "Листание",
        "Экран",
        "НАЗАД",
        "ПАНЕЛЬ KOREADER",
        "МЕНЮ KOREADER",
    }) do
        check(says(panel, t), "no «" .. t .. "» in " .. table.concat(texts(panel), " | "))
    end
    panel:set_alignment("left")
    check(Style.alignment(reader()) == "left", "align " .. Style.alignment(reader()))
    shot("reader-text-more")
    panel:set_alignment("book")
    check(Style.alignment(reader()) == "book", "align " .. Style.alignment(reader()))
    panel:set_hyphenation(false)
    check(not Style.hyphenation(reader()), "hyphenation still on")
    panel:set_hyphenation(true)
    panel:set_page_turns("top_bottom")
    check(Style.page_turns() == "top_bottom", "page turns " .. Style.page_turns())
    panel:set_page_turns("sides")
    panel:show_main()
    check(says(panel, "ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ"), "not back on the first page")
    panel:close()
end)

quick("text_panel_no_light", function()
    local Device = require("device")
    local panel = open_text_panel()
    check(panel.light_shown == (Device:hasFrontlight() and true or false), "light row vs the device")
    check(panel.warmth_shown == (Device:hasNaturalLight() and true or false), "warmth row vs the device")
    panel:close()
end)

quick("text_panel_landscape", function()
    local Device = require("device")
    local panel = open_text_panel()
    panel:show_more()
    panel:set_rotation(1)
    UIManager:forceRePaint()
    local W = Device.screen:getWidth()
    check(W > Device.screen:getHeight(), "the screen did not turn")
    panel = open_text_panel()
    check(panel[1]:getSize().w <= W, "the panel is wider than the turned screen")
    shot("reader-text-landscape")
    panel:show_more()
    panel:set_rotation(0)
    UIManager:forceRePaint()
    check(Device.screen:getWidth() < Device.screen:getHeight(), "the screen did not turn back")
    local top = topmost()
    if top and top.name == "LacetTextPanel" then
        top:close()
    end
end)

quick("zones_after_rotation", function()
    local Style = require("lacet.reader.style")
    local Device = require("device")
    local view = app().reading_view
    view.open_panels = function() end
    Style.set_rotation(reader(), 1)
    UIManager:forceRePaint()
    local W, H = screen_size()
    check(W > H, "not turned")
    local footer_h = math.max(
        reader().view.footer:getHeight() + Device.screen:scaleBySize(12),
        Device.screen:scaleBySize(44)
    )
    local progress
    for _, z in ipairs(view.layout) do
        if z.id == "progress" then
            progress = z
        end
    end
    check(
        math.abs(progress.h * H - footer_h) < 2,
        "the progress band is " .. progress.h * H .. " px, wanted " .. footer_h
    )
    -- The last line of text turns the page, the band under it changes the progress.
    local page = reader().document:getCurrentPage()
    tap_at(W * 0.9, H - footer_h - Device.screen:scaleBySize(20))
    check(reader().document:getCurrentPage() == page + 1, "a tap above the band did not turn the page")
    reader().rolling:onGotoViewRel(-1)
    Style.set_rotation(reader(), 0)
    UIManager:forceRePaint()
    view.open_panels = nil
end)

quick("reload_closes_overlays", function()
    local view = app().reading_view
    view:panels()
    view:show_toc()
    UIManager:forceRePaint()
    local toc = topmost()
    check(toc and toc.name == "LacetToc", "no table of contents")
    view:close() -- what a reload or closing the book does
    check(not UIManager:isWidgetShown(toc), "the table of contents stayed over the book")
    -- A new view for the book still open, as after a reload.
    app().reading_view =
        require("lacet.reader.view").attach(reader(), { app = app(), session = app().reading_session })
end)

quick("slider_swipe", function()
    local chrome = open_chrome()
    local doc = reader().document
    local before = doc:getCurrentPage()
    UIManager:forceRePaint()
    local d = chrome.slider.dimen
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "swipe",
        direction = "east",
        distance = math.floor(d.w * 0.8),
        pos = Geom:new({ x = d.x + 5, y = d.y + math.floor(d.h / 2), w = 0, h = 0 }),
        time = require("ui/time").now(),
    }))
    UIManager:forceRePaint()
    check(doc:getCurrentPage() > before, "a swipe along the slider did not move the book")
    check(UIManager:isWidgetShown(chrome), "the swipe put the panels away")
    chrome:jump(0)
    chrome:close()
end)

quick("text_panel_without_light", function()
    local Device = require("device")
    local has, natural = Device.hasFrontlight, Device.hasNaturalLight
    Device.hasFrontlight = function()
        return false
    end
    Device.hasNaturalLight = function()
        return false
    end
    local ok, err = pcall(function()
        local panel = open_text_panel()
        check(
            panel.light_shown == false and panel.warmth_shown == false,
            "light rows on a Kindle without light"
        )
        panel:close()
    end)
    Device.hasFrontlight, Device.hasNaturalLight = has, natural
    check(ok, tostring(err))
end)

quick("power_over_a_book_closes_it_first", function()
    local Window = require("lacet.ui.window")
    local order = {}
    local ui = reader()
    local close, quit = ui.onClose, app().shell.close_app
    ui.onClose = function()
        order[#order + 1] = "book"
    end
    app().shell.close_app = function()
        order[#order + 1] = "app"
    end
    local w = Window:new({ app = app(), screen = require("lacet.ui.screens.settings") })
    UIManager:show(w)
    w:close_app()
    ui.onClose, app().shell.close_app = close, quit
    check(table.concat(order, ",") == "book,app", "order: " .. table.concat(order, ","))
end)

-- Sleep, the reading settings, the shade. -----------------------------------------------------
local Screensaver = require("ui/screensaver")
local lfs = require("libs/libkoreader-lfs")

-- Saves KOReader's and our settings that a scenario changes, and puts them back.
local function keeping(keys, body)
    local was = {}
    for _, k in ipairs(keys) do
        was[k] = G_reader_settings:readSetting(k)
    end
    local ok, err = pcall(body)
    for _, k in ipairs(keys) do
        if was[k] == nil then
            G_reader_settings:delSetting(k)
        else
            G_reader_settings:saveSetting(k, was[k])
        end
    end
    check(ok, tostring(err))
end

local SLEEP_KEYS = {
    "lacet_sleep_screen",
    "lacet_sleep_cover_fit",
    "lacet_sleep_cover_crop",
    "lacet_last_cover",
}

-- KOReader's sleep, as the device would go through it: setup, show, then waking.
local function sleep_and_wake(name)
    Screensaver:setup()
    local seen = {
        type = Screensaver.screensaver_type,
        image = Screensaver.image,
        file = Screensaver.image_file,
    }
    if seen.image then
        seen.w, seen.h = seen.image:getWidth(), seen.image:getHeight()
    end
    Screensaver:show()
    UIManager:forceRePaint()
    if name then
        shot(name)
    end
    Screensaver:close()
    UIManager:forceRePaint()
    check(not require("device").screen_saver_mode, "still in screen saver mode after waking")
    return seen
end

scenarios[#scenarios + 1] = {
    name = "sleep_cover_is_the_big_one",
    run = after(
        function()
            local c = G_reader_settings:readSetting("lacet_last_cover")
            return c and c:match("%.full%.png$")
        end,
        30,
        "the opened book's big cover never became the sleep cover",
        function()
            check(
                G_reader_settings:readSetting("lacet_last_cover")
                    == app().covers:full_path(library_book("book-01")),
                "not this book's"
            )
        end
    ),
}

quick("sleep_cover_fill", function()
    keeping(SLEEP_KEYS, function()
        G_reader_settings:saveSetting("lacet_sleep_screen", "cover")
        G_reader_settings:saveSetting("lacet_sleep_cover_fit", "fill")
        G_reader_settings:saveSetting("lacet_sleep_cover_crop", "bottom")
        local W, H = screen_size()
        local seen = sleep_and_wake("sleep-cover-fill")
        check(seen.type == "cover", "type " .. tostring(seen.type))
        check(seen.image ~= nil, "no picture made for the screen")
        check(seen.w == W and seen.h == H, "the picture is " .. tostring(seen.w) .. "x" .. tostring(seen.h))
        check(G_reader_settings:readSetting("screensaver_type") == "document_cover", "KOReader's type")
        check(G_reader_settings:isFalse("screensaver_stretch_images"), "stretched")
        -- Stretched: KOReader's own picture from the file, to the whole screen.
        G_reader_settings:saveSetting("lacet_sleep_cover_fit", "stretch")
        seen = sleep_and_wake("sleep-cover-stretch")
        check(
            seen.type == "cover" and seen.file == G_reader_settings:readSetting("lacet_last_cover"),
            "no stretched cover"
        )
        check(G_reader_settings:isTrue("screensaver_stretch_images"), "not stretched")
        check(G_reader_settings:hasNot("screensaver_stretch_limit_percentage"), "a stretch limit")
    end)
end)

quick("sleep_cover_broken", function()
    keeping(SLEEP_KEYS, function()
        local path = OUT .. "/broken-cover.jpg"
        write(path, "\255\216\255 not a picture at all")
        G_reader_settings:saveSetting("lacet_last_cover", path)
        G_reader_settings:saveSetting("lacet_sleep_screen", "cover")
        G_reader_settings:saveSetting("lacet_sleep_cover_fit", "fill")
        local seen = sleep_and_wake()
        check(seen.type == "disable", "type " .. tostring(seen.type))
        -- Gone from the disk: the same.
        G_reader_settings:saveSetting("lacet_last_cover", OUT .. "/no-such-cover.jpg")
        G_reader_settings:saveSetting("lacet_sleep_cover_fit", "stretch")
        seen = sleep_and_wake()
        check(seen.type == "disable", "gone: type " .. tostring(seen.type))
    end)
end)

quick("sleep_own_picture", function()
    keeping(SLEEP_KEYS, function()
        local dir = app().sleep.own_dir
        check(lfs.attributes(dir, "mode") == "directory", "no folder " .. tostring(dir))
        local f = assert(io.open("resources/koreader.png", "rb"))
        local png = f:read("*a")
        f:close()
        write(dir .. "/mine.png", png)
        -- A newer file macOS leaves beside it: not a picture.
        write(dir .. "/._mine.png", "AppleDouble")
        lfs.touch(dir .. "/mine.png", os.time() - 60)
        G_reader_settings:saveSetting("lacet_sleep_screen", "own")
        local seen = sleep_and_wake("sleep-own")
        check(
            G_reader_settings:readSetting("screensaver_document_cover") == dir .. "/mine.png",
            "document_cover " .. tostring(G_reader_settings:readSetting("screensaver_document_cover"))
        )
        check(seen.type == "cover" and seen.file == dir .. "/mine.png", "type " .. tostring(seen.type))
        os.remove(dir .. "/mine.png")
        os.remove(dir .. "/._mine.png")
        -- The folder empty: the book's cover.
        sleep_and_wake()
        check(
            G_reader_settings:readSetting("screensaver_document_cover")
                == G_reader_settings:readSetting("lacet_last_cover"),
            "not the book's cover with the folder empty"
        )
        G_reader_settings:saveSetting("lacet_sleep_screen", "page")
        seen = sleep_and_wake()
        check(seen.type == "disable", "page: type " .. tostring(seen.type))
    end)
end)

quick("sleep_cover_fill_landscape", function()
    keeping(SLEEP_KEYS, function()
        local Style = require("lacet.reader.style")
        G_reader_settings:saveSetting("lacet_sleep_screen", "cover")
        G_reader_settings:saveSetting("lacet_sleep_cover_fit", "fill")
        Style.set_rotation(reader(), 1)
        UIManager:forceRePaint()
        local W, H = screen_size()
        -- KOReader turns the screen upright for a picture: the picture is made for that.
        local ok, seen = pcall(sleep_and_wake, "sleep-cover-landscape")
        Style.set_rotation(reader(), 0)
        UIManager:forceRePaint()
        check(ok, tostring(seen))
        check(W > H, "the screen did not turn")
        check(
            seen.w == H and seen.h == W,
            "the picture is "
                .. tostring(seen.w)
                .. "x"
                .. tostring(seen.h)
                .. " for an upright "
                .. H
                .. "x"
                .. W
        )
    end)
end)

quick("sleep_own_picture_transparent", function()
    keeping(SLEEP_KEYS, function()
        -- Grey with alpha: clear all round, a black block in the middle.
        local ffi = require("ffi")
        local path = app().sleep.own_dir .. "/clear.png"
        local pw, ph = 300, 400
        local mem = ffi.new("uint8_t[?]", pw * ph * 2)
        for y = 0, ph - 1 do
            for x = 0, pw - 1 do
                local i = (y * pw + x) * 2
                mem[i] = 0
                mem[i + 1] = (x >= 100 and x < 200 and y >= 100 and y < 300) and 255 or 0
            end
        end
        require("ffi/png").encodeToFile(path, mem, pw, ph, 2)
        G_reader_settings:saveSetting("lacet_sleep_screen", "own")
        local screen = require("device").screen
        Screensaver:setup()
        Screensaver:show()
        UIManager:forceRePaint()
        local W, H = screen_size()
        local corner = screen.bb:getPixel(5, 5):getColor8().a
        local middle = screen.bb:getPixel(math.floor(W / 2), math.floor(H / 2)):getColor8().a
        shot("sleep-own-transparent")
        Screensaver:close()
        UIManager:forceRePaint()
        os.remove(path)
        check(middle < 64, "the picture is not there: " .. middle)
        check(corner > 192, "where the picture is clear the screen is not white: " .. corner)
    end)
end)

-- The settings over the book.
local function settings_window()
    local Window = require("lacet.ui.window")
    local w = Window:new({ app = app(), screen = settings_screen() })
    UIManager:show(w)
    UIManager:forceRePaint()
    return w, { app = app(), shell = w }
end

-- The innermost widget with a callback that shows this text.
local function tappable(widget, text)
    local found
    local function walk(w)
        if type(w) ~= "table" then
            return
        end
        if type(w.callback) == "function" and says(w, text) then
            found = w
        end
        for _, child in ipairs(w) do
            walk(child)
        end
    end
    walk(widget)
    return found
end

-- A row of the settings tapped, then a value picked in the list it opens.
local function choose(window, row, value)
    check(settings_to(row, window), "no row «" .. row .. "»")
    local r = tappable(window[1], row)
    check(r, "row «" .. row .. "» does not take a tap")
    r.callback()
    UIManager:forceRePaint()
    local dialog = topmost()
    check(dialog and dialog ~= window, "no list for «" .. row .. "»")
    local b = tappable(dialog, value)
    check(b, "no «" .. value .. "» in " .. table.concat(texts(dialog), " | "))
    b.callback()
    UIManager:forceRePaint()
    check(topmost() == window, "the list stayed")
end

-- «Обложка ярлыка»: the shortcut among the books becomes «Книги» and back, at once; a removed
-- shortcut is not made again.
quick("settings_shortcut_cover", function()
    keeping({ "lacet_shortcut" }, function()
        local Shortcut = require("lacet.platform.shortcut")
        local dir = os.tmpname()
        os.remove(dir)
        local from, documents = dir .. "/launcher", dir .. "/documents"
        os.execute("mkdir -p '" .. from .. "' '" .. documents .. "'")
        local function put(path, text)
            local f = assert(io.open(path, "w"))
            f:write(text)
            f:close()
        end
        local function got(path)
            local f = io.open(path)
            if not f then
                return nil
            end
            local text = f:read("*a")
            f:close()
            return text
        end
        put(from .. "/lacet.sh", "# Name: Ляссе")
        put(from .. "/lacet-books.sh", "# Name: Книги")
        put(documents .. "/lacet.sh", "# Name: Ляссе")
        local before = app().shortcut
        app().shortcut = Shortcut.new({
            from = from,
            documents = documents,
            fs = require("lacet.infra.fs").new(),
            settings = G_reader_settings,
        })
        local w = settings_window()
        local ok, err = pcall(function()
            choose(w, "Обложка ярлыка", "Книги")
            check(got(documents .. "/lacet.sh") == "# Name: Книги", "the shortcut did not change")
            check(G_reader_settings:readSetting("lacet_shortcut") == "books", "the choice is not kept")
            choose(w, "Обложка ярлыка", "Ляссе")
            check(got(documents .. "/lacet.sh") == "# Name: Ляссе", "not back to «Ляссе»")
        end)
        UIManager:close(w)
        app().shortcut = before
        os.execute("rm -rf '" .. dir .. "'")
        check(ok, err)
    end)
end)

quick("settings_reading_rows", function()
    keeping({ "full_refresh_count", "night_full_refresh_count", "night_mode" }, function()
        local w, c = settings_window()
        local ok, err = pcall(function()
            for _, t in ipairs({
                "ЧТЕНИЕ",
                "Часы на странице",
                "Тёмная тема",
                "Обновление экрана",
            }) do
                check(settings_to(t, w), "no «" .. t .. "»")
            end
            choose(w, "Обновление экрана", "Каждые 12 страниц")
            check(G_reader_settings:readSetting("full_refresh_count") == 12, "full_refresh_count")
            check(
                UIManager.FULL_REFRESH_COUNT == 12,
                "KOReader's rate " .. tostring(UIManager.FULL_REFRESH_COUNT)
            )
            check(settings_to("Каждые 12 страниц ›", w), "the row does not say it")
            choose(w, "Обновление экрана", "Каждую главу")
            check(G_reader_settings:readSetting("full_refresh_count") == -1, "chapter")
            settings_screen().actions.set_refresh(c, 6)
            local night = G_reader_settings:isTrue("night_mode")
            settings_screen().actions.toggle_dark(c)
            UIManager:forceRePaint()
            check(G_reader_settings:isTrue("night_mode") == not night, "the dark theme did not change once")
            shot("settings-dark")
            settings_screen().actions.toggle_dark(c)
            UIManager:forceRePaint()
            check(G_reader_settings:isTrue("night_mode") == night, "the dark theme did not come back")
        end)
        w:close()
        check(ok, tostring(err))
    end)
end)

quick("settings_sleep_rows", function()
    keeping({
        "lacet_sleep_screen",
        "lacet_sleep_cover_fit",
        "lacet_sleep_cover_crop",
        "auto_suspend_timeout_seconds",
    }, function()
        local w = settings_window()
        local ok, err = pcall(function()
            G_reader_settings:saveSetting("lacet_sleep_cover_fit", "stretch")
            w:refresh()
            check(settings_to("СОН", w), "no «СОН»")
            check(
                not settings_to("Обрезать", w),
                "«Обрезать» without «На весь экран»"
            )
            choose(w, "Обложка", "На весь экран")
            check(G_reader_settings:readSetting("lacet_sleep_cover_fit") == "fill", "fit")
            check(G_reader_settings:isFalse("screensaver_stretch_images"), "KOReader's keys not written")
            check(
                settings_to("Обрезать", w),
                "no «Обрезать» with «На весь экран»"
            )
            -- On whatever page it lands, its section's heading is over it.
            check(says(w, "СОН"), "«Обрезать» without «СОН» over it")
            shot("settings-sleep")
            choose(w, "Обрезать", "Только сверху")
            check(G_reader_settings:readSetting("lacet_sleep_cover_crop") == "top", "crop")
            choose(w, "Заставка", "Текущая страница")
            check(G_reader_settings:readSetting("lacet_sleep_screen") == "page", "screen")
            check(G_reader_settings:readSetting("screensaver_type") == "disable", "KOReader's type")
            choose(w, "Уходить в сон через", "5 мин")
            check(G_reader_settings:readSetting("auto_suspend_timeout_seconds") == 300, "seconds")
            local a = reader().autosuspend
            if a then
                check(a.auto_suspend_timeout_seconds == 300, "autosuspend kept its old timeout")
            end
            check(settings_to("5 мин ›", w), "the row does not say 5 мин")
        end)
        w:close()
        check(ok, tostring(err))
    end)
end)

-- Whether the clock in the top margin draws anything.
local function clock_ink()
    local Blitbuffer = require("ffi/blitbuffer")
    local W = screen_size()
    local h = app().reading_view:top_margin()
    local bb = Blitbuffer.new(W, h, Blitbuffer.TYPE_BB8)
    bb:fill(Blitbuffer.COLOR_WHITE)
    reader().view.view_modules.lacet_time:paintTo(bb, 0, 0)
    local dark = 0
    for y = 0, h - 1 do
        for x = 0, W - 1 do
            if bb:getPixel(x, y):getColor8().a < 128 then
                dark = dark + 1
            end
        end
    end
    bb:free()
    return dark
end

quick("clock_off_hides_time", function()
    keeping({ "lacet_reading_clock" }, function()
        local c = { app = app() }
        check(clock_ink() > 0, "no clock to begin with")
        settings_screen().actions.set_clock(c, false)
        check(clock_ink() == 0, "the clock is still drawn")
        settings_screen().actions.set_clock(c, true)
        check(clock_ink() > 0, "the clock did not come back")
    end)
end)

-- A swipe down from the middle of the screen.
local function swipe_down()
    local W, H = screen_size()
    UIManager:forceRePaint()
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "swipe",
        direction = "south",
        distance = math.floor(H * 0.3),
        pos = Geom:new({ x = math.floor(W / 2), y = math.floor(H * 0.3), w = 0, h = 0 }),
        time = require("ui/time").now(),
    }))
    UIManager:forceRePaint()
end

local function shades()
    local n = 0
    for _, e in ipairs(UIManager._window_stack) do
        if e.widget.name == "LacetShade" then
            n = n + 1
        end
    end
    return n
end

local function close_shades()
    for i = #UIManager._window_stack, 1, -1 do
        local w = UIManager._window_stack[i].widget
        if w.name == "LacetShade" then
            w:close()
        end
    end
    UIManager:forceRePaint()
end

quick("shade_opens_on_swipe_in_book", function()
    swipe_down()
    local shade = topmost()
    check(shade and shade.name == "LacetShade", "no shade: " .. tostring(shade and shade.name))
    for _, t in ipairs({
        "Авиарежим",
        "Wi‑Fi",
        "Тёмная тема",
        "Синхр.",
        "Все настройки",
    }) do
        check(says(shade, t), "no «" .. t .. "» in " .. table.concat(texts(shade), " | "))
    end
    shot("shade-book")
    -- Over itself: no second one.
    swipe_down()
    check(shades() == 1, shades() .. " shades")
    close_shades()
end)

quick("shade_dark_tile", function()
    keeping({ "night_mode" }, function()
        swipe_down()
        local shade = topmost()
        check(shade and shade.name == "LacetShade", "no shade")
        local night = G_reader_settings:isTrue("night_mode")
        shade:tap("dark")
        UIManager:forceRePaint()
        check(G_reader_settings:isTrue("night_mode") == not night, "the dark theme did not change")
        check(shade.state.dark == not night, "the tile does not show it")
        shot("shade-dark")
        shade:tap("dark")
        UIManager:forceRePaint()
        check(G_reader_settings:isTrue("night_mode") == night, "the dark theme did not come back")
        -- Airplane mode, over a network that is only pretended (the mock must stay reachable):
        -- Wi-Fi goes off through KOReader first, then the tile is lit.
        local net = { on = true, offs = 0 }
        function net:isWifiOn()
            return self.on
        end
        function net:toggleWifiOff(cb)
            self.on, self.offs = false, self.offs + 1
            cb()
        end
        local radio = shade.radio
        shade.radio = require("lacet.platform.radio").new({ lipc = false, net = net })
        shade:rebuild()
        local ok, err = pcall(function()
            check(shade.state.wifi and not shade.state.airplane, "the tiles before")
            shade:tap("airplane")
            check(net.offs == 1, "Wi-Fi was not turned off through KOReader")
            check(shade.state.airplane and not shade.state.wifi, "the tiles after")
            shade:tap("airplane")
            check(not shade.state.airplane, "airplane mode stayed")
        end)
        shade.radio = radio
        close_shades()
        check(ok, tostring(err))
    end)
end)

quick("shade_settings_tile", function()
    swipe_down()
    local shade = topmost()
    check(shade and shade.name == "LacetShade", "no shade")
    shade:tap("settings")
    UIManager:forceRePaint()
    check(shades() == 0, "the shade stayed")
    local w = topmost()
    check(w and w.name == "LacetWindow", "no settings over the book: " .. tostring(w and w.name))
    w:close()
    UIManager:forceRePaint()
end)

quick("shade_not_over_keyboard", function()
    -- The keyboard up: its keys take swipes.
    local InputDialog = require("ui/widget/inputdialog")
    local input = InputDialog:new({ title = "Поиск", input = "" })
    UIManager:show(input)
    input:onShowKeyboard()
    UIManager:forceRePaint()
    swipe_down()
    local n = shades()
    UIManager:close(input)
    UIManager:forceRePaint()
    check(n == 0, "a shade over the keyboard")
    -- Asleep: nothing.
    local Device = require("device")
    Device.screen_saver_mode = true
    swipe_down()
    Device.screen_saver_mode = false
    n = shades()
    close_shades()
    check(n == 0, "a shade over the sleep screen")
end)

-- Our black-and-white icons, painted in the dark theme: none may sit in a box of its own (the
-- screen inverts them with everything else; inverted twice, they turn into white squares).
local function boxed_icons(widget)
    local Blitbuffer = require("ffi/blitbuffer")
    local W, H = screen_size()
    local bb = Blitbuffer.new(W, H, Blitbuffer.TYPE_BB8)
    bb:fill(Blitbuffer.COLOR_WHITE)
    widget:paintTo(bb, 0, 0)
    local boxed = {}
    local function walk(w)
        if type(w) ~= "table" then
            return
        end
        if
            type(w.file) == "string"
            and w.file:match("%.svg$")
            and w.dimen
            and w.dimen.x
            and w.dimen.x >= 2
        then
            local x, y = w.dimen.x, w.dimen.y
            local inside = bb:getPixel(x, y):getColor8().a
            local beside = bb:getPixel(x - 2, y):getColor8().a
            if math.abs(inside - beside) > 64 then
                boxed[#boxed + 1] = w.file:match("[^/]*$")
            end
        end
        for _, child in ipairs(w) do
            walk(child)
        end
        if type(w.image) == "table" then
            walk(w.image)
        end
    end
    walk(widget)
    bb:free()
    return boxed
end

quick("dark_theme_icons_not_boxed", function()
    local c = { app = app() }
    local night = G_reader_settings:isTrue("night_mode")
    if not night then
        settings_screen().actions.toggle_dark(c)
    end
    local ok, err = pcall(function()
        swipe_down()
        local shade = topmost()
        check(shade and shade.name == "LacetShade", "no shade")
        local boxed = boxed_icons(shade)
        close_shades()
        check(#boxed == 0, "boxed in the shade: " .. table.concat(boxed, ", "))
        local w = settings_window()
        boxed = boxed_icons(w)
        w:close()
        check(#boxed == 0, "boxed in the settings: " .. table.concat(boxed, ", "))
    end)
    if not night then
        settings_screen().actions.toggle_dark(c)
    end
    UIManager:forceRePaint()
    check(ok, tostring(err))
end)

quick("shade_closes_on_tap_below", function()
    local W, H = screen_size()
    swipe_down()
    check(shades() == 1, "no shade")
    local shade = topmost()
    -- A tap on the shade itself (not a tile) keeps it.
    tap_at(W / 2, shade.area.h - 5)
    check(shades() == 1, "a tap on the shade put it away")
    tap_at(W / 2, H * 0.9)
    check(shades() == 0, "a tap below the shade did not put it away")
    -- A swipe up puts it away too.
    swipe_down()
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "swipe",
        direction = "north",
        distance = math.floor(H * 0.3),
        pos = Geom:new({ x = math.floor(W / 2), y = math.floor(H * 0.6), w = 0, h = 0 }),
        time = require("ui/time").now(),
    }))
    UIManager:forceRePaint()
    check(shades() == 0, "a swipe up did not put it away")
end)

scenarios[#scenarios + 1] = {
    name = "chrome_back_to_library",
    run = function(done)
        local chrome = open_chrome()
        chrome:go_back()
        after(
            function()
                return not reader() and UIManager:isWidgetShown(app().shell)
            end,
            30,
            "the library did not come back",
            function()
                check(app().shell.current == "library", "tab " .. tostring(app().shell.current))
                local caption = require("lacet.ui.kit.cover").caption(library_book("book-01"), app())
                check(caption:find("скачана", 1, true), caption)
            end
        )(done)
    end,
}

quick("shade_opens_on_swipe_in_library", function()
    check(UIManager:isWidgetShown(app().shell), "not in the library")
    swipe_down()
    local shade = topmost()
    check(shade and shade.name == "LacetShade", "no shade over the library")
    shot("shade-library")
    shade:tap("settings")
    UIManager:forceRePaint()
    check(shades() == 0, "the shade stayed")
    check(app().shell.current == "settings", "not on the settings: " .. tostring(app().shell.current))
    app().shell:show("library")
end)

quick("no_koreader_updates", function()
    local Device = require("device")
    check(Device:hasOTAUpdates() == false, "KOReader's own updates are offered")
    local info = require("ui/elements/common_info_menu_table")
    check(info.ota_update == nil, "KOReader's menu has «Update»")
end)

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

-- Reading positions. --------------------------------------------------------------------
local Positions = require("lacet.app.positions")
local Graphql = require("lacet.providers.yandex.graphql")

local BOOK_REF = "yandex:book-01"
-- The dash right after &nbsp; in ch3, and «п» of «пришёл» in ch4, as crengine names them.
local CH3_DASH = { xp = "/body/DocFragment[5]/body/p[2]/text().11", cfi = "/6/10!,/2/4/8/1:11,/2/4/8/1:11" }
local CH4_P = { xp = "/body/DocFragment[6]/body/p[1]/text().6", cfi = "/6/12!,/2/4/4/1:6,/2/4/4/1:6" }

local function mock_json(method, path)
    local code, body = mock(method, path)
    check(code == 200, path .. ": HTTP " .. tostring(code))
    return require("rapidjson").decode(body)
end

local function positions()
    return mock_json("GET", "/test/positions")
end

local function letter(xp)
    local doc = reader().document
    return doc:getTextFromXPointers(xp, doc:getNextVisibleChar(xp)) or ""
end

local function on_page(xp)
    local doc = reader().document
    return doc:getPageFromXPointer(xp) == doc:getCurrentPage()
end

local function confirm_box()
    local w = topmost()
    if w and w.ok_text == "Перейти" and w.cancel_text == "Остаться" then
        return w
    end
end

local function here()
    local cfi = Positions.to_cfi(app().books, BOOK_REF, reader().document:getXPointer())
    return cfi and cfi.start
end

local function go_to(fragment)
    reader().rolling:onGotoXPointer("/body/DocFragment[" .. fragment .. "]")
end

local function pulls()
    local n = 0
    for _, r in ipairs(mock_json("GET", "/test/requests")) do
        if r.method == "GET" and r.path == "/api/v5/profile/library_cards/card-01" then
            n = n + 1
        end
    end
    return n
end

-- Waits `seconds`, then runs body.
local function later(seconds, body)
    local t0 = os.time()
    return after(function()
        return os.time() - t0 >= seconds
    end, seconds + 5, "", body)
end

-- A book KOReader never had open here goes, without a question, where the phone left it.
scenarios[#scenarios + 1] = {
    name = "new_book_goes_silently",
    run = function(done)
        local book = library_book("book-01")
        require("docsettings"):open(app().books:file(book.ref)):purge()
        mock("POST", "/test/phone?card=card-01&progress=50&cfi=" .. CH3_DASH.cfi)
        Reading.open(app(), book)
        after(
            function()
                return reader() and reader().document and app().reading_sync and on_page(CH3_DASH.xp)
            end,
            30,
            "not at the phone's place",
            function()
                check(letter(CH3_DASH.xp) == "—", "the letter there: " .. letter(CH3_DASH.xp))
                check(not confirm_box(), "asked about a book new here")
                shot("position-new-book")
            end
        )(done)
    end,
}

-- Every letter of ch3 in KOReader's own document: its xpointer -> CFI -> xpointer is that letter.
quick("cfi_roundtrip_in_crengine", function()
    local doc = reader().document
    local xp, letters = "/body/DocFragment[5]/body/h1/text().0", 0
    while xp and xp:find("DocFragment[5]/", 1, true) do
        local l = letter(xp)
        if l ~= "" and not l:match("^%s$") then
            local cfi = Positions.to_cfi(app().books, BOOK_REF, xp)
            check(cfi, "no CFI for " .. xp)
            local back = Positions.to_xpointer(app().books, BOOK_REF, cfi.start)
            check(
                back and letter(back) == l,
                xp .. " (" .. l .. ") -> " .. cfi.start .. " -> " .. tostring(back)
            )
            letters = letters + 1
        end
        xp = doc:getNextVisibleChar(xp)
    end
    check(letters > 150, "letters: " .. letters)
end)

scenarios[#scenarios + 1] = {
    name = "position_sent_after_reading",
    run = function(done)
        local before = #positions().progress
        go_to(3)
        local want = here()
        after(
            function()
                local p = positions().progress
                -- sent, and the answer is in: the outbox is empty
                return #p > before and p[#p].cfi.start == want and app().sync:pending(BOOK_REF) == nil
            end,
            20,
            "the page's position never reached the service: " .. tostring(want),
            function()
                local puts = positions().puts
                local put = puts[#puts]
                check(put.card == "card-01", "card " .. tostring(put.card))
                check(put["lc[state]"] == "reading", "state " .. tostring(put["lc[state]"]))
                check(tonumber(put["lc[progress]"]), "no progress")
            end
        )(done)
    end,
}

-- Waking up: the service shows our own position, which is no news.
scenarios[#scenarios + 1] = {
    name = "own_echo_no_question",
    run = function(done)
        local n = pulls()
        app():on_resume()
        after(function()
            return pulls() > n
        end, 15, "the position was not read on waking up", function() end)(function(ok, err)
            if not ok then
                return done(ok, err)
            end
            later(2, function()
                check(not confirm_box(), "asked about our own position")
            end)(done)
        end)
    end,
}

-- Read on the phone meanwhile: on waking up «Перейти туда?»; «Перейти» goes to that letter.
scenarios[#scenarios + 1] = {
    name = "phone_moved_asks_go_there",
    run = function(done)
        local before = #positions().progress
        go_to(2)
        mock("POST", "/test/phone?card=card-01&progress=70&cfi=" .. CH4_P.cfi)
        app():on_resume()
        after(
            function()
                return confirm_box() ~= nil
            end,
            20,
            "no question",
            function()
                local box = confirm_box()
                check(box.text:find("Там 70%, здесь", 1, true), box.text)
                check(box.text:find("Перейти туда?", 1, true), box.text)
                -- «здесь» says what the line under the page says
                local shown = math.floor(app().reading_view:place() * 100 + 1e-9)
                check(box.text:find("здесь " .. shown .. "%", 1, true), box.text .. " / " .. shown)
                shot("position-ask")
                -- a tap beside the question is no answer: it goes, and comes again on waking
                local W, H = screen_size()
                tap_at(W / 2, H - 5)
                check(not confirm_box(), "the question stayed after a tap beside it")
                app():on_resume()
            end
        )(function(ok, err)
            if not ok then
                return done(ok, err)
            end
            after(
                function()
                    return confirm_box() ~= nil
                end,
                20,
                "no question again after a tap beside it",
                function()
                    -- the phone's position was not overwritten by ours meanwhile
                    for i = before + 1, #positions().progress do
                        check(
                            positions().progress[i].cfi.start:find("^/6/4!") == nil,
                            "ours went over the phone's"
                        )
                    end
                    local box = confirm_box()
                    box.ok_callback()
                    UIManager:close(box)
                end
            )(function(ok2, err2)
                if not ok2 then
                    return done(ok2, err2)
                end
                after(
                    function()
                        return on_page(CH4_P.xp)
                    end,
                    10,
                    "did not go there",
                    function()
                        check(letter(CH4_P.xp) == "п", "the letter there: " .. letter(CH4_P.xp))
                    end
                )(done)
            end)
        end)
    end,
}

scenarios[#scenarios + 1] = {
    name = "offline_then_sent",
    run = function(done)
        mock("POST", "/test/down")
        go_to(3)
        local want = here()
        later(4, function()
            local p = app().sync:pending(BOOK_REF)
            check(p and p.start == want, "not in the outbox: " .. tostring(p and p.start))
        end)(function(ok, err)
            mock("POST", "/test/up")
            if not ok then
                return done(ok, err)
            end
            app():on_network()
            after(function()
                local p = positions().progress
                return p[#p].cfi.start == want and app().sync:pending(BOOK_REF) == nil
            end, 20, "the position did not go when the network came back", function() end)(done)
        end)
    end,
}

scenarios[#scenarios + 1] = {
    name = "finished_book_state_kept",
    run = function(done)
        mock("POST", "/test/phone?card=card-01&state=finished")
        app().library:refresh({ force = true })
        after(
            function()
                return library_book("book-01").shelf_state == "finished"
            end,
            20,
            "the library did not see the book finished",
            function()
                go_to(5)
            end
        )(function(ok, err)
            if not ok then
                return done(ok, err)
            end
            local want = here()
            after(
                function()
                    local p = positions().progress
                    return p[#p].cfi.start == want
                end,
                20,
                "the position did not go",
                function()
                    local puts = positions().puts
                    check(
                        puts[#puts]["lc[state]"] == nil,
                        "state sent: " .. tostring(puts[#puts]["lc[state]"])
                    )
                    mock("POST", "/test/phone?card=card-01&state=reading")
                    app().library:refresh({ force = true })
                end
            )(done)
        end)
    end,
}

-- The latest position has gone and nothing waits.
local function settled(want)
    local p = positions().progress
    return #p > 0 and p[#p].cfi.start == want and app().sync:pending(BOOK_REF) == nil
end

-- A book first read on this Kindle: waking up after reading here never moves it back.
scenarios[#scenarios + 1] = {
    name = "read_here_then_wake_stays",
    run = function(done)
        reader():onClose()
        after(
            function()
                return not reader() and UIManager:isWidgetShown(app().shell)
            end,
            30,
            "the book did not close",
            function()
                require("docsettings"):open(app().books:file(BOOK_REF)):purge()
                mock("POST", "/test/phone?card=card-01&progress=0&cfi=")
                Reading.open(app(), library_book("book-01"))
            end
        )(function(ok, err)
            if not ok then
                return done(ok, err)
            end
            local x
            after(
                function()
                    return reader() and reader().document and app().reading_sync
                end,
                30,
                "the book did not open",
                function()
                    go_to(5)
                    x = here()
                end
            )(function(ok2, err2)
                if not ok2 then
                    return done(ok2, err2)
                end
                after(
                    function()
                        return settled(x)
                    end,
                    20,
                    "the first position did not go",
                    function()
                        go_to(6)
                        -- what waking up does, before ch4 goes (waking also sends, which would hide it)
                        app().reading_sync:check()
                    end
                )(function(ok3, err3)
                    if not ok3 then
                        return done(ok3, err3)
                    end
                    local y = here()
                    later(3, function()
                        check(current_fragment() == 6, "moved to fragment " .. tostring(current_fragment()))
                        check(not confirm_box(), "asked about our own position")
                    end)(function(ok4, err4)
                        if not ok4 then
                            return done(ok4, err4)
                        end
                        after(function()
                            return settled(y)
                        end, 20, "the newer position was lost", function() end)(done)
                    end)
                end)
            end)
        end)
    end,
}

-- Waking up comes before Wi-Fi: the question comes when the network does.
scenarios[#scenarios + 1] = {
    name = "wake_offline_asks_when_network_is_back",
    run = function(done)
        go_to(2)
        mock("POST", "/test/down")
        mock("POST", "/test/phone?card=card-01&progress=70&cfi=" .. CH4_P.cfi)
        app():on_resume()
        later(3, function()
            check(not confirm_box(), "a question without the network")
            mock("POST", "/test/up")
            app():on_network()
        end)(function(ok, err)
            mock("POST", "/test/up")
            if not ok then
                return done(ok, err)
            end
            after(
                function()
                    return confirm_box() ~= nil
                end,
                20,
                "no question when the network came back",
                function()
                    local box = confirm_box()
                    box.ok_callback()
                    UIManager:close(box)
                end
            )(function(ok2, err2)
                if not ok2 then
                    return done(ok2, err2)
                end
                after(function()
                    return on_page(CH4_P.xp)
                end, 10, "did not go there", function() end)(done)
            end)
        end)
    end,
}

-- The service's place is nowhere in this copy of the book (Yandex changed the book): there is
-- nothing to ask about, and it must not hold back what is read here.
scenarios[#scenarios + 1] = {
    name = "unknown_place_does_not_block",
    run = function(done)
        mock("POST", "/test/phone?card=card-01&progress=90&cfi=/6/80!,/2/4/2/1:0,/2/4/2/1:0")
        go_to(3)
        local want = here()
        app():on_resume()
        after(
            function()
                return settled(want)
            end,
            20,
            "what was read here never went",
            function()
                check(not confirm_box(), "asked about a place not in the book")
            end
        )(done)
    end,
}

-- A query text Yandex does not know is refused inside a 200: the position stays to go later.
scenarios[#scenarios + 1] = {
    name = "graphql_whitelist",
    run = function(done)
        local real = Graphql.PROGRESS_UPDATED
        Graphql.PROGRESS_UPDATED = real:gsub("{ value }", "{ value __typename }")
        local before = #positions().progress
        local puts = #positions().puts
        go_to(2)
        local want = here()
        later(4, function()
            Graphql.PROGRESS_UPDATED = real
            check(#positions().progress == before, "an unknown query was taken")
            check(#positions().puts == puts, "the card changed though the position did not go")
            local p = app().sync:pending(BOOK_REF)
            check(p and p.start == want and not p.conflict, "not waiting in the outbox")
        end)(function(ok, err)
            Graphql.PROGRESS_UPDATED = real
            if not ok then
                return done(ok, err)
            end
            app():on_network()
            after(
                function()
                    local p = positions().progress
                    return #p > before and p[#p].cfi.start == want
                end,
                20,
                "the position did not go with the right query",
                function()
                    reader():onClose()
                end
            )(function(ok2, err2)
                if not ok2 then
                    return done(ok2, err2)
                end
                after(function()
                    return not reader() and UIManager:isWidgetShown(app().shell)
                end, 30, "no library after closing", function() end)(done)
            end)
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
                    shows(
                        "Войдите в Яндекс Книги или Литрес в Настройках"
                    ),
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
                settings_to("Проверить сейчас") and shows("Вкл"),
                table.concat(texts(app().shell[1]), " | ")
            )
            settings_screen().actions.toggle_updates(ctx())
            check(shows("Выкл") and not app().updater:enabled(), "the switch did not turn off")
            settings_screen().actions.toggle_updates(ctx())
            check(app().updater:enabled(), "the switch did not turn back on")
            shot("settings")
            app().shell.settings_page = 1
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
            return done(false, "no updater (LACET_UPDATE_URL not set?)")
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
                    local f = io.open(u.dir .. "/pending/lacet/VERSION")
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
        local Updater = require("lacet.platform.updater")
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

-- LitRes. -----------------------------------------------------------------------------------
-- Its mock (tests/mock/litres.ts) keeps one test book, 9001 (the FB3 fixture), and a few more:
-- 9004 bought, 9005 left the subscription, 9006 finished, 9007 on the lists' second page.
local Access = require("lacet.ui.kit.access")
local Fb3Path = require("lacet.core.fb3.path")

local LITRES = "litres:9001"

local function lmock(method, path)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local chunks = {}
    local _, code = http.request({
        method = method,
        url = os.getenv("LACET_LITRES_URL") .. path,
        sink = ltn12.sink.table(chunks),
    })
    return code, table.concat(chunks)
end

local function lmock_json(method, path)
    local code, body = lmock(method, path)
    check(code == 200, path .. ": HTTP " .. tostring(code))
    return require("rapidjson").decode(body)
end

-- The requests about one book that went to LitRes itself (not the covers' CDN); only its
-- downloads, if `site`.
local function about(id, site)
    local n = 0
    for _, r in ipairs(lmock_json("GET", "/test/requests")) do
        local ours = r.path:find("/" .. id, 1, true) and not r.path:find("^/cdn/")
        if ours and (not site or r.path:find("^/site/")) then
            n = n + 1
        end
    end
    return n
end

local function fb3_index()
    return app().books:index(LITRES)
end

local function xp_of(path)
    return Fb3Path.to_xpointer(fb3_index(), path)
end

-- n letters of the open book from xp on, as crengine shows them.
local function text_at(xp, n)
    local base, off = xp:match("^(.*)%.(%d+)$")
    return reader().document:getTextFromXPointers(xp, base .. "." .. (tonumber(off) + n)) or ""
end

-- Where xp is, in whole percents of the pages (what LitRes's apps send).
local function pct_of(xp)
    local doc = reader().document
    return math.floor(doc:getPageFromXPointer(xp) / doc:getPageCount() * 100)
end

local function first_page()
    reader().rolling:onGotoXPointer("/FictionBook/body[1]/title")
end

-- The reader closed, the library back; then k().
local function back_to_library(k)
    return function(done)
        if not reader() then
            return k(done)
        end
        open_chrome():go_back()
        after(function()
            return not reader() and UIManager:isWidgetShown(app().shell)
        end, 30, "no library after closing", function() end)(function(ok, err)
            if not ok then
                return done(ok, err)
            end
            k(done)
        end)
    end
end

-- Read on the phone: the mock takes the position, then the reader wakes and is asked. The
-- reader starts at the first page (at the last, if `from_end`): far from the phone's place.
local function phone_then_ask(path, percent, from_end)
    return steps({
        step(function()
            if from_end then
                local doc = reader().document
                reader().rolling:onGotoXPointer(doc:getPageXPointer(doc:getPageCount()))
            else
                first_page()
            end
            lmock("POST", "/test/phone?art=9001&xpointer=" .. path .. "&percent=" .. percent)
            app():on_resume()
        end),
        after(
            function()
                return confirm_box() ~= nil
            end,
            20,
            "no «Перейти туда?»",
            function()
                local box = confirm_box()
                check(box.text:find("Там " .. math.floor(percent) .. "%", 1, true), box.text)
                box.ok_callback()
                UIManager:close(box)
            end
        ),
    })
end

scenarios[#scenarios + 1] = {
    name = "litres_signin_bad_password",
    run = back_to_library(function(done)
        local res, err = pcall(function()
            lmock("POST", "/test/reset")
            app().shell:show("settings")
            check(settings_to("Литрес"), "no «Литрес» in the settings")
            shot("litres-settings-signed-out")
            settings_screen().actions.sign_in(ctx(), "litres")
            local screen = app().shell:top()
            check(screen.title == "Вход в Литрес", tostring(screen.title))
            screen.submit(ctx(), "reader@example.com", "wrong")
        end)
        if not res then
            return done(res, err)
        end
        after(
            function()
                return app().shell:top().status == "Неверная почта или пароль"
            end,
            30,
            "no «Неверная почта или пароль»",
            function()
                check(
                    shows("Неверная почта или пароль"),
                    table.concat(texts(app().shell[1]), " | ")
                )
                check(app().providers:get("litres").account():state() == "signed_out", "signed in anyway")
                shot("litres-signin-bad-password")
            end
        )(done)
    end),
}

scenarios[#scenarios + 1] = {
    name = "litres_signin",
    run = function(done)
        local screen = app().shell:top()
        screen.submit(ctx(), " reader@example.com ", "secret-pass")
        after(
            function()
                local n = 0
                for _, b in ipairs(app().library:books()) do
                    n = n + (b.provider == "litres" and 1 or 0)
                end
                -- four lists: «Читаю», bought, «Прочитанные», «Отложено» (9103)
                return n == 6 and app().shell.current == "library"
            end,
            40,
            "not signed in, or no LitRes books after it",
            function()
                local creds = app().credentials:get("litres")
                check(creds.sid == "mock-sid-1" and creds.login == "reader@example.com", "session not kept")
                check(creds.password == "secret-pass", "the password is not kept for the next sign-in")
                app().shell:show("settings")
                check(settings_to("Литрес"), "no «Литрес»")
                shot("litres-settings-signed-in")
                app().shell:show("library")
            end
        )(done)
    end,
}

-- Sign-ins live in a file per service (two jobs writing at once lose nothing), none in the
-- accounts.json of versions before 0.10.0.
quick("accounts_one_file_per_service", function()
    local root = OUT .. "/home/lacet/"
    local function there(rel)
        local f = io.open(root .. rel, "r")
        if f then
            f:close()
        end
        return f ~= nil
    end
    check(there("accounts/yandex.json"), "no accounts/yandex.json")
    check(there("accounts/litres.json"), "no accounts/litres.json")
    check(not there("accounts.json"), "accounts.json is there")
end)

-- Both services in one «Читаю», by when each book was read last.
scenarios[#scenarios + 1] = {
    name = "litres_library_mixed",
    run = function(done)
        app().credentials:set("yandex", { access = "mock-access", refresh = "mock-refresh" })
        app().library:refresh({ force = true })
        after(
            function()
                local seen = {}
                for _, b in ipairs(app().library:shelves().reading) do
                    seen[b.provider] = true
                end
                return seen.yandex and seen.litres and not app().shell.refresh_pending
            end,
            40,
            "«Читаю» has not both services",
            function()
                local reading = app().library:shelves().reading
                for i = 2, #reading do
                    local a, b = reading[i - 1].read_at or 0, reading[i].read_at or 0
                    check(a >= b, "not by read_at: " .. reading[i - 1].ref .. " before " .. reading[i].ref)
                end
                app().shell:show("library")
                shot("litres-library-mixed")
            end
        )(done)
    end,
}

-- A book of the catalog that is not here: as the library gives it.
local function new_book(id)
    return {
        ref = "yandex:" .. id,
        provider = "yandex",
        id = id,
        title = "Новая книга " .. id,
        kind = "book",
        authors = {},
    }
end

-- A new book waits on the waiting screen and opens whole: no stubs, no reloads to come.
scenarios[#scenarios + 1] = {
    name = "open_whole_waits",
    run = back_to_library(function(done)
        mock("POST", "/test/slow?ms=200")
        local book = new_book("book-31")
        Reading.open(app(), book)
        steps({
            step(function()
                check(Reading.waiting ~= nil, "no waiting screen")
            end),
            after(
                function()
                    return Reading.waiting == nil and reader() and reader().document
                end,
                90,
                "the book never opened whole",
                function()
                    check(
                        reader().document.file == app().books:file(book.ref),
                        "file " .. tostring(reader().document.file)
                    )
                    check(next(app().books:stubs(book.ref)) == nil, "the book opened with stubs")
                    check(app().books:whole(book.ref), "not whole")
                end
            ),
        })(done)
    end),
}

-- «Отмена»: back to the library; the download goes on, and the book is whole later.
scenarios[#scenarios + 1] = {
    name = "open_cancel",
    run = back_to_library(function(done)
        mock("POST", "/test/slow?ms=1000")
        local book = new_book("book-32")
        Reading.open(app(), book)
        steps({
            step(function()
                check(Reading.waiting ~= nil, "no waiting screen")
                -- The shade comes over the waiting screen (Wi-Fi is there), and goes again.
                swipe_down()
                local top = UIManager._window_stack[#UIManager._window_stack].widget
                check(top.name == "LacetShade", "the shade is not on top: " .. tostring(top.name))
                close_shades()
                check(shades() == 0, "the shade stayed")
                Reading.cancel()
                check(Reading.waiting == nil, "the waiting screen stayed")
            end),
            after(
                function()
                    return app().books:whole(book.ref)
                end,
                90,
                "the download stopped with «Отмена»",
                function()
                    check(not reader(), "a reader opened after «Отмена»")
                end
            ),
        })(done)
    end),
}

-- No network: the waiting screen says so and offers «Повторить»; with the network back it opens.
scenarios[#scenarios + 1] = {
    name = "open_network_fails",
    run = back_to_library(function(done)
        mock("POST", "/test/slow?ms=0")
        mock("POST", "/test/down")
        if reader() then
            return done(false, "a reader is open before the book is asked for")
        end
        local book = new_book("book-33")
        Reading.open(app(), book)
        steps({
            after(
                function()
                    return Reading.waiting and Reading.waiting.failed
                end,
                60,
                "no failure on the waiting screen",
                function()
                    UIManager:forceRePaint()
                    shot("waiting-failed")
                    check(
                        Reading.waiting.line == "Не удалось скачать книгу",
                        Reading.waiting.line
                    )
                    check(not Reading.waiting.can_read_now, "«Читать сейчас» without a chapter")
                    mock("POST", "/test/up")
                    Reading.retry()
                end
            ),
            after(
                function()
                    return Reading.waiting == nil and reader() and reader().document
                end,
                90,
                "«Повторить» did not open the book",
                function()
                    check(next(app().books:stubs(book.ref)) == nil, "opened with stubs")
                end
            ),
            back_to_library(function(k)
                k(true)
            end),
        })(done)
    end),
}

quick("litres_captions", function()
    local function caption(id)
        return require("lacet.ui.kit.cover").caption(library_book(id), app())
    end
    check(caption("9001") == "17% · по подписке", caption("9001"))
    check(caption("9004") == "40% · куплена", caption("9004"))
    check(caption("9005") == "Недоступно", caption("9005"))
    check(caption("9006") == "Прочитана · по подписке", caption("9006"))
    check(Access.dim(library_book("9005"), app()), "9005 is not dimmed")
    check(not Access.dim(library_book("9001"), app()), "9001 is dimmed")
    check(not library_book("9002") and not library_book("9003"), "audio or PDF in the library")
end)

scenarios[#scenarios + 1] = {
    name = "litres_open_book",
    run = function(done)
        local book = library_book("9001")
        Reading.open(app(), book)
        after(
            function()
                return reader() and reader().document and app().reading_sync ~= nil
            end,
            60,
            "the FB3 never opened",
            function()
                local file = reader().document.file
                check(file == app().books:file(LITRES) and file:match("%.fb3$"), "file " .. tostring(file))
                check(fb3_index(), "no index of the book")
                check(app().books:meta(LITRES).version == 90011, "version")
                check(
                    text_at(xp_of("/1/5/3/41/1.12"), 8) == "арый смо",
                    text_at(xp_of("/1/5/3/41/1.12"), 8)
                )
                shot("litres-reader")
            end
        )(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "litres_sleep_cover",
    run = after(
        function()
            return G_reader_settings:readSetting("lacet_last_cover")
                == app().covers:full_path(library_book("9001"))
        end,
        30,
        "the LitRes book's big cover never became the sleep cover",
        function()
            local f = io.open(app().covers:full_path(library_book("9001")), "rb")
            check(f, "no big cover file")
            f:close()
        end
    ),
}

-- The book is new here (no place of its own yet): it goes where the phone is, without asking.
scenarios[#scenarios + 1] = {
    name = "litres_position_from_phone",
    run = function(done)
        local xp = xp_of("/1/5/3/82/1.55")
        lmock("POST", "/test/phone?art=9001&xpointer=/1/5/3/82/1.55&percent=" .. pct_of(xp))
        app():on_resume()
        after(
            function()
                return on_page(xp)
            end,
            20,
            "did not go to the phone's letter",
            function()
                check(text_at(xp, 8) == "вых пасс", "there: " .. text_at(xp, 8))
                check(not confirm_box(), "asked about a book new here")
            end
        )(done)
    end,
}

-- After a footnote's mark: the phone counts every node (text, the mark, text).
scenarios[#scenarios + 1] = {
    name = "litres_position_inline",
    run = function(done)
        local xp = xp_of("/1/5/4/2/3.5")
        steps({
            phone_then_ask("/1/5/4/2/3.5", pct_of(xp)),
            after(
                function()
                    return on_page(xp)
                end,
                10,
                "did not go after the footnote",
                function()
                    check(xp:find("/text()[2].5", 1, true), xp)
                    check(text_at(xp, 8) == "осле сно", "there: " .. text_at(xp, 8))
                end
            ),
        })(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "litres_position_to_phone",
    run = function(done)
        reader().rolling:onGotoXPointer(xp_of("/1/5/3/60/1.20"))
        local at = Fb3Path.from_xpointer(fb3_index(), reader().document:getXPointer())
        after(
            function()
                local posted = lmock_json("GET", "/test/positions")
                local last = posted[#posted]
                return last and last.xpointer == at and app().sync:pending(LITRES) == nil
            end,
            20,
            "the page's path never reached LitRes: " .. tostring(at),
            function()
                local posted = lmock_json("GET", "/test/positions")
                local last = posted[#posted]
                check(last.art == 9001 and last.device_name == "Kindle" and last.is_epub == false, "fields")
                check(type(last.percent) == "number", "no percent")
                -- the path the phone gets opens at this very page
                check(on_page(Fb3Path.to_xpointer(fb3_index(), at)), "the path is not this page")
            end
        )(done)
    end,
}

-- The phone's path with a percent far from where the path is: another edition's; the percent.
scenarios[#scenarios + 1] = {
    name = "litres_far_percent",
    run = function(done)
        -- a place not agreed on before (an agreed one is no news)
        local xp = xp_of("/1/5/3/80/1.3")
        local far = pct_of(xp) > 50 and 5 or 90
        steps({
            phone_then_ask("/1/5/3/80/1.3", far, far < 50),
            after(
                function()
                    local doc = reader().document
                    local want = math.max(1, math.floor(far / 100 * doc:getPageCount() + 0.5))
                    return math.abs(doc:getCurrentPage() - want) <= 1
                end,
                10,
                "did not go by the percent",
                function()
                    check(not on_page(xp), "went by the path")
                end
            ),
        })(done)
    end,
}

-- A new edition at LitRes: opened with network, the new file comes, and the phone's place in it.
scenarios[#scenarios + 1] = {
    name = "litres_new_edition",
    run = function(done)
        local pct = pct_of(xp_of("/1/5/3/41/1.12"))
        back_to_library(function(d)
            lmock("POST", "/test/edition?file=90012")
            -- the phone read the new edition: its paragraphs moved one on after chapter 5's start
            lmock("POST", "/test/phone?art=9001&xpointer=/1/5/3/42/1.12&percent=" .. pct)
            app().library:refresh({ force = true })
            steps({
                after(
                    function()
                        local b = library_book("9001")
                        return b and b.extra.release_file_id == 90012
                    end,
                    30,
                    "the library did not learn of the edition",
                    function()
                        Reading.open(app(), library_book("9001"))
                    end
                ),
                after(
                    function()
                        return reader()
                            and app().reading_sync
                            and app().books:meta(LITRES).version == 90012
                            and on_page(xp_of("/1/5/3/42/1.12"))
                    end,
                    60,
                    "not the new edition at the phone's place",
                    function()
                        check(
                            text_at(xp_of("/1/5/3/42/1.12"), 8) == "арый смо",
                            text_at(xp_of("/1/5/3/42/1.12"), 8)
                        )
                        check(not confirm_box(), "asked about a new edition's place")
                        check(app().books:previous(LITRES) == nil, "the edition is still news")
                    end
                ),
            })(d)
        end)(done)
    end,
}

-- The Kindle read on and its place has not gone yet when a new edition comes: that place moves to
-- the new edition by its percent and goes; the service's older one does not win.
scenarios[#scenarios + 1] = {
    name = "litres_new_edition_keeps_waiting_place",
    run = function(done)
        local server = "/1/5/3/42/1.12"
        local waiting
        lmock("POST", "/test/positions_off")
        reader().rolling:onGotoXPointer(xp_of("/1/5/3/90/1.0"))
        steps({
            later(4, function()
                waiting = app().sync:pending(LITRES)
                check(waiting and waiting.start ~= server, "nothing waiting to go")
            end),
            back_to_library(function(d)
                lmock("POST", "/test/edition?file=90013")
                app().library:refresh({ force = true })
                after(
                    function()
                        local b = library_book("9001")
                        return b and b.extra.release_file_id == 90013
                    end,
                    30,
                    "the library did not learn of the edition",
                    function()
                        Reading.open(app(), library_book("9001"))
                    end
                )(d)
            end),
            after(function()
                return reader() and app().reading_sync and app().books:meta(LITRES).version == 90013
            end, 60, "the new edition did not open", function() end),
            later(3, function()
                local doc = reader().document
                local want = math.max(1, math.floor(waiting.percent / 100 * doc:getPageCount() + 0.5))
                check(not confirm_box(), "asked")
                check(not on_page(xp_of(server)), "went to the service's older place")
                check(math.abs(doc:getCurrentPage() - want) <= 1, "not at the waiting place's percent")
                local now = app().sync:pending(LITRES)
                check(now and now.percent == waiting.percent, "the waiting place was dropped")
                lmock("POST", "/test/positions_on")
                app():on_resume()
            end),
            after(function()
                local posted = lmock_json("GET", "/test/positions")
                local last = posted[#posted]
                return last and last.percent == waiting.percent and app().sync:pending(LITRES) == nil
            end, 30, "the waiting place did not go", function() end),
        })(function(ok, err)
            lmock("POST", "/test/positions_on")
            done(ok, err)
        end)
    end,
}

-- The subscription ends: the book here reads on and LitRes hears nothing of it; the one not
-- here is «Недоступно». It comes back: the place goes.
scenarios[#scenarios + 1] = {
    name = "litres_out_of_subscription",
    run = back_to_library(function(done)
        local mark
        lmock("POST", "/test/subscription?active=0")
        app().library:refresh({ force = true })
        steps({
            after(
                function()
                    local b = library_book("9001")
                    return b and b.access == "unavailable" and not app().shell.refresh_pending
                end,
                30,
                "the library did not learn the subscription ended",
                function()
                    local caption = require("lacet.ui.kit.cover").caption
                    check(
                        caption(library_book("9001"), app()):find("вне подписки", 1, true),
                        "9001 caption"
                    )
                    check(caption(library_book("9007"), app()) == "Недоступно", "9007 caption")
                    shot("litres-out-of-subscription")
                    mark = about(9001)
                    Reading.last_message = nil
                    Reading.open(app(), library_book("9001"))
                end
            ),
            after(
                function()
                    return reader() and app().reading_sync and Reading.last_message ~= nil
                end,
                30,
                "the book out of the subscription did not open",
                function()
                    check(
                        Reading.last_message
                            == "Подписка закончилась: читать можно, но место не уходит на телефон",
                        Reading.last_message
                    )
                    reader().rolling:onGotoXPointer(xp_of("/1/5/3/60/1.20"))
                end
            ),
            later(5, function()
                check(about(9001) == mark, "LitRes was asked about the book: " .. (about(9001) - mark))
                check(app().sync:pending(LITRES) ~= nil, "the place did not stay here")
            end),
            back_to_library(function(d)
                Reading.last_message = nil
                Reading.open(app(), library_book("9007"))
                after(
                    function()
                        return Reading.last_message ~= nil
                    end,
                    20,
                    "no word on why",
                    function()
                        check(
                            Reading.last_message == "Подписка Литреса закончилась",
                            Reading.last_message
                        )
                        check(not reader(), "a reader opened")
                    end
                )(d)
            end),
            step(function()
                lmock("POST", "/test/subscription?active=1")
                app().library:refresh({ force = true })
            end),
            after(function()
                local posted = lmock_json("GET", "/test/positions")
                local last = posted[#posted]
                return last and last.art == 9001 and app().sync:pending(LITRES) == nil
            end, 30, "the place did not go when the subscription came back", function() end),
        })(done)
    end),
}

scenarios[#scenarios + 1] = {
    name = "litres_offline_open",
    run = function(done)
        local mark = about(9001, true)
        lmock("POST", "/test/down")
        Reading.open(app(), library_book("9001"))
        after(
            function()
                return reader() and app().reading_sync
            end,
            30,
            "the book here did not open without network",
            function()
                lmock("POST", "/test/up")
                check(reader().document.file == app().books:file(LITRES), "not the book here")
                check(about(9001, true) == mark, "the opening downloaded something")
            end
        )(function(ok, err)
            lmock("POST", "/test/up")
            done(ok, err)
        end)
    end,
}

-- Search, showcases and the book's card. ------------------------------------------------------
local Search = require("lacet.ui.screens.search")
local Showcase = require("lacet.ui.screens.showcase")

-- The innermost tappable thing on the app's screen that shows this text, tapped.
local function tap_text(text)
    UIManager:forceRePaint()
    local w = tappable(app().shell[1], text)
    check(w, "nothing to tap shows «" .. text .. "»: " .. table.concat(texts(app().shell[1]), " | "))
    w.callback()
    UIManager:forceRePaint()
end

-- The text widget on the app's screen that shows exactly this.
local function text_widget(text)
    local found
    local function walk(w)
        if type(w) ~= "table" then
            return
        end
        if w.text == text then
            found = w
        end
        for _, child in ipairs(w) do
            walk(child)
        end
    end
    walk(app().shell[1])
    return found
end

local function black(text)
    local w = text_widget(text)
    return w and w.fgcolor == require("ffi/blitbuffer").COLOR_BLACK
end

local function on_screen()
    return table.concat(texts(app().shell[1]), " | ")
end

local function searched()
    local r = app().catalog:results()
    for _, p in ipairs(app().providers:connected()) do
        if not r[p.id] or r[p.id].busy then
            return false
        end
    end
    return not app().shell.refresh_pending
end

-- A search typed in and found; then k(done).
local function search_for(query, k)
    return function(done)
        app().shell:show("search")
        Search.actions.find(ctx(), query)
        after(searched, 30, "the search never came back", function() end)(function(ok, err)
            if not ok then
                return done(ok, err)
            end
            UIManager:forceRePaint()
            local fine, e = pcall(k, done)
            if not fine then
                done(false, e)
            end
        end)
    end
end

-- The card on top has its details.
local function card_loaded()
    local top = app().shell:top()
    return top.book and (top.details or top.err) and not app().shell.refresh_pending
end

-- The list on top has loaded all it will: it is turned to its last page meanwhile, as a person
-- reading it to the end would.
local function list_loaded()
    local top = app().shell:top()
    if top.source and top.list and top.next and not top.busy and top.list.page < top.list:pages() then
        top.list:go(top.list:pages())
    end
    return top.source and top.started and not top.busy and not top.next
end

local function writes_since(ymark, lmark)
    local out = {}
    for i, r in ipairs(mock_json("GET", "/test/requests")) do
        local read = r.method == "GET" or (r.path == "/graphql" and r.op ~= nil and r.op ~= "ProgressUpdated")
        if i > ymark and not read then
            out[#out + 1] = "yandex " .. r.method .. " " .. r.path .. " " .. tostring(r.op)
        end
    end
    for i, r in ipairs(lmock_json("GET", "/test/requests")) do
        if i > lmark and (r.method ~= "GET" or r.path:find("purchase", 1, true)) then
            out[#out + 1] = "litres " .. r.method .. " " .. r.path
        end
    end
    return out
end

scenarios[#scenarios + 1] = {
    name = "search_blocks",
    run = back_to_library(search_for("сад", function(done)
        done(pcall(function()
            local s = on_screen()
            for _, want in ipairs({
                "Яндекс Книги ›",
                "Вишнёвый сад и другие пьесы",
                "Антон Чехов",
                "Автор · 14 произведений",
                "Литрес · 4 ›",
                "Сад сквозь стекло",
                "Купленная книга",
                "Ещё 3 — только покупка ›",
            }) do
                check(shows(want), "no «" .. want .. "»: " .. s)
            end
            -- two or three best of each, as fit: never the fourth of Yandex
            check(not shows("Сад. Сериал"), "more than three of Yandex: " .. s)
            -- all of it above the tabs
            local tabs = app().shell.tabbar.dimen
            local more = tappable(app().shell[1], "Ещё 3 — только покупка ›")
            local H = require("device").screen:getHeight()
            local bottom = more.dimen and (more.dimen.y + more.dimen.h)
            check(
                bottom and bottom <= H - tabs.h,
                "«Ещё» under the tabs: " .. tostring(bottom) .. " > " .. tostring(H - tabs.h)
            )
            shot("search-blocks")
        end))
    end)),
}

scenarios[#scenarios + 1] = {
    name = "search_full_list",
    run = function(done)
        tap_text("Яндекс Книги ›")
        after(list_loaded, 30, "the list never loaded", function()
            local top = app().shell:top()
            check(top.title == "Яндекс Книги", "title " .. tostring(top.title))
            -- page one of the service, then page two as the end of what was here came up
            check(#top.items == 7, "items " .. #top.items)
            -- turned to the last page: «‹» can be pressed and looks so, «›» cannot
            check(black("‹") and not black("›"), "the pager's arrows look wrong")
            check(top.items[7].id == "book-23", "the second page: " .. tostring(top.items[7].id))
            shot("search-full-list")
            app().shell:pop()
        end)(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "search_purchase_only",
    run = function(done)
        tap_text("Ещё 3 — только покупка ›")
        steps({
            after(list_loaded, 30, "the purchase-only list never loaded", function()
                local top = app().shell:top()
                local ids = {}
                for _, b in ipairs(top.items) do
                    ids[#ids + 1] = b.id .. ":" .. b.access
                end
                check(
                    table.concat(ids, ",") == "9105:purchase_only,9106:purchase_only",
                    table.concat(ids, ",")
                )
                check(
                    shows("только покупка"),
                    "no «только покупка»: " .. on_screen()
                )
                shot("search-purchase-only")
                tap_text("Сад за деньгами")
            end),
            after(card_loaded, 30, "the card never loaded", function()
                check(
                    shows("только покупка") and not shows("Только покупка"),
                    "«только покупка» not said once: " .. on_screen()
                )
                check(
                    not shows("Читать") and not shows("Хочу прочитать"),
                    "buttons: " .. on_screen()
                )
                shot("card-purchase-only")
                app().shell:pop()
                app().shell:pop()
            end),
        })(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "search_one_service_down",
    run = function(done)
        lmock("POST", "/test/down")
        search_for("сад", function(d)
            d(pcall(function()
                lmock("POST", "/test/up")
                check(
                    shows("Сервис не отвечает. Попробуйте позже"),
                    "no word of LitRes: " .. on_screen()
                )
                check(
                    shows("Вишнёвый сад и другие пьесы"),
                    "Yandex's block went too: " .. on_screen()
                )
                shot("search-one-down")
            end))
        end)(function(ok, err)
            lmock("POST", "/test/up")
            done(ok, err)
        end)
    end,
}

scenarios[#scenarios + 1] = {
    name = "search_no_results",
    run = search_for("ничего такого", function(done)
        done(pcall(function()
            local n = 0
            for _, t in ipairs(texts(app().shell[1])) do
                n = n + (t == "Ничего не нашлось" and 1 or 0)
            end
            check(n == 2, "«Ничего не нашлось» " .. n .. " times: " .. on_screen())
            check(not shows("Ещё — только покупка ›"), "others with nothing found")
        end))
    end),
}

-- The globe key of the keyboard on the screen.
-- The key with this label on the keyboard, or nil.
local function key(keyboard, label)
    local found
    local function walk(w)
        if type(w) ~= "table" then
            return
        end
        if w.label == label then
            found = w
        end
        for _, c in ipairs(w) do
            walk(c)
        end
    end
    walk(keyboard)
    return found
end

local function globe(keyboard)
    local found
    local function walk(w)
        if type(w) ~= "table" then
            return
        end
        if w.label == "🌐" and w.callback then
            found = w
        end
        for _, c in ipairs(w) do
            walk(c)
        end
    end
    walk(keyboard)
    return found
end

-- The «Поиск» tab, as a tap chooses it: no keyboard by itself; a tap on the line opens it,
-- Russian; the globe goes to English and back (as in the old app).
scenarios[#scenarios + 1] = {
    name = "search_tab_no_keyboard_until_tap",
    run = function(done)
        G_reader_settings:delSetting("keyboard_layouts")
        G_reader_settings:saveSetting("keyboard_layout", "en")
        app().shell:show("library")
        app().shell:select("search")
        UIManager:forceRePaint()
        steps({
            later(2, function()
                check(not Search.box, "the keyboard opened by itself")
                Search.actions.ask(ctx())
            end),
            after(
                function()
                    return Search.box and Search.box.input.keyboard and Search.box.input.keyboard:isVisible()
                end,
                10,
                "no keyboard on a tap on the line",
                function()
                    UIManager:forceRePaint()
                    shot("search-keyboard")
                    check(G_reader_settings:readSetting("keyboard_layout") == "ru", "not Russian")
                    check(key(Search.box.input.keyboard, "й"), "the keys on the screen are not Russian")
                    local layouts = G_reader_settings:readSetting("keyboard_layouts")
                    check(layouts and table.concat(layouts, ",") == "ru,en", "layouts")
                    globe(Search.box.input.keyboard).callback()
                    check(G_reader_settings:readSetting("keyboard_layout") == "en", "the globe: not English")
                    globe(Search.box.input.keyboard).callback()
                    check(
                        G_reader_settings:readSetting("keyboard_layout") == "ru",
                        "the globe: not back to Russian"
                    )
                    -- the line stands where the screen draws it
                    local line, box = Search.line.dimen, Search.box.dimen
                    check(line.x == box.x and line.y == box.y, "the line moved")
                end
            ),
        })(done)
    end,
}

local Base = require("lacet.ui.kit.base")

-- On the Kindle the line was asked for before the screen was painted, and opened at the top
-- left corner (device photo, 0.8.1): it must open where the line is drawn, whatever comes first.
scenarios[#scenarios + 1] = {
    name = "search_line_opens_in_place_before_paint",
    run = function(done)
        Search.on_leave()
        app().shell:show("library")
        UIManager:forceRePaint()
        app().shell:show("search") -- built, not painted yet
        Search.actions.ask(ctx())
        after(
            function()
                return Search.box and not Search.box.closed
            end,
            10,
            "the line never opened",
            function()
                UIManager:forceRePaint()
                local box = Search.box
                local pad = Base.px(24)
                check(box.x == pad, "the line opened at x " .. box.x .. ", not " .. pad)
                check(box.y > Base.px(40), "the line opened at y " .. box.y .. ", over the heading")
                check(
                    box.y == Search.line.dimen.y,
                    "the line opened at " .. box.y .. ", it is drawn at " .. Search.line.dimen.y
                )
            end
        )(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "search_typed_and_found",
    run = function(done)
        local box = Search.box
        box.input:setText("сад")
        box.find_button.callback()
        after(
            function()
                return not Search.box and app().catalog:query() == "сад" and searched()
            end,
            30,
            "no search after «Найти»",
            function()
                check(box.closed and not box.input.keyboard:isVisible(), "the keyboard stayed")
                check(app().catalog:query() == "сад", tostring(app().catalog:query()))
                UIManager:forceRePaint()
                check(shows("сад"), "the line does not show the query")
            end
        )(done)
    end,
}

quick("search_tap_away_closes_the_line", function()
    local box = Search.actions.ask(ctx())
    check(box and not box.closed, "the line did not open")
    UIManager:forceRePaint() -- a tap comes after the keyboard is on the screen
    local W = require("device").screen:getWidth()
    box:onTapAway(
        nil,
        { pos = Geom:new({ x = math.floor(W / 2), y = box.y + box.height + 40, w = 0, h = 0 }) }
    )
    local kd = box.input.keyboard and box.input.keyboard.dimen
    check(
        box.closed and not Search.box,
        "the line stayed open: closed="
            .. tostring(box.closed)
            .. " box="
            .. tostring(Search.box)
            .. " kb="
            .. (kd and (tostring(kd.x) .. "," .. tostring(kd.y) .. " " .. kd.w .. "x" .. kd.h) or "nil")
            .. " line y="
            .. box.y
    )
    -- an empty line searches nothing: Enter keeps it open
    box = Search.actions.ask(ctx())
    box.input:setText("  ")
    box:find()
    check(not box.closed, "an empty search closed the line")
    app().shell:show("library")
    check(box.closed, "leaving the tab did not close the line")
end)

scenarios[#scenarios + 1] = {
    name = "card_yandex_unreadable",
    run = search_for("сад", function(done)
        tap_text("Яндекс Книги ›")
        steps({
            after(list_loaded, 30, "the list never loaded", function()
                tap_text("Сад камней")
            end),
            after(card_loaded, 30, "the card never loaded", function()
                check(app().shell:top().book.id == "book-22", tostring(app().shell:top().book.id))
                check(
                    shows("Недоступна по вашей подписке"),
                    "no word: " .. on_screen()
                )
                check(
                    not shows("Читать") and not shows("Хочу прочитать"),
                    "buttons: " .. on_screen()
                )
                shot("card-unreadable")
                app().shell:pop()
                app().shell:pop()
            end),
        })(done)
    end),
}

scenarios[#scenarios + 1] = {
    name = "card_yandex_read",
    run = function(done)
        local before = #mock_json("GET", "/test/requests")
        tap_text("Вишнёвый сад и другие пьесы")
        steps({
            after(card_loaded, 30, "the card never loaded", function()
                for _, want in ipairs({
                    "Читать",
                    "Хочу прочитать",
                    "Автор: Антон Чехов",
                    "Серия: Пьесы Чехова",
                }) do
                    check(shows(want), "no «" .. want .. "»: " .. on_screen())
                end
                check(
                    on_screen():find("Пьесы последних лет", 1, true),
                    "no annotation: " .. on_screen()
                )
                shot("card-yandex")
                tap_text("Читать")
            end),
            after(
                function()
                    return reader() and reader().document and app().reading_sync ~= nil
                end,
                60,
                "the book never opened",
                function()
                    local b = library_book("book-21")
                    check(b, "not in the library")
                    check(b.extra.card == "card-book-21", "card " .. tostring(b.extra.card))
                    local added = false
                    for i, r in ipairs(mock_json("GET", "/test/requests")) do
                        if
                            i > before
                            and r.method == "POST"
                            and r.path == "/api/v5/profile/library_cards"
                        then
                            added = true
                        end
                    end
                    check(added, "no card added at Yandex")
                    go_to(3)
                end
            ),
            -- its position goes like any book's, and Yandex then has it «reading»
            after(
                function()
                    return app().sync:pending("yandex:book-21") == nil
                        and #positions().puts > 0
                        and positions().puts[#positions().puts].card == "card-book-21"
                end,
                30,
                "the position never went",
                function()
                    app().library:refresh({ force = true })
                end
            ),
            after(function()
                local b = library_book("book-21")
                return b and b.shelf_state == "reading" and not app().library:refreshing()
            end, 30, "not in «Читаю» after the library came again", function() end),
        })(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "card_author_list",
    run = back_to_library(search_for("сад", function(done)
        tap_text("Вишнёвый сад и другие пьесы")
        steps({
            after(card_loaded, 30, "the card never loaded", function()
                check(
                    on_screen():find("Продолжить · %d+%%") ~= nil,
                    "a book in the library: «Продолжить»: " .. on_screen()
                )
                check(not shows("Читать"), "«Читать» for a book in the library")
                tap_text("Автор: Антон Чехов")
            end),
            after(list_loaded, 30, "the author's list never loaded", function()
                check(app().shell:top().title == "Антон Чехов", tostring(app().shell:top().title))
                check(shows("Дама с собачкой"), on_screen())
                shot("author-list")
            end),
        })(done)
    end)),
}

scenarios[#scenarios + 1] = {
    name = "card_want",
    run = function(done)
        local before = #mock_json("GET", "/test/requests")
        tap_text("Дама с собачкой")
        steps({
            after(card_loaded, 30, "the card never loaded", function()
                Reading.last_message = nil
                tap_text("Хочу прочитать")
            end),
            after(
                function()
                    return Reading.last_message ~= nil
                end,
                30,
                "no word after «Хочу прочитать»",
                function()
                    check(
                        Reading.last_message == "Добавлено в «Хочу прочитать»",
                        Reading.last_message
                    )
                    check(not shows("Хочу прочитать"), "the button stayed: " .. on_screen())
                    local posted = 0
                    for i, r in ipairs(mock_json("GET", "/test/requests")) do
                        if
                            i > before
                            and r.method == "POST"
                            and r.path == "/api/v5/profile/library_cards"
                        then
                            posted = posted + 1
                        end
                    end
                    check(posted == 1, "cards added: " .. posted)
                end
            ),
            after(
                function()
                    local b = library_book("book-24")
                    return b and b.shelf_state == "want"
                end,
                30,
                "not in the library as «хочу прочитать»",
                function()
                    app().shell:pop()
                    app().shell:pop()
                    app().shell:pop()
                end
            ),
        })(done)
    end,
}

scenarios[#scenarios + 1] = {
    name = "card_litres_read",
    run = search_for("сад", function(done)
        tap_text("Сад сквозь стекло")
        steps({
            after(card_loaded, 30, "the card never loaded", function()
                check(shows("по подписке"), on_screen())
                check(shows("Хочу прочитать"), on_screen())
                check(
                    shows("Автор: Мария Садова")
                        and shows("Серия: Садовый цикл"),
                    on_screen()
                )
                tap_text("Читать")
            end),
            after(
                function()
                    return reader()
                        and reader().document
                        and app().reading_sync ~= nil
                        and reader().document.file == app().books:file("litres:9101")
                end,
                60,
                "the LitRes book never opened",
                function()
                    local b = library_book("9101")
                    check(b and b.shelf_state == "reading", "not in «Читаю»")
                    local idx = app().books:index("litres:9101")
                    reader().rolling:onGotoXPointer(Fb3Path.to_xpointer(idx, "/1/5/3/41/1.12"))
                end
            ),
            after(function()
                for _, p in ipairs(lmock_json("GET", "/test/positions")) do
                    if p.art == 9101 then
                        return true
                    end
                end
            end, 30, "the position never reached LitRes", function() end),
        })(done)
    end),
}

scenarios[#scenarios + 1] = {
    name = "showcase_switch",
    run = back_to_library(function(done)
        G_reader_settings:delSetting("lacet_showcase")
        app().shell:show("showcase")
        steps({
            after(
                function()
                    local st = app().catalog.views.yandex
                    return st and st.res and not st.busy and not app().shell.refresh_pending
                end,
                30,
                "Yandex's showcase never came",
                function()
                    UIManager:forceRePaint()
                    for _, want in ipairs({
                        "Яндекс Книги",
                        "Литрес",
                        "Новое в подписке ›",
                    }) do
                        check(shows(want), "no «" .. want .. "»: " .. on_screen())
                    end
                    local titles = {}
                    for _, sec in ipairs(app().catalog.views.yandex.res.sections) do
                        titles[#titles + 1] = sec.title
                    end
                    check(
                        table.concat(titles, "|") == "Новое в подписке|Популярное",
                        table.concat(titles, "|")
                    )
                    check(
                        not shows("Слушать в дороге ›") and not shows("promo_internal ›"),
                        on_screen()
                    )
                    shot("showcase-yandex")
                    tap_text("Новое в подписке ›")
                end
            ),
            -- the section's list: what the showcase gave, then its next items from Yandex
            after(list_loaded, 30, "the Yandex section's list never loaded", function()
                local top = app().shell:top()
                local ids = {}
                for _, b in ipairs(top.items) do
                    ids[#ids + 1] = b.id
                end
                check(
                    table.concat(ids, ",") == "book-21,book-24,book-25,book-26,book-22,book-28,book-29",
                    table.concat(ids, ",")
                )
                app().shell:pop()
                tap_text("Литрес")
            end),
            after(
                function()
                    local st = app().catalog.views.litres
                    return st and st.res and not st.busy and not app().shell.refresh_pending
                end,
                30,
                "LitRes's showcase never came",
                function()
                    UIManager:forceRePaint()
                    check(shows("Рекомендуем вам ›"), on_screen())
                    local titles = {}
                    for _, sec in ipairs(app().catalog.views.litres.res.sections) do
                        titles[#titles + 1] = sec.title
                    end
                    check(
                        table.concat(titles, "|")
                            == "Рекомендуем вам|Новинки по подписке|Популярное по подписке",
                        table.concat(titles, "|")
                    )
                    check(
                        G_reader_settings:readSetting("lacet_showcase") == "litres",
                        "the choice is not kept"
                    )
                    shot("showcase-litres")
                    tap_text("Новинки по подписке ›")
                end
            ),
            after(list_loaded, 30, "the section's list never loaded", function()
                check(#app().shell:top().items == 3, "items " .. #app().shell:top().items)
                app().shell:pop()
            end),
        })(done)
    end),
}

scenarios[#scenarios + 1] = {
    name = "showcase_offline",
    run = function(done)
        lmock("POST", "/test/down")
        app().catalog.views = {}
        app().shell:show("showcase")
        steps({
            after(
                function()
                    local st = app().catalog.views.litres
                    return st and st.info and st.info.err and not app().shell.refresh_pending
                end,
                30,
                "no failure without network",
                function()
                    UIManager:forceRePaint()
                    check(
                        shows("Показана сохранённая витрина"),
                        "no mark: " .. on_screen()
                    )
                    check(
                        shows("Рекомендуем вам ›"),
                        "the kept showcase is not shown: " .. on_screen()
                    )
                    shot("showcase-offline")
                    lmock("POST", "/test/up")
                    app():on_network()
                    app().shell:show("showcase")
                end
            ),
            after(
                function()
                    local st = app().catalog.views.litres
                    return st and st.info and not st.info.cached and not app().shell.refresh_pending
                end,
                30,
                "not loaded again when the network came back",
                function()
                    UIManager:forceRePaint()
                    check(
                        not shows("Показана сохранённая витрина"),
                        "the mark stayed: " .. on_screen()
                    )
                end
            ),
        })(function(ok, err)
            lmock("POST", "/test/up")
            done(ok, err)
        end)
    end,
}

scenarios[#scenarios + 1] = {
    name = "showcase_litres_no_subscription",
    run = function(done)
        lmock("POST", "/test/subscription?active=0")
        app().catalog.views.litres = nil
        app().shell:show("showcase")
        after(
            function()
                local st = app().catalog.views.litres
                return st
                    and st.info
                    and not st.info.cached
                    and not st.busy
                    and not app().shell.refresh_pending
            end,
            30,
            "the showcase never came",
            function()
                lmock("POST", "/test/subscription?active=1")
                UIManager:forceRePaint()
                check(
                    shows("Подписка Литреса закончилась"),
                    "no note: " .. on_screen()
                )
                check(black("Подписка Литреса закончилась"), "the note is pale")
                check(shows("Рекомендуем вам ›"), on_screen())
                check(
                    not shows("Новинки по подписке ›"),
                    "a section of the subscription: " .. on_screen()
                )
                check(shows("только покупка"), "the books are not pale: " .. on_screen())
                shot("showcase-no-subscription")
            end
        )(function(ok, err)
            lmock("POST", "/test/subscription?active=1")
            app().catalog.views.litres = nil
            done(ok, err)
        end)
    end,
}

-- What a card offers, decided on what is known (no network): a book of the library Yandex no
-- longer gives is not «Продолжить»; a book Yandex has a card for is not «Хочу прочитать».
quick("card_offers_only_what_works", function()
    local Card = require("lacet.ui.screens.card")
    local function texts_of(screen)
        local list, why = Card.actions(ctx(), screen)
        local out = {}
        for _, a in ipairs(list or {}) do
            out[#out + 1] = a.text
        end
        return table.concat(out, "|"), why
    end
    local found = assert(require("lacet.core.book").new({
        provider = "yandex",
        id = "book-77",
        title = "Есть у Яндекса",
        in_library = true,
    }))
    local list = texts_of({ book = found, details = { book = found, readable = true, authors = {} } })
    check(list == "Читать", "a book Yandex has a card for: " .. list)
    local mine = library_book("book-09")
    check(mine and not app().books:whole(mine.ref), "book-09 is not a library book that is not here whole")
    local why
    list, why = texts_of({ book = mine, details = { book = mine, readable = false, authors = {} } })
    check(
        list == "" and why == "Недоступна по вашей подписке",
        "unreadable library book: " .. list
    )
end)

-- Signed in again (maybe as someone else): the showcase is not the one of before.
scenarios[#scenarios + 1] = {
    name = "showcase_after_account_change",
    run = function(done)
        local function asked()
            local n = 0
            for _, r in ipairs(lmock_json("GET", "/test/requests")) do
                n = n + (r.path:find("^/api/arts/personal%-recommendations") and 1 or 0)
            end
            return n
        end
        Showcase.actions.choose(ctx(), "litres")
        app().shell:show("showcase")
        local before
        later(2, function()
            before = asked()
            app().events:emit("account_changed", "litres")
            app().shell:show("showcase")
        end)(function(ok, err)
            if not ok then
                return done(ok, err)
            end
            after(function()
                return asked() > before
            end, 15, "the showcase was not loaded again", function() end)(done)
        end)
    end,
}

-- A book opens: the app window is closed (KOReader frees what it showed: a TextBoxWidget its
-- picture); the book closed, the same window is shown again and must paint (CI 2026-12-01).
quick("window_shown_again_after_a_book", function()
    local Card = require("lacet.ui.screens.card")
    app().shell:show("search")
    app().shell:push(Card.screen(library_book("book-02")))
    UIManager:forceRePaint()
    UIManager:close(app().shell)
    UIManager:forceRePaint()
    UIManager:show(app().shell)
    UIManager:forceRePaint()
    check(UIManager:isWidgetShown(app().shell), "the window is not back")
    app().shell:pop()
end)

-- The service's letter on a cover is small in its corner box: KOReader scales a font's size by the
-- screen's density, so a size taken from pixels must not be scaled again (device photo, 0.8.0).
quick("cover_badge_letter_is_small", function()
    local Cover = require("lacet.ui.kit.cover")
    local book = library_book("book-02")
    for _, w in ipairs({ Base.px(60), Base.px(120), Base.px(240) }) do
        local cover = Cover.new({ book = book, width = w, height = math.floor(w * 1.5), app = app() })
        local box = cover.badge
        local side = box:getSize().w
        local mark
        local function walk(x)
            if type(x) == "table" then
                if x.text == "Я" then
                    mark = x
                end
                for _, c in ipairs(x) do
                    walk(c)
                end
            end
        end
        walk(box)
        check(mark, "no letter in the badge")
        local px = mark.face.size
        local inner = side - 2 * Base.px(1) -- its frame
        -- a seventh of the cover, a little more than 0.8.1's eighth (the author: «чутка больше»)
        local want = math.max(math.floor(w / 7), Base.px(10))
        check(
            math.abs(inner - want) <= 1,
            "the box is " .. inner .. " px on a " .. w .. " px cover, not " .. want
        )
        check(
            px >= side * 0.5 and px <= side * 0.6,
            "the letter is " .. px .. " px in a " .. side .. " px box"
        )
    end
end)

-- Searching, the lists, the showcases and the cards write nothing to the accounts.
scenarios[#scenarios + 1] = {
    name = "catalog_reads_only",
    run = function(done)
        local ymark, lmark
        steps({
            after(
                function()
                    return app().sync:pending("yandex:book-21") == nil
                        and app().sync:pending("litres:9101") == nil
                end,
                30,
                "positions still going",
                function()
                    ymark = #mock_json("GET", "/test/requests")
                    lmark = #lmock_json("GET", "/test/requests")
                    app().catalog.views = {}
                    app().shell:show("showcase")
                end
            ),
            after(
                function()
                    local st = app().catalog.views.litres
                    return st and st.info and not st.info.cached and not st.busy
                end,
                30,
                "no showcase",
                function()
                    Showcase.actions.choose(ctx(), "yandex")
                end
            ),
            after(
                function()
                    local st = app().catalog.views.yandex
                    return st
                        and st.info
                        and not st.info.cached
                        and not st.busy
                        and not app().shell.refresh_pending
                end,
                30,
                "no Yandex showcase",
                function()
                    UIManager:forceRePaint()
                    tap_text("Новое в подписке ›")
                end
            ),
            -- a section's list read to its end: its next items come from Yandex by a read
            after(list_loaded, 30, "the section's list never loaded", function()
                check(#app().shell:top().items == 7, "items " .. #app().shell:top().items)
                app().shell:pop()
            end),
            search_for("сад", function(d)
                tap_text("Автор · 14 произведений")
                after(list_loaded, 30, "no author's list", function()
                    app().shell:pop()
                    tap_text("Вишнёвый сад и другие пьесы")
                end)(function(ok, err)
                    if not ok then
                        return d(ok, err)
                    end
                    after(card_loaded, 30, "no card", function()
                        app().shell:pop()
                        tap_text("Яндекс Книги ›")
                    end)(d)
                end)
            end),
            after(list_loaded, 30, "no list", function()
                app().shell:pop()
                tap_text("Литрес · 4 ›")
            end),
            after(list_loaded, 30, "no LitRes list", function()
                app().shell:pop()
                tap_text("Сад сквозь стекло")
            end),
            after(card_loaded, 30, "no LitRes card", function()
                app().shell:pop()
                local w = writes_since(ymark, lmark)
                check(#w == 0, "writes: " .. table.concat(w, "; "))
            end),
        })(done)
    end,
}

-- The session ends: one quiet sign-in with the saved password. The password changed: expired.
scenarios[#scenarios + 1] = {
    name = "litres_session_ends",
    run = back_to_library(function(done)
        lmock("POST", "/test/expire")
        app().library:refresh({ force = true })
        steps({
            after(
                function()
                    local c = app().credentials:get("litres")
                    return c and c.sid == "mock-sid-2" and not app().shell.refresh_pending
                end,
                30,
                "no quiet sign-in",
                function()
                    check(app().providers:get("litres").account():state() == "signed_in", "not signed in")
                    lmock("POST", "/test/password?value=changed")
                    lmock("POST", "/test/expire")
                    app().shell.last_notice = nil
                    app().library:refresh({ force = true })
                end
            ),
            after(
                function()
                    return app().shell.last_notice ~= nil
                end,
                30,
                "no notice of the ended session",
                function()
                    check(
                        app().shell.last_notice
                            == "Литрес: сессия истекла. Войдите снова в Настройках",
                        tostring(app().shell.last_notice)
                    )
                    check(app().providers:get("litres").account():state() == "expired", "not expired")
                    local c = app().credentials:get("litres")
                    check(c.password == nil and c.login == "reader@example.com", "the password stayed")
                    check(library_book("9001"), "the library went")
                end
            ),
        })(done)
    end),
}

-- The power button asks what to do: leave, sleep, or turn the Kindle off. A Kindle stands in for
-- the emulator, which can do neither of the last two.
quick("power_menu", function()
    app().shell:show("settings")
    local kindle = {
        canSuspend = function()
            return true
        end,
        isKindle = function()
            return true
        end,
    }
    local dialog = settings_screen().actions.power(ctx(), kindle)
    UIManager:forceRePaint()
    local said = texts(dialog)
    local want =
        { "Выйти из приложения", "Сон", "Выключить устройство" }
    local at = 0
    for _, t in ipairs(said) do
        if t == want[at + 1] then
            at = at + 1
        end
    end
    check(at == 3, "menu: " .. table.concat(said, " | "))
    check(settings_screen().actions.power(ctx(), kindle) == dialog, "a second menu over the first")
    shot("power-menu")
    -- a tap beside it: nothing happens, the menu goes
    local W, H = screen_size()
    tap_at(W / 2, H - 5)
    check(not UIManager:isWidgetShown(dialog), "the menu stayed after a tap beside it")
    check(UIManager:isWidgetShown(app().shell), "the app went away")
end)

-- «Сон» from the menu: the same way as the power key (UIManager:suspend), on the next tick.
scenarios[#scenarios + 1] = {
    name = "power_menu_sleep",
    run = function(done)
        local kindle = {
            canSuspend = function()
                return true
            end,
            isKindle = function()
                return true
            end,
        }
        local suspend, slept = UIManager.suspend, 0
        UIManager.suspend = function()
            slept = slept + 1
        end
        local dialog = settings_screen().actions.power(ctx(), kindle)
        for _, row in ipairs(dialog.buttontable.buttons_layout) do
            for _, b in ipairs(row) do
                if b.text == "Сон" then
                    b.callback()
                end
            end
        end
        after(
            function()
                return slept > 0
            end,
            5,
            "«Сон» did not put the device to sleep",
            function()
                check(slept == 1, "slept " .. slept .. " times")
                check(not UIManager:isWidgetShown(dialog), "the menu stayed after «Сон»")
            end
        )(function(ok, err)
            UIManager.suspend = suspend
            done(ok, err)
        end)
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
    local reported = false
    local function report(ok, err)
        if reported then
            return
        end
        reported = true
        results[#results + 1] = { name = s.name, ok = ok, err = not ok and tostring(err) or nil }
        log(s.name, ok and "ok" or ("FAIL " .. tostring(err)))
        UIManager:nextTick(function()
            run(i + 1)
        end)
    end
    -- A scenario that fails before its first wait is a failure, not the end of the run.
    local fine, err = pcall(s.run, report)
    if not fine then
        report(false, err)
    end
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
