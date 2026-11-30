-- A tappable icon from the app's own set (pereplet/icons/<name>.svg).
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Size = require("ui/size")

local ICONS = (debug.getinfo(1, "S").source:match("^@(.*)/ui/kit/[^/]*$") or ".") .. "/icons"

local IconButton = InputContainer:extend({
    name = nil, -- file name without .svg
    size = nil, -- side in pixels
    callback = nil,
})

function IconButton:init()
    local frame = FrameContainer:new({
        bordersize = 0,
        padding = Size.padding.small,
        ImageWidget:new({
            file = ICONS .. "/" .. self.name .. ".svg",
            width = self.size,
            height = self.size,
            alpha = true,
            is_icon = true,
        }),
    })
    self.dimen = Geom:new({ w = frame:getSize().w, h = frame:getSize().h })
    self[1] = frame
    self.ges_events = {
        TapIcon = {
            GestureRange:new({
                ges = "tap",
                range = function()
                    return self.dimen
                end,
            }),
        },
    }
end

function IconButton:onTapIcon()
    if self.callback then
        self.callback()
    end
    return true
end

return IconButton
