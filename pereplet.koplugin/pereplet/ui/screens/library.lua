-- «Мои книги». Built in later steps; for now a heading and «Скоро».
local Placeholder = require("pereplet.ui.screens.placeholder")

return {
    title = "Мои книги",
    build = function(_, width, height)
        return Placeholder.build("Мои книги", width, height)
    end,
}
