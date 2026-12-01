-- «Настройки»: «Аккаунт» (a row per service: sign in or out); in app mode «Чтение» (the clock
-- on the page, page-turn animation, the dark theme, how often the screen flashes) and «Сон»
-- (the sleep screen, the cover's fit and cut, minutes before sleep); «Обновления» (automatic
-- checks on or off, «Проверить сейчас»), «О программе». Rows that do not fit go on further
-- pages. The power button asks what to do: leave the app, sleep, or turn the Kindle off
-- (platform/power.lua; in app mode KOReader's own menus are out of sight, so this is the way).
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Event = require("ui/event")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local Notification = require("ui/widget/notification")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")
local Choice = require("pereplet.ui.kit.choice")
local IconButton = require("pereplet.ui.kit.iconbutton")
local Pager = require("pereplet.ui.kit.pager")
local Pages = require("pereplet.core.pages")
local SignIn = require("pereplet.ui.screens.signin_yandex")
local SignInLitres = require("pereplet.ui.screens.signin_litres")
local Sleep = require("pereplet.core.sleep")

local PAD = 24

local Settings = { title = "Настройки", listens = { account_changed = true, signed_out = true } }

function Settings.sign_out_question(p)
    return "Выйти из " .. (p.title_genitive or p.title) .. "?"
end

-- What a tap on a row does; the UI scenarios call these too.
Settings.actions = {}

-- The power button: its menu. device: KOReader's Device (a stand-in in the UI scenarios).
function Settings.actions.power(ctx, device)
    local Power = require("pereplet.platform.power")
    return Power.show({
        device = device or Device,
        app_mode = require("pereplet.platform.appmode").enabled(),
        on_exit = function()
            ctx.shell:close_app()
        end,
        suspend = function()
            UIManager:suspend()
        end,
        off = function()
            local sleep = ctx.app.sleep
            local ok, choice = pcall(function()
                return sleep and sleep:current()
            end)
            Power.off({
                screensaver = require("ui/screensaver"),
                ui_manager = UIManager,
                event = Event,
                settings = G_reader_settings,
                run = os.execute,
                kindle_screen = ok and choice and choice.screen == "kindle" or false,
            })
        end,
    })
end

-- Each service its own way in: Yandex by a QR code, LitRes by email and password.
function Settings.actions.sign_in(ctx, id)
    if id == "litres" then
        return ctx.shell:push(SignInLitres.screen())
    end
    ctx.shell:push(SignIn.screen())
end

function Settings.actions.sign_out(ctx, id, confirm)
    local p = ctx.app.providers:get(id)
    local go = function()
        ctx.app.accounts:sign_out(id)
    end
    if confirm == false then
        return go()
    end
    UIManager:show(ConfirmBox:new({
        text = Settings.sign_out_question(p),
        ok_text = "Выйти",
        ok_callback = go,
    }))
end

-- The session ended by itself: sign in again, or leave the service (its books go too).
function Settings.actions.expired_choice(ctx, id)
    local p = ctx.app.providers:get(id)
    local dialog
    dialog = ButtonDialog:new({
        title = p.title .. ": сессия истекла",
        buttons = {
            {
                {
                    text = "Выйти",
                    callback = function()
                        UIManager:close(dialog)
                        ctx.app.accounts:sign_out(id)
                    end,
                },
                {
                    text = "Войти снова",
                    callback = function()
                        UIManager:close(dialog)
                        Settings.actions.sign_in(ctx, id)
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
    return dialog
end

function Settings.actions.toggle_updates(ctx)
    local u = ctx.app.updater
    u:set_enabled(not u:enabled())
    ctx.shell:refresh()
end

-- answer(text) is optional: the scenarios listen; a person reads the notification.
function Settings.actions.check_now(ctx, answer)
    UIManager:show(Notification:new({ text = "Проверяем обновления…" }))
    ctx.app.updater:check_now(function(text)
        UIManager:show(Notification:new({ text = text }))
        if answer then
            answer(text)
        end
    end)
end

-- «Чтение» and «Сон»: KOReader's own settings and ours, written as KOReader writes them.
local function saved(key, value)
    G_reader_settings:saveSetting(key, value)
end

local function refresh(ctx)
    if ctx.shell then
        ctx.shell:refresh()
    end
end

function Settings.actions.set_clock(ctx, on)
    saved("pereplet_reading_clock", on)
    local view = ctx.app.reading_view
    if view and view.repaint_margin then
        view:repaint_margin()
    end
    refresh(ctx)
end

function Settings.actions.set_swipe(ctx, on)
    saved("swipe_animations", on)
    refresh(ctx)
end

-- As KOReader's own menu does it: whoever is under us (the reader or the file manager) inverts.
function Settings.actions.toggle_dark(ctx)
    UIManager:broadcastEvent(Event:new("ToggleNightMode"))
    refresh(ctx)
end

function Settings.actions.set_refresh(ctx, value)
    saved("full_refresh_count", value)
    UIManager:setRefreshRate(value, value)
    refresh(ctx)
end

local function sleep_changed(ctx, key, value)
    saved(key, value)
    if ctx.app.sleep then
        ctx.app.sleep:refresh()
    end
    refresh(ctx)
end

function Settings.actions.set_sleep_screen(ctx, key)
    sleep_changed(ctx, "pereplet_sleep_screen", key)
end

function Settings.actions.set_cover_fit(ctx, key)
    sleep_changed(ctx, "pereplet_sleep_cover_fit", key)
end

function Settings.actions.set_cover_crop(ctx, key)
    sleep_changed(ctx, "pereplet_sleep_cover_crop", key)
end

-- KOReader's autosuspend plugin reads the timeout once: its timers are started again with the
-- new one, as its own menu does.
-- The shortcut among the books: «Ляссе» or «Книги», put in place at once.
function Settings.actions.set_shortcut(ctx, key)
    local ok, err = ctx.app.shortcut:set(key)
    if not ok and err then
        UIManager:show(Notification:new({ text = "Не удалось сменить ярлык" }))
    end
    ctx.shell:refresh()
end

function Settings.actions.set_sleep_minutes(ctx, minutes)
    local seconds = minutes * 60
    saved("auto_suspend_timeout_seconds", seconds)
    local ui = require("apps/reader/readerui").instance or require("apps/filemanager/filemanager").instance
    local a = ui and ui.autosuspend
    if a then
        a:_unschedule()
        if a._unschedule_kindle then
            a:_unschedule_kindle()
        end
        a.auto_suspend_timeout_seconds = seconds
        a:_start()
        if a._start_kindle then
            a:_start_kindle()
        end
    end
    refresh(ctx)
end

local function section(title)
    return FrameContainer:new({
        bordersize = 0,
        padding = 0,
        padding_left = Base.px(PAD),
        padding_top = Base.px(24),
        padding_bottom = Base.px(6),
        Base.text(title, 15, { bold = true, color = Base.GREY }),
    })
end

-- A row: the label (with a grey line under it, if any) on the left, a value on the right.
local function row(width, label, note, value, callback)
    local inner = width - 2 * Base.px(PAD)
    local h = Base.px(note and 76 or 60)
    local right = Base.text(value or "", 18, { bold = callback ~= nil })
    local room = inner - right:getSize().w - Base.px(16)
    local left = VerticalGroup:new({ align = "left", Base.text(label, 19, { max_width = room }) })
    if note then
        left[2] = Base.gap(Base.px(4))
        left[3] = Base.text(note, 15, { color = Base.GREY, max_width = room })
    end
    local content = OverlapGroup:new({
        dimen = Geom:new({ w = inner, h = h }),
        LeftContainer:new({ dimen = Geom:new({ w = inner, h = h }), left }),
        RightContainer:new({ dimen = Geom:new({ w = inner, h = h }), right }),
    })
    local w = VerticalGroup:new({
        align = "left",
        FrameContainer:new({ bordersize = 0, padding = 0, padding_left = Base.px(PAD), content }),
        LineWidget:new({ dimen = Geom:new({ w = width, h = Size.line.thin }), background = Base.LIGHT }),
    })
    if callback then
        return Base.tap(w, callback)
    end
    return w
end

local ACCOUNT = {
    signed_in = { "Вход выполнен", "Выйти" },
    expired = { "Сессия истекла", "Войти или выйти ›" },
    signed_out = { "Вход не выполнен", "Войти ›" },
}

local function on_off(on)
    return on and "Вкл" or "Выкл"
end

local function label_of(list, value)
    for _, item in ipairs(list) do
        if (item.key or item.value) == value then
            return item.label
        end
    end
    return ""
end

-- A row whose value is chosen from a list.
local function choose(ctx, width, opts)
    local labels, selected = {}, 1
    for i, item in ipairs(opts.list) do
        labels[i] = item.label
        if (item.key or item.value) == opts.value then
            selected = i
        end
    end
    return row(width, opts.label, opts.note, label_of(opts.list, opts.value) .. " ›", function()
        Choice.show({
            title = opts.label,
            labels = labels,
            selected = selected,
            pick = function(i)
                local item = opts.list[i]
                opts.set(ctx, item.key or item.value)
            end,
        })
    end)
end

local FIT_NOTES = {
    fill = "Без полей, лишнее по краям срезается",
    fit = "Обложка целиком, по краям поля",
    stretch = "Без полей, пропорции чуть меняются",
}

-- The minutes as a list of choices.
local MINUTES = {}
for i, m in ipairs(Sleep.MINUTES) do
    MINUTES[i] = { value = m, label = m .. " мин" }
end

local function reading_rows(ctx, width, add)
    local a = Settings.actions
    local clock = G_reader_settings:readSetting("pereplet_reading_clock") ~= false
    add(section("ЧТЕНИЕ"), true)
    add(row(width, "Часы на странице", nil, on_off(clock), function()
        a.set_clock(ctx, not clock)
    end))
    if Device:canDoSwipeAnimation() then
        local swipe = G_reader_settings:isTrue("swipe_animations")
        add(row(width, "Анимация листания", nil, on_off(swipe), function()
            a.set_swipe(ctx, not swipe)
        end))
    end
    add(row(width, "Тёмная тема", nil, on_off(G_reader_settings:isTrue("night_mode")), function()
        a.toggle_dark(ctx)
    end))
    add(choose(ctx, width, {
        label = "Обновление экрана",
        note = "Вспышка стирает следы прошлых страниц",
        list = Sleep.REFRESH,
        value = Sleep.pick(
            Sleep.REFRESH,
            G_reader_settings:readSetting("full_refresh_count"),
            Sleep.DEFAULTS.refresh
        ),
        set = a.set_refresh,
    }))
end

local function sleep_rows(ctx, width, add)
    local a = Settings.actions
    local d = Sleep.DEFAULTS
    local screen = Sleep.pick(Sleep.SCREENS, G_reader_settings:readSetting("pereplet_sleep_screen"), d.screen)
    local fit = Sleep.pick(Sleep.FITS, G_reader_settings:readSetting("pereplet_sleep_cover_fit"), d.fit)
    local note = "Что видно, пока Kindle спит"
    if not Device:supportsScreensaver() then
        note = "Заставку на этом Kindle показывает сама система"
    elseif screen == "own" then
        note = "Новейшая картинка из папки pereplet-screensaver"
    end
    add(section("СОН"), true)
    add(choose(ctx, width, {
        label = "Заставка",
        note = note,
        list = Sleep.SCREENS,
        value = screen,
        set = a.set_sleep_screen,
    }))
    add(choose(ctx, width, {
        label = "Обложка",
        note = FIT_NOTES[fit],
        list = Sleep.FITS,
        value = fit,
        set = a.set_cover_fit,
    }))
    if fit == "fill" then
        add(choose(ctx, width, {
            label = "Обрезать",
            note = "Что срезать, если обложка выше экрана",
            list = Sleep.CROPS,
            value = Sleep.pick(
                Sleep.CROPS,
                G_reader_settings:readSetting("pereplet_sleep_cover_crop"),
                d.crop
            ),
            set = a.set_cover_crop,
        }))
    end
    local seconds = G_reader_settings:readSetting("auto_suspend_timeout_seconds") or d.minutes * 60
    add(choose(ctx, width, {
        label = "Уходить в сон через",
        list = MINUTES,
        value = Sleep.MINUTES[Sleep.nearest(Sleep.MINUTES, seconds / 60)],
        set = a.set_sleep_minutes,
    }))
end

function Settings.build(ctx, width, height)
    local app = ctx.app
    local power = IconButton:new({
        name = "power",
        size = Base.px(36),
        callback = function()
            Settings.actions.power(ctx)
        end,
    })
    local heading = Base.text("Настройки", 28, { bold = true, face = "tfont" })
    local inner = width - 2 * Base.px(PAD)
    local head_h = math.max(heading:getSize().h, power:getSize().h)
    power.overlap_align = "right"
    local head = FrameContainer:new({
        bordersize = 0,
        padding = Base.px(PAD),
        padding_bottom = 0,
        OverlapGroup:new({ dimen = Geom:new({ w = inner, h = head_h }), heading, power }),
    })
    local items, sticky = {}, {}
    local function add(w, is_heading)
        items[#items + 1] = w
        sticky[#items] = is_heading or nil
    end
    add(section("АККАУНТ"), true)
    for _, p in ipairs(app.providers:all()) do
        local state = p.account():state()
        local texts = ACCOUNT[state] or ACCOUNT.signed_out
        add(row(width, p.title, texts[1], texts[2], function()
            if state == "signed_in" then
                Settings.actions.sign_out(ctx, p.id)
            elseif state == "expired" then
                Settings.actions.expired_choice(ctx, p.id)
            else
                Settings.actions.sign_in(ctx, p.id)
            end
        end))
    end
    if require("pereplet.platform.appmode").enabled() then
        reading_rows(ctx, width, add)
        sleep_rows(ctx, width, add)
    end
    if app.updater then
        add(section("ОБНОВЛЕНИЯ"), true)
        add(
            row(
                width,
                "Проверять обновления",
                nil,
                on_off(app.updater:enabled()),
                function()
                    Settings.actions.toggle_updates(ctx)
                end
            )
        )
        add(row(width, "Проверить сейчас", nil, "›", function()
            Settings.actions.check_now(ctx)
        end))
    end
    add(section("О ПРОГРАММЕ"), true)
    if app.shortcut then
        local Shortcut = require("pereplet.platform.shortcut")
        add(choose(ctx, width, {
            label = "Обложка ярлыка",
            note = "Ярлык приложения среди книг Kindle",
            list = Shortcut.VARIANTS,
            value = app.shortcut:variant(),
            set = Settings.actions.set_shortcut,
        }))
    end
    add(row(width, "Версия", nil, tostring(app.version)))

    local heights = {}
    for i, w in ipairs(items) do
        heights[i] = w:getSize().h
    end
    local room = (height or math.huge) - head:getSize().h
    local split = Pages.split(heights, room, sticky)
    if #split > 1 then
        split = Pages.split(heights, room - Pager.footer_height(), sticky)
    end
    local pages = {}
    for i, indices in ipairs(split) do
        local group = VerticalGroup:new({ align = "left" })
        for _, k in ipairs(indices) do
            group[#group + 1] = items[k]
        end
        pages[i] = group
    end
    local page = Pages.clamp(ctx.shell and ctx.shell.settings_page, #pages)
    if #pages == 1 then
        return VerticalGroup:new({ align = "left", head, pages[1] })
    end
    return VerticalGroup:new({
        align = "left",
        head,
        Pager:new({
            width = width,
            height = room,
            pages = pages,
            page = page,
            on_turn = function(p)
                ctx.shell.settings_page = p
                ctx.shell:refresh()
            end,
        }),
    })
end

return Settings
