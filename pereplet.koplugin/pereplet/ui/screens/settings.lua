-- «Настройки»: «Аккаунт» (a row per service: sign in or out), «Обновления» (automatic checks
-- on or off, «Проверить сейчас»), «О программе». The power button closes the app (in app mode
-- KOReader's own menus are out of sight, so this is the way out).
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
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
local IconButton = require("pereplet.ui.kit.iconbutton")
local SignIn = require("pereplet.ui.screens.signin_yandex")

local PAD = 24

local Settings = { title = "Настройки", listens = { account_changed = true, signed_out = true } }

function Settings.sign_out_question(p)
    return "Выйти из " .. (p.title_genitive or p.title) .. "?"
end

-- What a tap on a row does; the UI scenarios call these too.
Settings.actions = {}

function Settings.actions.sign_in(ctx)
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
    local left = VerticalGroup:new({ align = "left", Base.text(label, 19) })
    if note then
        left[2] = Base.gap(Base.px(4))
        left[3] = Base.text(note, 15, { color = Base.GREY })
    end
    local content = OverlapGroup:new({
        dimen = Geom:new({ w = inner, h = h }),
        LeftContainer:new({ dimen = Geom:new({ w = inner, h = h }), left }),
        RightContainer:new({
            dimen = Geom:new({ w = inner, h = h }),
            Base.text(value or "", 18, { bold = callback ~= nil }),
        }),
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

function Settings.build(ctx, width)
    local app = ctx.app
    local power = IconButton:new({
        name = "power",
        size = Base.px(36),
        callback = function()
            ctx.shell:close_app()
        end,
    })
    local heading = Base.text("Настройки", 28, { bold = true, face = "tfont" })
    local inner = width - 2 * Base.px(PAD)
    local head_h = math.max(heading:getSize().h, power:getSize().h)
    power.overlap_align = "right"
    local body = VerticalGroup:new({
        align = "left",
        FrameContainer:new({
            bordersize = 0,
            padding = Base.px(PAD),
            padding_bottom = 0,
            OverlapGroup:new({ dimen = Geom:new({ w = inner, h = head_h }), heading, power }),
        }),
        section("АККАУНТ"),
    })
    for _, p in ipairs(app.providers:all()) do
        local state = p.account():state()
        local texts = ACCOUNT[state] or ACCOUNT.signed_out
        body[#body + 1] = row(width, p.title, texts[1], texts[2], function()
            if state == "signed_in" then
                Settings.actions.sign_out(ctx, p.id)
            elseif state == "expired" then
                Settings.actions.expired_choice(ctx, p.id)
            else
                Settings.actions.sign_in(ctx, p.id)
            end
        end)
    end
    if app.updater then
        body[#body + 1] = section("ОБНОВЛЕНИЯ")
        body[#body + 1] = row(
            width,
            "Проверять обновления",
            nil,
            app.updater:enabled() and "Вкл" or "Выкл",
            function()
                Settings.actions.toggle_updates(ctx)
            end
        )
        body[#body + 1] = row(width, "Проверить сейчас", nil, "›", function()
            Settings.actions.check_now(ctx)
        end)
    end
    body[#body + 1] = section("О ПРОГРАММЕ")
    body[#body + 1] = row(width, "Версия", nil, tostring(app.version))
    return body
end

return Settings
