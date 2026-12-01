-- The shortcut among the Kindle's books (documents/pereplet.sh): «Ляссе», or plain «Книги» for
-- whoever finds that clearer. The plugin carries both; the one chosen is put in place at once,
-- and again after each update. A shortcut the person removed is not made again.
local Launcher = require("pereplet.platform.launcher")

local Shortcut = {}
Shortcut.__index = Shortcut

local FILE = "pereplet.sh"
local SETTING = "pereplet_shortcut"

-- key -> the file the plugin carries; the first is the one by default.
Shortcut.VARIANTS = {
    { key = "lacet", label = "Ляссе", file = "pereplet.sh" },
    { key = "books", label = "Книги", file = "pereplet-books.sh" },
}

local function find(key)
    for _, v in ipairs(Shortcut.VARIANTS) do
        if v.key == key then
            return v
        end
    end
end

-- opts: from (the plugin's launcher dir), documents (the Kindle's documents dir), fs, settings
-- (KOReader's G_reader_settings or the like), log (optional).
function Shortcut.new(opts)
    return setmetatable(opts, Shortcut)
end

function Shortcut:variant()
    local v = find(self.settings:readSetting(SETTING))
    return v and v.key or Shortcut.VARIANTS[1].key
end

-- Puts the chosen shortcut in place, if there is one to replace. -> copied | nil, Err
function Shortcut:apply()
    return Launcher.install({
        from = self.from,
        to = self.documents,
        files = { FILE },
        sources = { [FILE] = find(self:variant()).file },
        only_existing = true,
        fs = self.fs,
    })
end

function Shortcut:set(key)
    if not find(key) then
        return nil
    end
    self.settings:saveSetting(SETTING, key)
    return self:apply()
end

-- Once the version proves it works (as for the other start-up files).
function Shortcut:attach(events)
    events:on("healthy", function()
        local copied, err = self:apply()
        if not copied and self.log then
            self.log("shortcut not updated: " .. tostring(err))
        end
    end)
end

return Shortcut
