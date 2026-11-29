-- Opening a book comes in the next version; until then a tap on a book says so.
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")

local Reading = {}

Reading.LATER = "Чтение — в следующей версии"

function Reading.later()
    UIManager:show(Notification:new({ text = Reading.LATER }))
end

return Reading
