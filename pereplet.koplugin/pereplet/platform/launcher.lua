-- The start-up files (run.sh, apply-update.sh, seed.lua, the settings seed) live outside the
-- plugin, in the extension directory, so an update of the plugin alone would never reach
-- them. The plugin carries copies and puts changed ones in place; they work from the next
-- start from KUAL or the shortcut.
local Err = require("pereplet.core.err")

local Launcher = {}

Launcher.FILES = { "seed.lua", "settings.seed.lua", "apply-update.sh", "run.sh" }

-- opts: from (plugin's launcher dir), to (extension dir), files (in order), fs.
-- Returns the list of copied files, or nil, Err at the first failure.
function Launcher.install(opts)
    local fs, copied = opts.fs, {}
    for _, name in ipairs(opts.files or Launcher.FILES) do
        local src = opts.from .. "/" .. name
        local data = fs:exists(src) and fs:read(src)
        if data then
            local dst = opts.to .. "/" .. name
            if fs:read(dst) ~= data then
                local tmp = dst .. ".new"
                local ok, err = fs:write(tmp, data)
                if ok then
                    ok, err = fs:rename(tmp, dst)
                end
                if not ok then
                    fs:remove(tmp)
                    return nil, Err.new("io", name .. ": " .. tostring(err))
                end
                copied[#copied + 1] = name
            end
        end
    end
    return copied
end

return Launcher
