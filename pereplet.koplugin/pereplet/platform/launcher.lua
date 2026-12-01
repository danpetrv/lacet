-- The start-up files (run.sh, apply-update.sh, seed.lua, the settings seed, KUAL's menu with
-- the app's name) live outside the plugin, in the extension directory, so an update of the
-- plugin alone would never reach them. The plugin carries copies and puts changed ones in
-- place; they work from the next start from KUAL or the shortcut.
local Err = require("pereplet.core.err")

local Launcher = {}

Launcher.FILES = { "seed.lua", "settings.seed.lua", "config.xml", "menu.json", "apply-update.sh", "run.sh" }

-- opts: from (plugin's launcher dir), to (extension dir), files (in order), fs,
-- only_existing (refresh files that are there, create none), sources (file -> the carried file
-- it is made from, when that is another: the shortcut chosen).
-- Returns the list of copied files, or nil, Err at the first failure.
function Launcher.install(opts)
    local fs, copied = opts.fs, {}
    for _, name in ipairs(opts.files or Launcher.FILES) do
        local src = opts.from .. "/" .. ((opts.sources or {})[name] or name)
        local dst = opts.to .. "/" .. name
        local data = fs:exists(src) and fs:read(src)
        -- only_existing: refresh, never create (the user may have removed it on purpose)
        if data and (not opts.only_existing or fs:exists(dst)) then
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

-- Installs the start-up files only once this version has shown it works ("healthy"): a
-- broken run.sh from a version on trial would stop the app from starting at all, and the
-- rollback that would save it runs from that very script.
-- opts: as for install, plus log(message).
function Launcher.attach(events, opts)
    events:on("healthy", function()
        local copied, err = Launcher.install(opts)
        if not copied and opts.log then
            opts.log("start-up files not updated: " .. tostring(err))
        end
    end)
end

return Launcher
