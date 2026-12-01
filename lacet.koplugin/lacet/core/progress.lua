-- What the reader is told of where they are: the line at the bottom of the page and the
-- panels. A tap on it goes to the next format.
local Progress = {}

Progress.FORMATS = { "percent", "page", "page_of", "chapter", "book" }

function Progress.next(format)
    for i, f in ipairs(Progress.FORMATS) do
        if f == format then
            return Progress.FORMATS[i % #Progress.FORMATS + 1]
        end
    end
    return Progress.FORMATS[1]
end

local function percent(ratio)
    return math.floor((ratio or 0) * 100 + 1e-9) .. "%"
end

-- info: ratio, page, pages (absent while the book has stubs), chapter_left.
-- long: for the panel, where a bare number would say nothing. A second value is for the
-- other side of the line.
function Progress.text(format, info, long)
    local p = percent(info.ratio)
    if info.page and info.pages then
        if format == "page" then
            return long and ("Страница " .. info.page) or tostring(info.page)
        elseif format == "page_of" then
            return info.page .. " из " .. info.pages
        elseif format == "chapter" and info.chapter_left then
            return "До конца главы: " .. info.chapter_left .. " стр.", p
        elseif format == "book" then
            return "До конца книги: " .. (info.pages - info.page) .. " стр.", p
        end
    end
    return long and (p .. " от всей книги") or p
end

-- Where in the book: by pages; while there are stubs (a page each), by chapters.
function Progress.place(at)
    if at.stubs and at.fragment and at.fragments and at.fragments > 0 then
        return (at.fragment - 1) / at.fragments
    end
    if not at.page or not at.pages or at.pages <= 0 then
        return 0
    end
    return at.page / at.pages
end

return Progress
