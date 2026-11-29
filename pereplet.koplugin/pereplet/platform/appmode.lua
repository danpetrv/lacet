-- App mode (started from KUAL or the Kindle shortcut): the app window takes the place of
-- KOReader's file manager, and an empty window stack brings the app back instead of quitting.
local UIManager = require("ui/uimanager")

local Shell = require("pereplet.ui.shell")

local AppMode = {}

local SCREENS = {
    library = require("pereplet.ui.screens.library"),
    showcase = require("pereplet.ui.screens.showcase"),
    search = require("pereplet.ui.screens.search"),
    settings = require("pereplet.ui.screens.settings"),
}

function AppMode.enabled()
    return os.getenv("PEREPLET_APP") == "1"
end

local function close_app(app)
    app:on_exit(true)
    if G_reader_settings then
        G_reader_settings:flush()
    end
    UIManager:quit(0)
end

local function show_shell(app)
    if not app.shell then
        app.shell = Shell:new({
            app = app,
            screens = SCREENS,
            on_close_app = function()
                close_app(app)
            end,
        })
    end
    if not UIManager:isWidgetShown(app.shell) then
        UIManager:show(app.shell, "flashui")
    end
end

-- This run works once the window is up and the data directory takes a write.
local function check_health(app)
    if app.was_healthy then
        return
    end
    local ok = app.store:write("health.json", { version = app.version, at = os.time() })
    if ok then
        app:healthy()
    end
end

local gated = false

-- plugin: the plugin instance KOReader just made (with .ui and .app).
function AppMode.install(plugin)
    local app = plugin.app
    if not gated then
        gated = true
        UIManager._gated_quit = function(this)
            -- An explicit quit (our power button, a restart) set the exit code: let it go.
            if this._exit_code then
                return true
            end
            UIManager:nextTick(function()
                show_shell(app)
            end)
            return false
        end
    end
    if plugin.ui and not plugin.ui.document then
        -- The file manager stays under the app window and is never seen.
        plugin.ui.paintTo = function() end
        UIManager:nextTick(function()
            show_shell(app)
            UIManager:nextTick(function()
                check_health(app)
            end)
        end)
    end
end

return AppMode
