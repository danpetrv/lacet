-- What the sleep screen and the reading settings offer, and what a choice means in KOReader's
-- own settings. Nothing here touches KOReader: platform/sleep.lua writes what this returns.
local Sleep = {}

Sleep.SCREENS = {
    { key = "cover", label = "Обложка книги" },
    { key = "own", label = "Своя картинка" },
    { key = "page", label = "Текущая страница" },
    { key = "kindle", label = "Заставка Kindle" },
}

Sleep.FITS = {
    { key = "fill", label = "На весь экран" },
    { key = "fit", label = "Целиком" },
    { key = "stretch", label = "Растянуть" },
}

Sleep.CROPS = {
    { key = "both", label = "Сверху и снизу" },
    { key = "bottom", label = "Только снизу" },
    { key = "top", label = "Только сверху" },
}

-- KOReader's full_refresh_count: a flash every N pages; -1 at each chapter, 0 never.
Sleep.REFRESH = {
    { value = 1, label = "Каждую страницу" },
    { value = 3, label = "Каждые 3 страницы" },
    { value = 6, label = "Каждые 6 страниц" },
    { value = 12, label = "Каждые 12 страниц" },
    { value = -1, label = "Каждую главу" },
    { value = 0, label = "Никогда" },
}

Sleep.MINUTES = { 5, 10, 15, 30, 60 }

Sleep.DEFAULTS = { screen = "cover", fit = "stretch", crop = "both", refresh = 6, minutes = 15 }

-- An own picture may be a little off the screen's shape: stretched up to this much, no more.
local OWN_STRETCH_LIMIT = 8

local function id(item)
    if item.key ~= nil then
        return item.key
    end
    return item.value
end

-- The value if the list has it, else the default (a setting from an older version, a typo).
function Sleep.pick(list, value, default)
    for _, item in ipairs(list) do
        if id(item) == value then
            return value
        end
    end
    return default
end

-- The index of the number on the list nearest to value; the earlier one on a tie.
function Sleep.nearest(list, value)
    local best, best_d = 1, math.huge
    for i, v in ipairs(list) do
        local d = math.abs(v - value)
        if d < best_d then
            best, best_d = i, d
        end
    end
    return best
end

-- choice: { screen, fit, cover = path or nil, own = path or nil }
-- -> { set = { key = value }, del = { key } } for G_reader_settings.
function Sleep.koreader(choice)
    local set = {
        screensaver_show_message = false,
        screensaver_img_background = "white",
        screensaver_delay = "disable",
    }
    local del = {}
    local picture
    if choice.screen == "own" and choice.own then
        picture = choice.own
        set.screensaver_stretch_images = true
        set.screensaver_stretch_limit_percentage = OWN_STRETCH_LIMIT
    elseif (choice.screen == "cover" or choice.screen == "own") and choice.cover then
        picture = choice.cover
        if choice.fit == "stretch" then
            set.screensaver_stretch_images = true
            del[#del + 1] = "screensaver_stretch_limit_percentage"
        else
            -- Whole, or filling the screen: the latter is cut to size before KOReader shows it.
            set.screensaver_stretch_images = false
        end
    end
    if picture then
        set.screensaver_type = "document_cover"
        set.screensaver_document_cover = picture
    else
        set.screensaver_type = "disable"
    end
    return { set = set, del = del }
end

-- A picture w×h scaled up just enough to cover a screen sw×sh, and where the screen's window
-- lies in it: centred across; down the picture as crop says ("bottom" cuts only the bottom).
-- -> { w, h, x, y }
function Sleep.fill(w, h, sw, sh, crop)
    local scale = math.max(sw / w, sh / h)
    -- A hair under: 536 × (1072 / 536) must stay 1072, not become 1073.
    local fw = math.max(sw, math.ceil(w * scale - 1e-6))
    local fh = math.max(sh, math.ceil(h * scale - 1e-6))
    local y
    if crop == "bottom" then
        y = 0
    elseif crop == "top" then
        y = fh - sh
    else
        y = math.floor((fh - sh) / 2)
    end
    return { w = fw, h = fh, x = math.floor((fw - sw) / 2), y = y }
end

local PICTURE = { jpg = true, jpeg = true, png = true }

-- files: { { path, time } } -> the newest picture's path, or nil.
function Sleep.latest(files)
    local best
    for _, f in ipairs(files) do
        local name = f.path:match("[^/]*$")
        local ext = name:match("%.([^.]+)$")
        if ext and PICTURE[ext:lower()] and name:sub(1, 2) ~= "._" then
            if not best or f.time > best.time then
                best = f
            end
        end
    end
    return best and best.path or nil
end

return Sleep
