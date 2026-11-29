-- The table of contents as rows for the app's own screen: indented at most four levels deep, the
-- chapter being read marked (the last one begun by this page).
local TocRows = {}

local MAX_DEPTH = 4

-- toc: KOReader's entries { title, page, depth }; page: where the reader is; title: the book's,
-- for a book without a table of contents. index: the entry's place in KOReader's list (0: none).
function TocRows.of(toc, page, title)
    local rows, current = {}, nil
    for i, e in ipairs(toc or {}) do
        rows[#rows + 1] = {
            title = (e.title and e.title:match("%S")) and e.title or "–",
            page = e.page,
            depth = math.max(1, math.min(MAX_DEPTH, e.depth or 1)),
            current = false,
            index = i,
        }
        if e.page and e.page <= page then
            current = #rows
        end
    end
    if #rows == 0 then
        return { { title = title or "", page = 1, depth = 1, current = true, index = 0 } }
    end
    if current then
        rows[current].current = true
    end
    return rows
end

-- The list page (of per_page rows) where the current row is; the first if none is.
function TocRows.page_of(rows, per_page)
    for i, r in ipairs(rows) do
        if r.current then
            return math.floor((i - 1) / per_page) + 1
        end
    end
    return 1
end

return TocRows
