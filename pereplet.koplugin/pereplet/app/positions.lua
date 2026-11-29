-- A reader's place (KOReader's xpointer) as the EPUB CFI of the book's own chapter, and back,
-- over the chapter files on the device (app/books). KOReader numbers the spine's items as
-- /body/DocFragment[n], every itemref, as the CFI's spine step does: n is the itemref n.
-- A chapter that is a stub in the build the reader has open gives no CFI: its text is not the
-- book's.
local Cfi = require("pereplet.core.epub.cfi")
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

return Positions
