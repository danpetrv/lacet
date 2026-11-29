-- «Настройки». For now: the heading, the version, and the power button that closes the app
-- (in app mode KOReader's own menus are out of sight, so this is the way out).
local IconButton = require("pereplet.ui.kit.iconbutton")
local Screen = require("device").screen
local Placeholder = require("pereplet.ui.screens.placeholder")

return {
    title = "Настройки",
    build = function(ctx, width, height)
        local size = Screen:scaleBySize(36)
        local power = IconButton:new({
            name = "power",
            size = size,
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
