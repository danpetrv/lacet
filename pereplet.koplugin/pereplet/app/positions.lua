-- A reader's place (KOReader's xpointer) as the EPUB CFI of the book's own chapter, and back,
-- over the chapter files on the device (app/books). KOReader numbers the spine's items as
-- /body/DocFragment[n], every itemref, as the CFI's spine step does: n is the itemref n.
-- A chapter that is a stub in the build the reader has open gives no CFI: its text is not the
-- book's.
local Cfi = require("pereplet.core.epub.cfi")
local Fb3Positions = require("pereplet.app.fb3_positions")
local Locate = require("pereplet.core.epub.locate")
local Xml = require("pereplet.core.epub.xml")

local Positions = {}

-- The chapter last parsed: page turns stay in one chapter most of the time.
local last = {}

local function chapter(books, ref, n)
    local meta = books:meta(ref)
    local path = meta and meta.spine and meta.spine[n]
    if not path then
        return nil
    end
    if books:stubs(ref)[n] then
        return nil, "stub"
    end
    if last.ref == ref and last.path == path then
        return last.tree
    end
    local tree = Xml.parse(books:read_part(ref, path))
    if not tree then
        return nil
    end
    last = { ref = ref, path = path, tree = tree }
    return tree
end

local function split(xp)
    if type(xp) ~= "string" then
        return nil
    end
    local n, rest = xp:match("^/body/DocFragment%[(%d+)%](.*)$")
    if not n then
        -- A book of one chapter: crengine writes no index.
        rest = xp:match("^/body/DocFragment(/.*)$") or (xp == "/body/DocFragment" and "" or nil)
        n = rest and 1
    end
    n = tonumber(n)
    if not n then
        return nil
    end
    rest = rest:match("^/body/?(.*)$") or ""
    local path, offset = rest:match("^(.-)%.(%d+)$")
    if path then
        return n, path, tonumber(offset)
    end
    return n, rest, nil
end

local function point(books, ref, xp)
    local n, path, offset = split(xp)
    if not n then
        return nil
    end
    local tree = chapter(books, ref, n)
    if not tree then
        return nil
    end
    local steps, raw = Locate.to_cfi(tree, path, offset)
    if not steps then
        return nil
    end
    return Cfi.point(n - 1, steps, raw)
end

-- xp_start: the first character on screen; xp_end: the start of the next page (may be nil).
-- -> { start, end_ } | nil. An end that cannot be told (a stub ahead) is the start.
function Positions.to_cfi(books, ref, xp_start, xp_end)
    local start = point(books, ref, xp_start)
    if not start then
        return nil
    end
    return { start = start, end_ = point(books, ref, xp_end) or start }
end

-- A CFI start -> the reader's xpointer at that letter; at a chapter still on its way, the
-- chapter's start. Nil when the book has no such chapter.
function Positions.to_xpointer(books, ref, cfi)
    local c = Cfi.parse(cfi)
    local meta = c and books:meta(ref)
    local n = c and c.spine + 1
    if not (meta and meta.spine and meta.spine[n]) then
        return nil
    end
    local fragment = "/body/DocFragment[" .. n .. "]"
    local tree = chapter(books, ref, n)
    if not tree then
        return fragment
    end
    local path, offset = Locate.to_xpointer(tree, c.start.steps, c.start.offset)
    if not path then
        return fragment
    end
    return fragment .. "/body/" .. path .. "." .. offset
end

-- The translator for a book of the app, by its form: an EPUB in parts speaks CFI, a one-file FB3
-- speaks LitRes's paths. -> {
--   to_point(xp, next_xp) -> { start, end_ } | nil,
--   to_xpointer(start) -> xp | nil,
--   there(server, doc) -> xp | nil: where in the open document the service's position is }
function Positions.for_book(books, ref)
    local meta = books:meta(ref)
    if meta and meta.format == "file" then
        local index = books:index(ref)
        return {
            to_point = function(xp, next_xp)
                return Fb3Positions.to_point(index, xp, next_xp)
            end,
            to_xpointer = function(start)
                return Fb3Positions.to_xpointer(index, start)
            end,
            there = function(server, doc)
                local t = Fb3Positions.target(index, server, function(xp)
                    local page = doc:getPageFromXPointer(xp)
                    return page and page / math.max(1, doc:getPageCount()) or nil
                end)
                if t and t.xp and not doc:isXPointerInDocument(t.xp) then
                    -- The index has it, crengine's document does not: the percent, if any.
                    t = type(server.percent) == "number" and { percent = server.percent } or nil
                end
                if not t then
                    return nil
                end
                return t.xp or Fb3Positions.at_percent(doc, t.percent)
            end,
        }
    end
    return {
        to_point = function(xp, next_xp)
            return Positions.to_cfi(books, ref, xp, next_xp)
        end,
        to_xpointer = function(start)
            return Positions.to_xpointer(books, ref, start)
        end,
        there = function(server)
            return Positions.to_xpointer(books, ref, server.start)
        end,
    }
end

return Positions
