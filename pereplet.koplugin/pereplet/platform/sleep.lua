-- The sleep screen chosen in the app, put into KOReader: its screensaver_* settings are written
-- right before each sleep (an own picture may have been copied in a minute ago), a cover that
-- fills the screen is cut to size here, and Kindle's own screen is had by telling KOReader for
-- the length of the call that this Kindle has no screensaver of its own to show. Sleep must
-- never fail: whatever goes wrong with a picture, the page stays on the screen and the log says why.
local Sleep = require("pereplet.core.sleep")

local PlatformSleep = {}
PlatformSleep.__index = PlatformSleep

-- device: KOReader's Device; wanted() -> true when Kindle's own sleep screen is chosen.
-- While it is, intoScreenSaver / outofScreenSaver see supportsScreensaver() == false; after the
-- call (an error too, which goes on) the device answers as before. Waking follows what was
-- decided going to sleep.
function PlatformSleep.kindle_wrap(device, wanted)
    local native
    local function wrap(name, decide)
        local orig = device[name]
        device[name] = function(dev, ...)
            local use = native
            if decide or use == nil then
                -- A choice that cannot be read must not stop the sleep: KOReader's own way then.
                local ok, w = pcall(wanted)
                use = ok and w and true or false
            end
            if decide then
                native = use
            else
                native = nil
            end
            if not use then
                return orig(dev, ...)
            end
            local had = rawget(dev, "supportsScreensaver")
            dev.supportsScreensaver = function()
                return false
            end
            local ok, err = pcall(orig, dev, ...)
            rawset(dev, "supportsScreensaver", had)
            if not ok then
                error(err, 0)
            end
        end
    end
    wrap("intoScreenSaver", true)
    wrap("outofScreenSaver", false)
end

-- What is chosen, from our settings. fs: exists(path); own: the newest own picture or nil.
function PlatformSleep.choice(settings, fs, own)
    local cover = settings:readSetting("pereplet_last_cover")
    if type(cover) ~= "string" or not fs:exists(cover) then
        cover = nil
    end
    local d = Sleep.DEFAULTS
    return {
        screen = Sleep.pick(Sleep.SCREENS, settings:readSetting("pereplet_sleep_screen"), d.screen),
        fit = Sleep.pick(Sleep.FITS, settings:readSetting("pereplet_sleep_cover_fit"), d.fit),
        crop = Sleep.pick(Sleep.CROPS, settings:readSetting("pereplet_sleep_cover_crop"), d.crop),
        cover = cover,
        own = own,
    }
end

-- KOReader's keys for the choice, into its settings.
function PlatformSleep.apply(settings, choice)
    local k = Sleep.koreader(choice)
    for key, value in pairs(k.set) do
        settings:saveSetting(key, value)
    end
    for _, key in ipairs(k.del) do
        settings:delSetting(key)
    end
end

local function list_dir(dir)
    local lfs = require("libs/libkoreader-lfs")
    local out = {}
    local ok, iter, state = pcall(lfs.dir, dir)
    if not ok then
        return out
    end
    for name in iter, state do
        local path = dir .. "/" .. name
        local a = lfs.attributes(path)
        if a and a.mode == "file" then
            out[#out + 1] = { path = path, time = a.modification }
        end
    end
    return out
end

-- deps: app (covers), settings (G_reader_settings), fs, online() -> bool, own_dir,
-- list(dir) -> { {path, time} }, log(...).
function PlatformSleep.new(deps)
    return setmetatable({
        app = deps.app,
        settings = deps.settings,
        fs = deps.fs,
        online = deps.online or function()
            return false
        end,
        own_dir = deps.own_dir,
        list = deps.list or list_dir,
        log = deps.log or function() end,
    }, PlatformSleep)
end

function PlatformSleep:current()
    local screen = Sleep.pick(Sleep.SCREENS, self.settings:readSetting("pereplet_sleep_screen"), "cover")
    local own = screen == "own" and self.own_dir and Sleep.latest(self.list(self.own_dir)) or nil
    return PlatformSleep.choice(self.settings, self.fs, own)
end

-- Writes KOReader's keys for what is chosen now (the settings screen calls it after a change).
function PlatformSleep:refresh()
    local choice = self:current()
    PlatformSleep.apply(self.settings, choice)
    return choice
end

local function set_cover(settings, path)
    if path then
        settings:saveSetting("pereplet_last_cover", path)
    else
        settings:delSetting("pereplet_last_cover")
    end
end

-- A book of the app opened: its cover is the one to sleep with. The big one if it is here, else
-- the small one while the big one is fetched (if there is network).
function PlatformSleep:book_opened(book)
    self.opened = book.ref
    local covers = self.app.covers
    local full = covers:full_path(book)
    set_cover(self.settings, full or covers:path(book))
    if full or not self.online() then
        return
    end
    covers:fetch_full(book, function(path)
        if path and self.opened == book.ref then
            set_cover(self.settings, path)
        end
    end)
end

-- The picture KOReader is about to show, decoded here first: a file that does not decode leaves
-- the page on the screen. One that does is left to KOReader (it puts a transparent one on white),
-- except a cover that fills the screen: that one is scaled and cut by Sleep.fill here.
function PlatformSleep:picture(saver, choice)
    local file = saver.image_file
    if saver.screensaver_type ~= "cover" or not file or (file ~= choice.cover and file ~= choice.own) then
        return
    end
    local RenderImage = require("ui/renderimage")
    local bb = RenderImage:renderImageFile(file, false)
    if not bb then
        error("the picture does not decode: " .. file)
    end
    if choice.fit ~= "fill" or file ~= choice.cover or file == choice.own then
        bb:free()
        return
    end
    local Screen = require("device").screen
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    -- KOReader turns the screen upright to show a picture (in show(), after this).
    if sw > sh then
        sw, sh = sh, sw
    end
    local f = Sleep.fill(bb:getWidth(), bb:getHeight(), sw, sh, choice.crop)
    local scaled = RenderImage:scaleBlitBuffer(bb, f.w, f.h)
    if f.w ~= sw or f.h ~= sh then
        local out = require("ffi/blitbuffer").new(sw, sh, scaled:getType())
        out:blitFrom(scaled, 0, 0, f.x, f.y, sw, sh)
        scaled:free()
        scaled = out
    end
    saver.image = scaled
    saver.image_file = nil
end

local function no_picture(saver)
    saver.image = nil
    saver.image_file = nil
    saver.screensaver_type = "disable"
end

-- opts: { device, screensaver, ui_manager } plus the deps of new(). Only in app mode.
function PlatformSleep.install(opts)
    local self = PlatformSleep.new(opts)
    if self.own_dir then
        self.fs:mkdir_p(self.own_dir)
    end
    local device, saver, UIManager = opts.device, opts.screensaver, opts.ui_manager
    if device:isKindle() then
        PlatformSleep.kindle_wrap(device, function()
            return self:current().screen == "kindle"
        end)
    end
    local setup = saver.setup
    saver.setup = function(s, ...)
        local ok, choice = pcall(self.refresh, self)
        if not ok then
            self.log("sleep: settings:", choice)
            choice = nil
        end
        setup(s, ...)
        self.shown = false
        if choice then
            local fine, err = pcall(self.picture, self, s, choice)
            if not fine then
                self.log("sleep: picture:", err)
                no_picture(s)
            end
            self.shown = s.screensaver_type == "cover"
        end
    end
    -- After a picture the page comes back with a flash: no ghost of the cover on it.
    local close_widget = saver.close_widget
    saver.close_widget = function(s, ...)
        local had = self.shown
        self.shown = false
        local r = close_widget(s, ...)
        if had then
            UIManager:nextTick(function()
                UIManager:setDirty("all", "full")
            end)
        end
        return r
    end
    return self
end

return PlatformSleep
