-- Signing in to LitRes: email and password on KOReader's keyboard. The app keeps both (the
-- session ends now and then, and the app signs in again by itself).
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local Notification = require("ui/widget/notification")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")

local SignIn = {}

local ID = "litres"
local HINT = "Почта и пароль от Литреса. Пароль хранится на этом Kindle: "
    .. "когда сессия кончается, приложение входит заново само"

-- What to say about a failed sign-in.
function SignIn.message(err)
    if err and err.kind == "auth" then
        return "Неверная почта или пароль"
    end
    if err and err.kind == "network" then
        return "Нет сети"
    end
    return "Не получилось войти. Попробуйте ещё раз"
end

function SignIn.screen()
    local screen = { title = "Вход в Литрес", status = nil, busy = false }

    -- Signs in; also what the dialog calls (and the UI scenarios).
    function screen.submit(ctx, email, password)
        if screen.busy then
            return
        end
        email = (email or ""):match("^%s*(.-)%s*$")
        if email == "" or (password or "") == "" then
            screen.status = "Введите почту и пароль"
            return ctx.shell:refresh()
        end
        screen.email = email
        screen.busy = true
        screen.status = "Входим…"
        ctx.shell:refresh()
        ctx.app.accounts:sign_in(ID, email, password, function(ok, err)
            screen.busy = false
            if ok then
                screen.status = nil
                UIManager:show(Notification:new({ text = "Вы вошли в Литрес" }))
                ctx.shell:show("library")
            else
                screen.status = SignIn.message(err)
                ctx.shell:refresh()
            end
        end)
    end

    local function ask(ctx)
        local p = ctx.app.providers:get(ID)
        local saved = screen.email or (p and p.account().login and p.account():login()) or ""
        local dialog
        dialog = MultiInputDialog:new({
            title = "Вход в Литрес",
            fields = {
                { text = saved, hint = "Почта", input_type = "string" },
                { text = "", hint = "Пароль", text_type = "password" },
            },
            buttons = {
                {
                    {
                        text = "Отмена",
                        id = "close",
                        callback = function()
                            UIManager:close(dialog)
                        end,
                    },
                    {
                        text = "Войти",
                        is_enter_default = true,
                        callback = function()
                            local fields = dialog:getFields()
                            UIManager:close(dialog)
                            screen.submit(ctx, fields[1], fields[2])
                        end,
                    },
                },
            },
        })
        screen.dialog = dialog
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end
    screen.ask = ask

    function screen.build(ctx, width, height)
        local pad = Base.px(24)
        local heading = HorizontalGroup:new({
            align = "center",
            Base.tap(Base.text("‹", 34, { bold = true }), function()
                ctx.shell:pop()
            end),
            HorizontalSpan:new({ width = Base.px(16) }),
            Base.text(screen.title, 24, { bold = true }),
        })
        local text_w = width - 2 * pad
        local body = VerticalGroup:new({ align = "center" })
        body[#body + 1] = TextBoxWidget:new({
            text = HINT,
            face = Font:getFace("cfont", 18),
            width = math.min(text_w, Base.px(460)),
            alignment = "center",
        })
        body[#body + 1] = Base.gap(Base.px(24))
        body[#body + 1] = Button:new({
            text = "Войти",
            text_font_size = 18,
            radius = Base.px(8),
            width = Base.px(240),
            enabled = not screen.busy,
            callback = function()
                ask(ctx)
            end,
        })
        body[#body + 1] = Base.gap(Base.px(20))
        body[#body + 1] =
            Base.text(screen.status or " ", 18, { bold = screen.status ~= nil and not screen.busy })
        local head = FrameContainer:new({ bordersize = 0, padding = pad, heading })
        return VerticalGroup:new({
            align = "left",
            head,
            CenterContainer:new({
                dimen = Geom:new({ w = width, h = height - head:getSize().h - pad }),
                body,
            }),
        })
    end

    return screen
end

return SignIn
