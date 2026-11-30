local Power = require("pereplet.platform.power")

-- Stand-ins that write down what is done to them, in order.
local function recorder()
    local log = {}
    local function add(s)
        log[#log + 1] = s
    end
    local deps = {
        screensaver = {
            setup = function(_, event)
                add("setup:" .. tostring(event))
            end,
            show = function()
                add("show")
            end,
        },
        ui_manager = {
            forceRePaint = function()
                add("repaint")
            end,
            broadcastEvent = function(_, ev)
                add("event:" .. ev.handler:gsub("^on", "") .. (ev.args[1].keep_screensaver and ":keep" or ""))
            end,
            quit = function()
                add("quit")
            end,
        },
        event = {
            new = function(_, name, args)
                return { handler = "on" .. name, args = { args } }
            end,
        },
        settings = {
            flush = function()
                add("flush")
            end,
        },
        run = function(cmd)
            add("run:" .. cmd)
        end,
    }
    return deps, log
end

describe("Power menu", function()
    it("test_kindle_app_items", function()
        expect(Power.items({ app_mode = true, can_suspend = true, is_kindle = true })):to_equal({
            { id = "exit", text = "Выйти из приложения" },
            { id = "sleep", text = "Сон" },
            { id = "off", text = "Выключить устройство" },
        })
    end)

    it("test_plugin_mode_items", function()
        expect(Power.items({ app_mode = false, can_suspend = true, is_kindle = true })):to_equal({
            { id = "exit", text = "Вернуться в KOReader" },
            { id = "sleep", text = "Сон" },
        })
    end)

    it("test_items_follow_the_device", function()
        expect(Power.items({ app_mode = true, can_suspend = false, is_kindle = false })):to_equal({
            { id = "exit", text = "Выйти из приложения" },
        })
    end)

    it("test_off_order", function()
        local deps, log = recorder()
        Power.off(deps)
        expect(log):to_equal({
            "setup:poweroff",
            "show",
            "repaint",
            "event:Close:keep",
            "flush",
            "run:sync; shutdown -P now || poweroff",
            "run:sleep 30",
            "quit",
        })
        -- Kindle's own sleep screen chosen: no picture of ours
        deps, log = recorder()
        deps.kindle_screen = true
        Power.off(deps)
        -- but the screen is drawn again: the closed menu must not stay on a Kindle that is off
        expect(log[1]):to_be("repaint")
        expect(log[2]):to_be("event:Close:keep")
        expect(#log):to_be(6)
    end)
end)
