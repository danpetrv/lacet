-- How the text of a book is set, for «Аа»: font, size, line spacing, margins, alignment,
-- hyphenation; and how its pages turn. Size, spacing and margins go through KOReader's events, so
-- KOReader keeps them with the book; alignment is the book's own style tweak; hyphenation is kept
-- in the book's settings. In the app's own KOReader the choice also becomes the default for books
-- opened later; in someone else's KOReader their defaults stay theirs.
local Style = {}

Style.SPACING = { 100, 115, 130 }
Style.MARGINS = { 10, 20, 35 }

Style.ALIGNMENTS = {
    { key = "book", label = "Как в книге" },
    { key = "justify", label = "По ширине", tweak = "text_align_most_justify" },
    { key = "left", label = "По левому краю", tweak = "text_align_most_left" },
}

-- Every KOReader tweak that sets the alignment of paragraphs.
local ALIGNMENT_TWEAKS = {
    justify = { "text_align_most_justify", "text_align_all_justify" },
    left = { "text_align_most_left", "text_align_all_left" },
}

function Style.closest(values, value)
    local best
    for i, v in ipairs(values) do
        if not best or math.abs(v - value) < math.abs(values[best] - value) then
            best = i
        end
    end
    return best or 1
end

-- A book's tweaks with this alignment: its tweak on, every other alignment tweak off (so the
-- defaults cannot bring one back), the rest as they were.
function Style.with_alignment(doc_tweaks, key)
    local out = {}
    for id, on in pairs(doc_tweaks or {}) do
        out[id] = on
    end
    for _, ids in pairs(ALIGNMENT_TWEAKS) do
        for _, id in ipairs(ids) do
            out[id] = false
        end
    end
    for _, a in ipairs(Style.ALIGNMENTS) do
        if a.key == key and a.tweak then
            out[a.tweak] = true
        end
    end
    return out
end

-- enabled(id) -> whether the tweak is on in this book.
function Style.alignment_of(enabled)
    for key, ids in pairs(ALIGNMENT_TWEAKS) do
        for _, id in ipairs(ids) do
            if enabled(id) then
                return key
            end
        end
    end
    return "book"
end

-- In KOReader. -------------------------------------------------------------------------------

local function send(ui, name, ...)
    ui:handleEvent(require("ui/event"):new(name, ...))
end

-- The default for books opened later: in the app's own KOReader only.
local function remember(key, value)
    if os.getenv("PEREPLET_APP") == "1" then
        G_reader_settings:saveSetting(key, value)
    end
end

function Style.set_font(ui, name)
    send(ui, "SetFont", name)
    remember("cre_font", name)
end

function Style.change_size(ui, delta)
    local size = math.floor(ui.document.configurable.font_size) + delta
    send(ui, "SetFontSize", size)
    remember("copt_font_size", ui.document.configurable.font_size)
end

function Style.set_spacing(ui, percent)
    send(ui, "SetLineSpace", percent)
    remember("copt_line_spacing", percent)
end

function Style.set_margins(ui, side)
    ui.document.configurable.h_page_margins = { side, side }
    send(ui, "SetPageHorizMargins", { side, side })
    remember("copt_h_page_margins", { side, side })
end

function Style.alignment(ui)
    local st = ui.styletweak
    if not st then
        return "book"
    end
    return Style.alignment_of(function(id)
        return (st:isTweakEnabled(id))
    end)
end

function Style.set_alignment(ui, key)
    local st = ui.styletweak
    if st then
        st.doc_tweaks = Style.with_alignment(st.doc_tweaks, key)
        st:updateCssText(true)
    end
end

function Style.hyphenation(ui)
    return ui.doc_settings:readSetting("pereplet_hyphenation") ~= false
end

function Style.set_hyphenation(ui, on)
    ui.doc_settings:saveSetting("pereplet_hyphenation", on)
    ui.document:setTextHyphenation(on)
    send(ui, "UpdatePos")
end

-- A book's own choice, put back when it opens.
function Style.restore(ui)
    if ui.doc_settings:readSetting("pereplet_hyphenation") == false then
        ui.document:setTextHyphenation(false)
    end
end

-- "sides" (the left part back, the right forward) or "top_bottom": the app's own setting.
function Style.page_turns()
    return G_reader_settings:readSetting("pereplet_page_turns") == "top_bottom" and "top_bottom" or "sides"
end

-- view: reader/view.lua's, whose zones follow the setting.
function Style.set_page_turns(mode, view)
    G_reader_settings:saveSetting("pereplet_page_turns", mode)
    if view then
        view:lay_out()
    end
end

-- 0: upright, 1: on its side.
function Style.set_rotation(ui, mode)
    ui.view:onSetRotationMode(mode)
    remember("copt_rotation_mode", mode)
end

return Style
