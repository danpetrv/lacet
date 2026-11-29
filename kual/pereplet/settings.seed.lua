-- KOReader settings «Переплёт» starts with. On each start, keys changed here since the last
-- start are carried into the user's settings (see seed.lua); the rest stays as the user left it.
return {
    ["language"] = "ru",
    ["start_with"] = "filemanager",
    ["auto_restore_files"] = false,
    -- A crash or a dead battery should cost a minute of reading, not fifteen.
    ["auto_save_settings_interval_minutes"] = 1,
    -- The Paperwhite 12's touch panel calls itself a keyboard; the screen keyboard must still show.
    ["virtual_keyboard_enabled"] = true,
    ["plugins_disabled"] = {
        ["calibre"] = true,
        ["cloudstorage"] = true,
        ["coverbrowser"] = true,
        ["exporter"] = true,
        ["externalkeyboard"] = true,
        ["httpinspector"] = true,
        ["kosync"] = true,
        ["newsdownloader"] = true,
        ["opds"] = true,
        ["SSH"] = true,
        ["wallabag"] = true,
    },
}
