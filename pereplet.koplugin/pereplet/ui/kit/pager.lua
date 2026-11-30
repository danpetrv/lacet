-- Pages of a screen that does not fit: one shown at a time, turned by a swipe left or right or
-- by the arrows under it, with «2 / 3» between them. A swipe down is not taken: it is the shade's.
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local CenterContainer = require("ui/widget/container/centercontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local TopContainer = require("ui/widget/container/topcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")

local Base = require("pereplet.ui.kit.base")
local IconButton = require("pereplet.ui.kit.iconbutton")

local Pager = InputContainer:extend({
    width = nil,
    height = nil,
    pages = nil, -- widgets, one per page
    page = 1,
    on_turn = nil, -- function(page)
})

-- The height the arrows take under a page (when there is more than one).
function Pager.footer_height()
    return Base.px(56)
end

function Pager:init()
    self.dimen = Geom:new({ x = 0, y = 0, w = self.width, h = self.height })
    self.ges_events = {
        Swipe = {
            GestureRange:new({
                ges = "swipe",
                range = function()
                    return self.dimen
                end,
            }),
        },
    }
    local count = #self.pages
    if count <= 1 then
        self[1] = TopContainer:new({ dimen = Geom:new({ w = self.width, h = self.height }), self.pages[1] })
        return
    end
    local foot_h = Pager.footer_height()
    local size = Base.px(36)
    local function arrow(name, step)
        return IconButton:new({
            name = name,
            size = size,
            callback = function()
                self:turn(step)
            end,
        })
    end
    self[1] = VerticalGroup:new({
        TopContainer:new({
            dimen = Geom:new({ w = self.width, h = self.height - foot_h }),
            self.pages[self.page],
        }),
        CenterContainer:new({
            dimen = Geom:new({ w = self.width, h = foot_h }),
            HorizontalGroup:new({
                align = "center",
                arrow("chevron-left", -1),
                HorizontalSpan:new({ width = Base.px(24) }),
                Base.text(self.page .. " / " .. count, 17),
                HorizontalSpan:new({ width = Base.px(24) }),
                arrow("chevron-right", 1),
            }),
        }),
    })
end

function Pager:turn(step)
    local to = self.page + step
    if to >= 1 and to <= #self.pages and self.on_turn then
        self.on_turn(to)
    end
end

function Pager:onSwipe(_, ges)
    if #self.pages <= 1 then
        return false
    end
    if ges.direction == "west" then
        self:turn(1)
        return true
    elseif ges.direction == "east" then
        self:turn(-1)
        return true
    end
    return false
end

return Pager
