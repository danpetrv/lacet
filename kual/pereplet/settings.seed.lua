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
    ["quickstart_shown_version"] = 999999999999,
    -- A long press on a word asks what to do with it, as for a passage.
    ["highlight_action_on_single_word"] = true,
    -- The text of a first book; each book keeps what is chosen for it in «Аа».
    ["cre_font"] = "Noto Serif",
    ["copt_line_spacing"] = 115,
    ["copt_h_page_margins"] = { 20, 20 },
    ["copt_t_page_margin"] = 15,
    ["copt_b_page_margin"] = 10,
    -- The line under the page: the progress alone, in the middle, over a thin bar. KOReader takes
    -- this table instead of its defaults, not over them, so every key is here.
    ["footer"] = {
        disabled = false, all_at_once = true, align = "center", reclaim_height = false,
        percentage = true, page_progress = false, pages_left = false, pages_left_book = false,
        chapter_progress = false, book_time_to_read = false, chapter_time_to_read = false,
        time = false, battery = false, battery_hide_threshold = 100, wifi_status = false,
        frontlight = false, mem_usage = false, bookmark_count = false,
        book_author = false, book_title = false, book_chapter = false,
        book_author_max_width_pct = 30, book_title_max_width_pct = 30, book_chapter_max_width_pct = 30,
        item_prefix = "icons", items_separator = "bar", hide_empty_generators = false,
        text_font_size = 13, text_font_bold = false, text_font_face = "./fonts/noto/NotoSans-Regular.ttf",
        container_height = 20, container_bottom_padding = 1,
        disable_progress_bar = false, chapter_progress_bar = false,
        toc_markers = false, toc_markers_width = 2,
        progress_style_thin = true, progress_style_thin_height = 2, progress_style_thick_height = 7,
        progress_bar_position = "below", progress_margin = false, progress_margin_width = 10,
        progress_bar_min_width_pct = 20, progress_pct_format = "0", initial_marker = false,
        invert_progress_direction = false, page_turning_inverted = false, bottom_horizontal_separator = false,
        auto_refresh_time = false, skim_widget_on_hold = false, lock_tap = false,
        pages_left_includes_current_page = false,
    },
    ["reader_footer_mode"] = 6,
    ["plugins_disabled"] = {
        ["calibre"] = true,
        ["cloudstorage"] = true,
        ["coverbrowser"] = true,
        ["exporter"] = true,
        ["externalkeyboard"] = true,
        -- Its own corner taps and swipes would take taps meant for the reading screen.
        ["gestures"] = true,
        ["httpinspector"] = true,
        ["kosync"] = true,
        ["newsdownloader"] = true,
        ["opds"] = true,
        ["SSH"] = true,
        ["wallabag"] = true,
    },
}
