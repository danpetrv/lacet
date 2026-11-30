-- KOReader's own updates are not offered in the app (#5): the app comes with the KOReader it was
-- tried on, and an update of KOReader from its menu would not be one the app knows. The device
-- says it has no updates (the menus ask it), and the entry already built is taken out.
local NoOta = {}

-- device: KOReader's Device; loaded: package.loaded.
function NoOta.apply(device, loaded)
    device.hasOTAUpdates = function()
        return false
    end
    local info = loaded["ui/elements/common_info_menu_table"]
    if type(info) == "table" then
        info.ota_update = nil
    end
end

return NoOta
