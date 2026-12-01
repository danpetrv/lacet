-- Which book stands on which shelf of «Мои книги», and in what order: the latest read first
-- (books of every service mixed), never-read ones after them, by title.
local Shelves = {}

local function before(a, b)
    local ta, tb = a.read_at or -1, b.read_at or -1
    if ta ~= tb then
        return ta > tb
    end
    if a.title ~= b.title then
        return (a.title or "") < (b.title or "")
    end
    return (a.ref or "") < (b.ref or "")
end

function Shelves.of(books)
    local all = {}
    for i, b in ipairs(books) do
        all[i] = b
    end
    table.sort(all, before)
    local reading, finished = {}, {}
    for _, b in ipairs(all) do
        if b.shelf_state == "reading" then
            reading[#reading + 1] = b
        elseif b.shelf_state == "finished" then
            finished[#finished + 1] = b
        end
    end
    return { reading = reading, all = all, finished = finished }
end

return Shelves
