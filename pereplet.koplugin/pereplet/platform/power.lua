-- ⏻ in «Настройки» opens a choice instead of quitting straight away. In app mode the person sees
-- none of KOReader's own menus, so these three are all they have: leave (back to KOReader when
-- Pereplet is a plugin there), sleep now, or switch the Kindle off — KOReader v2026.07.1 has no
-- switch-off of its own for a Kindle (canPowerOff is "no" there).
local Power = {}

-- t: app_mode, can_suspend, is_kindle. -> { { id, text }… }, in the menu's order.
function Power.items(t)
    local out = {
        {
            id = "exit",
            text = t.app_mode and "Выйти из приложения" or "Вернуться в KOReader",
        },
    }
    if t.can_suspend then
        out[#out + 1] = { id = "sleep", text = "Сон" }
    end
    if t.app_mode and t.is_kindle then
        out[#out + 1] = { id = "off", text = "Выключить устройство" }
    end
    return out
end

local open -- the menu on screen, if any

-- opts: device (KOReader's Device or a stand-in), app_mode, on_exit, suspend, off. A choice
-- closes the menu and runs on the next tick; a tap beside it only closes it.
function Power.show(opts)
    local UIManager = require("ui/uimanager")
    if open and UIManager:isWidgetShown(open) then
        return open
    end
    local actions = { exit = opts.on_exit, sleep = opts.suspend, off = opts.off }
    local items = Power.items({
        app_mode = opts.app_mode,
        can_suspend = opts.device:canSuspend(),
        is_kindle = opts.device:isKindle(),
    })
    local dialog
    local buttons = {}
    for _, item in ipairs(items) do
        buttons[#buttons + 1] = {
            {
                text = item.text,
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    open = nil
                    UIManager:nextTick(actions[item.id])
                end,
            },
        }
    end
    dialog = require("ui/widget/buttondialog"):new({ buttons = buttons })
    open = dialog
    UIManager:show(dialog)
    return dialog
end

-- Switching a Kindle off. An e-ink screen keeps its last picture with the power gone, so what is
-- drawn now is what the person finds on the device later: the app's sleep picture (unless the
-- Kindle's own sleep screen is chosen — that one we cannot draw), and in any case not the menu
-- that was just tapped. Then the open book closes the usual way (its place and notes saved), the
-- settings reach the disk, and the system is told to halt.
-- deps: screensaver, ui_manager, event (ui/event), settings, run (os.execute), kindle_screen.
function Power.off(deps)
    local UIManager = deps.ui_manager
    if not deps.kindle_screen then
        deps.screensaver:setup("poweroff")
        deps.screensaver:show()
    end
    UIManager:forceRePaint()
    UIManager:broadcastEvent(deps.event:new("Close", { keep_screensaver = true }))
    deps.settings:flush()
    deps.run("sync; shutdown -P now || poweroff")
    -- We stay in the call rather than quit: quitting hands the screen back to the Kindle's
    -- launcher, which would draw over the picture while the halt is under way. Should the halt
    -- not happen, the app leaves after half a minute.
    deps.run("sleep 30")
    UIManager:quit()
end

return Power
