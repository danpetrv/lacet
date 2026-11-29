-- «Настройки». For now: the heading, the version, and the power button that closes the app
-- (in app mode KOReader's own menus are out of sight, so this is the way out).
local IconButton = require("ui/widget/iconbutton")
local Screen = require("device").screen
local Placeholder = require("pereplet.ui.screens.placeholder")

return {
    title = "Настройки",
    build = function(ctx, width, height)
        local size = Screen:scaleBySize(36)
        local power = IconButton:new({
            icon = "exit",
            width = size,
            height = size,
            show_parent = ctx.shell,
            callback = function()
                ctx.shell:close_app()
            end,
        })
        return Placeholder.build(
            "Настройки",
            width,
            height,
            power,
            "Версия " .. tostring(ctx.app.version)
        )
    end,
}
