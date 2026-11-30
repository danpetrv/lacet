-- The power button in the settings: a menu, not an exit at once. Leave the app (in someone's
-- own KOReader, go back to it), put the device to sleep, or turn a Kindle off — KOReader cannot
-- do the last on a Kindle, and in app mode its own menus are out of sight.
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

-- Turns a Kindle off with the sleep picture left on the screen (unless Kindle's own sleep screen
-- is chosen), the open book closed with its place kept and the settings on disk first.
-- deps: screensaver, ui_manager, event (ui/event), settings, run (os.execute), kindle_screen.
function Power.off(deps)
    local UIManager = deps.ui_manager
    if not deps.kindle_screen then
        deps.screensaver:setup("poweroff")
        deps.screensaver:show()
        UIManager:forceRePaint()
    end
    UIManager:broadcastEvent(deps.event:new("Close", { keep_screensaver = true }))
    deps.settings:flush()
    deps.run("sync; shutdown -P now || poweroff")
    -- The system is going down. Ending now would bring the Kindle's own screens up meanwhile;
    -- if it does not go down at all, this is the wait before they come back.
    deps.run("sleep 30")
    UIManager:quit()
end

return Power
