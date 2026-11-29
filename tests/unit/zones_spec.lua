local Zones = require("pereplet.core.zones")

local function by_id(list)
    local out = {}
    for i, z in ipairs(list) do
        out[z.id] = z
        z.rank = i
    end
    return out
end

local function near(a, b)
    return math.abs(a - b) < 1e-9
end

describe("Zones", function()
    it("left and right: back, panels, forward across; bands and the corner on top", function()
        local z = by_id(Zones.layout({ w = 1000, h = 1500, footer_h = 60, mode = "sides" }))
        expect(z.back.action):to_be("back")
        expect(near(z.back.x, 0) and near(z.back.w, 1 / 3)):to_be(true)
        expect(near(z.middle.x, 1 / 3) and near(z.middle.w, 1 / 3)):to_be(true)
        expect(z.middle.action):to_be("panels")
        expect(near(z.forward.x, 2 / 3) and near(z.forward.w, 1 / 3)):to_be(true)
        expect(near(z.top.h, 0.2) and z.top.action == "panels"):to_be(true)
        expect(near(z.progress.y, 1 - 60 / 1500) and near(z.progress.h, 60 / 1500)):to_be(true)
        -- The corner is a square: a tenth of the width each way.
        expect(near(z.bookmark.x, 0.9) and near(z.bookmark.w, 0.1) and near(z.bookmark.h, 100 / 1500)):to_be(
            true
        )
        -- What lies on top comes first.
        expect(z.bookmark.rank < z.progress.rank and z.progress.rank < z.top.rank):to_be(true)
        expect(z.top.rank < z.middle.rank and z.top.rank < z.back.rank):to_be(true)
    end)

    it("top and bottom: the upper half back, the lower forward, the top band still the panels", function()
        local z = by_id(Zones.layout({ w = 1000, h = 1500, footer_h = 60, mode = "top_bottom" }))
        expect(z.middle):to_be_nil()
        expect(near(z.back.y, 0) and near(z.back.h, 0.5) and near(z.back.w, 1)):to_be(true)
        expect(near(z.forward.y, 0.5) and near(z.forward.h, 0.5)):to_be(true)
        expect(z.top.rank < z.back.rank):to_be(true)
    end)

    it("turned on its side: the corner stays square, the bands keep their height in pixels", function()
        local z = by_id(Zones.layout({ w = 1500, h = 1000, footer_h = 60, mode = "sides" }))
        expect(near(z.bookmark.w, 0.1) and near(z.bookmark.h, 150 / 1000)):to_be(true)
        expect(near(z.progress.h, 60 / 1000)):to_be(true)
    end)
end)
