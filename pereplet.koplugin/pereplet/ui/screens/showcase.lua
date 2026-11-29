-- «Витрины». Built in later steps; for now a heading and «Скоро».
local Placeholder = require("pereplet.ui.screens.placeholder")

return {
    title = "Витрины",
    build = function(_, width, height)
        return Placeholder.build("Витрины", width, height)
    end,
}
