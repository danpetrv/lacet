local NoOta = require("pereplet.platform.no_ota")

describe("NoOta", function()
    it("KOReader's own updates are not offered: the device says it has none, the entry goes", function()
        local Class = {
            hasOTAUpdates = function()
                return true
            end,
        }
        Class.__index = Class
        local device = setmetatable({}, Class)
        local info = { ota_update = { text = "Update" }, version = { text = "Version" } }
        NoOta.apply(device, { ["ui/elements/common_info_menu_table"] = info })
        expect(device:hasOTAUpdates()):to_be(false)
        expect(info.ota_update):to_be_nil()
        expect(info.version.text):to_be("Version")
    end)

    it("the menu not loaded yet: only the device is told", function()
        local device = {
            hasOTAUpdates = function()
                return true
            end,
        }
        NoOta.apply(device, {})
        expect(device:hasOTAUpdates()):to_be(false)
    end)
end)
