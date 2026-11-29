-- Signing in to Yandex Books: the sign-in link as a QR code for the phone camera, then the code
-- Yandex shows on the phone, typed here.
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputDialog = require("ui/widget/inputdialog")
local Notification = require("ui/widget/notification")
local QRWidget = require("ui/widget/qrwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local Font = require("ui/font")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")

local SignIn = {}

local ID = "yandex"
local HINT =
    "Отсканируйте камерой телефона, войдите и введите код с экрана"

-- What to say about a failed sign-in.
function SignIn.message(err)
    if err and err.kind == "auth" then
        return "Код не подошёл"
    end
    if err and err.kind == "network" then
        return "Нет связи. Проверьте Wi-Fi"
    end
    return "Не получилось войти. Попробуйте ещё раз"
end

function SignIn.screen()
    local screen = { title = "Вход в Яндекс Книги", status = nil, busy = false }

    -- Sends the code; also what the code dialog calls.
    function screen.submit(ctx, code)
        if screen.busy then
            return
        end
        screen.busy = true
        screen.status = "Проверяем код…"
        ctx.shell:refresh()
        ctx.app.accounts:finish(ID, code, function(ok, err)
            screen.busy = false
            if ok then
                screen.status = nil
                UIManager:show(Notification:new({ text = "Вы вошли в Яндекс Книги" }))
                ctx.shell:show("library")
            else
                screen.status = SignIn.message(err)
                ctx.shell:refresh()
            end
        end)
    end

    local function ask_code(ctx)
        local dialog
        dialog = InputDialog:new({
            title = "Код с экрана телефона",
            input_hint = "Код",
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
                            local code = dialog:getInputText()
                            UIManager:close(dialog)
                            screen.submit(ctx, code)
                        end,
                    },
                },
            },
        })
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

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
        local body = VerticalGroup:new({ align = "center" })
        if not screen.url then
            screen.url, screen.url_err = ctx.app.accounts:signin_url(ID)
        end
        local text_w = width - 2 * pad
        if not screen.url then
            body[#body + 1] = Base.text(
                "В этой сборке вход в Яндекс Книги недоступен",
                18
            )
        else
            local side = math.min(width - 2 * pad, Base.px(360), math.floor(Device.screen:getHeight() * 0.4))
            body[#body + 1] = QRWidget:new({ text = screen.url, width = side, height = side })
            body[#body + 1] = Base.gap(Base.px(24))
            body[#body + 1] = TextBoxWidget:new({
                text = HINT,
                face = Font:getFace("cfont", 18),
                width = math.min(text_w, Base.px(420)),
                alignment = "center",
            })
            body[#body + 1] = Base.gap(Base.px(24))
            body[#body + 1] = Button:new({
                text = "Ввести код",
                text_font_size = 18,
                radius = Base.px(8),
                width = Base.px(240),
                enabled = not screen.busy,
                callback = function()
                    ask_code(ctx)
                end,
            })
            body[#body + 1] = Base.gap(Base.px(20))
            body[#body + 1] =
                Base.text(screen.status or " ", 18, { bold = screen.status ~= nil and not screen.busy })
        end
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
