-- «Поиск». Built in later steps; for now a heading and «Скоро».
local Placeholder = require("pereplet.ui.screens.placeholder")

return {
    title = "Поиск",
    build = function(_, width, height)
        return Placeholder.build("Поиск", width, height)
    end,
}
