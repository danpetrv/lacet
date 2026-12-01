-- Rows of a screen split into pages that fit its height: on e-ink a page turns at once, where
-- scrolling would redraw at every step.
local Pages = {}

-- heights: the rows' heights in order; room: a page's height; sticky[i]: row i (a heading)
-- stays with the row after it. A section going on to the next page has its heading again at the
-- top of it. -> { { row indices }, ... }, at least one page.
function Pages.split(heights, room, sticky)
    sticky = sticky or {}
    local pages, page, used = {}, {}, 0
    local heading
    local i = 1
    while i <= #heights do
        -- A heading is placed together with the row it heads.
        local last = i
        while sticky[last] and last < #heights do
            last = last + 1
        end
        local need = 0
        for j = i, last do
            need = need + heights[j]
        end
        if used + need > room and #page > 0 then
            pages[#pages + 1] = page
            page, used = {}, 0
            if heading and not sticky[i] then
                page[1], used = heading, heights[heading]
            end
        end
        for j = i, last do
            page[#page + 1] = j
            if sticky[j] then
                heading = j
            end
        end
        used = used + need
        i = last + 1
    end
    pages[#pages + 1] = page
    return pages
end

function Pages.clamp(page, count)
    return math.max(1, math.min(tonumber(page) or 1, count))
end

return Pages
