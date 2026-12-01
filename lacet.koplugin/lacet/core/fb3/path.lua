-- A place in an FB3 book two ways: as LitRes writes it, and as crengine (KOReader's reader)
-- names it, over an index of the book's fb3/body.xml.
--
-- LitRes: "/1/5/3/82/1.55". /1 is the root <fb3-body>; each step after it is the number of a
-- child, from one, counting elements and text alike but not whitespace-only text (the file is
-- indented). The last step "n.offset" is a text node in the same count and the offset in it, in
-- characters. Seen in the phone's own positions: "/…/3.381" in <p>text<note/>text</p> is the
-- text after the footnote; "/…/1/1.99" in <p>␣<em>text</em>␣</p> is inside the <em>.
--
-- crengine: "/FictionBook/body[1]/section[4]/section[2]/p[79]/text().55". "[k]" is the k-th
-- child with that tag, written only when there are several; "text()[k]" the k-th text node it
-- keeps. It renames <note> to <a>, moves <notes> into a second <body>, and keeps
-- whitespace-only text the way it does in XHTML (core/epub/locate.lua): not at the start of a
-- paragraph, not between blocks. Offsets are characters in both; LitRes counts them as written,
-- crengine with each whitespace run made one space (core/epub/locate.lua's collapse/expand).
--
-- The index: { t = tag, k = { children } } for an element, { n = characters, r = raw } for text
-- (r only when the text has a whitespace run, to count crengine's offsets over), { w = 1 } for
-- whitespace-only text crengine keeps (LitRes does not count it). Plain tables, so it goes to
-- JSON as it is. v: the version of this shape; an older index is built again.
local Err = require("lacet.core.err")
local Locate = require("lacet.core.epub.locate")
local Xml = require("lacet.core.epub.xml")

local Path = {}

local VERSION = 2
Path.VERSION = VERSION

-- What crengine calls a tag, when not by its FB3 name.
local CRE = { note = "a" }

-- Inline tags; any other element is a block for whitespace's sake.
local INLINE = {}
for name in ("a br code em img note spacing span strikethrough strong sub sup underline"):gmatch("%S+") do
    INLINE[name] = true
end

local function local_name(tag)
    return (tag:match(":([^:]+)$") or tag)
end

local function blank(raw)
    return raw:match("^[ \t\n\r\f]*$") ~= nil
end

-- Whether crengine keeps the whitespace-only text node `i` of `el`.
local function kept(el, i, name)
    if name == "fb3-body" then
        return false
    end
    local first = true
    for j = 1, i - 1 do
        local c = el.children[j]
        if c.tag or not blank(c.text) then
            first = false
            break
        end
    end
    if first then
        return false
    end
    for _, c in ipairs(el.children) do
        if c.text and not blank(c.text) then
            return true
        end
        if c.tag and not INLINE[local_name(c.tag)] then
            return false
        end
    end
    return true
end

local function build(el)
    local name = local_name(el.tag)
    local k = {}
    for i, c in ipairs(el.children) do
        if c.tag then
            k[#k + 1] = build(c)
        elseif not blank(c.text) then
            k[#k + 1] = { n = c.chars, r = c.text:find("[ \t\n\r\f][ \t\n\r\f]") and c.text or nil }
        elseif kept(el, i, name) then
            k[#k + 1] = { w = 1 }
        end
    end
    return { t = name, k = k }
end

-- body.xml -> the index, or nil, Err.
function Path.index(body_xml)
    local doc, err = Xml.parse(body_xml)
    if not doc then
        return nil, err
    end
    local root = Xml.elements(doc)[1]
    if not root or local_name(root.tag) ~= "fb3-body" then
        return nil, Err.new("invalid", "fb3: no <fb3-body>")
    end
    local index = build(root)
    index.v = VERSION
    return index
end

-- "/1/5/3/82/1.55" -> { steps = { 1, 5, 3, 82 }, node = 1, offset = 55 } | nil
function Path.parse(path)
    if type(path) ~= "string" then
        return nil
    end
    local head, node, offset = path:match("^/([%d/]+)/(%d+)%.(%d+)$")
    if not head or head:find("//", 1, true) or head:sub(-1) == "/" then
        return nil
    end
    local steps = {}
    for s in head:gmatch("%d+") do
        steps[#steps + 1] = tonumber(s)
    end
    return { steps = steps, node = tonumber(node), offset = tonumber(offset) }
end

-- The children LitRes counts.
local function counted(el)
    local out = {}
    for _, c in ipairs(el.k or {}) do
        if not c.w then
            out[#out + 1] = c
        end
    end
    return out
end

local function cre_name(t)
    return CRE[t] or t
end

-- crengine's step for child `child` of `el`: "p", "p[3]", "text()", "text()[2]".
local function cre_step(el, child)
    local name = child.t and cre_name(child.t) or "text()"
    local count, k = 0, nil
    for _, c in ipairs(el.k) do
        local same
        if child.t then
            same = c.t ~= nil and cre_name(c.t) == name
        else
            same = c.t == nil
        end
        if same then
            count = count + 1
            if c == child then
                k = count
            end
        end
    end
    return count > 1 and (name .. "[" .. k .. "]") or name
end

local function has_notes(index)
    for _, c in ipairs(index.k or {}) do
        if c.t == "notes" then
            return true
        end
    end
    return false
end

local function body_step(index)
    return has_notes(index) and "/FictionBook/body[1]" or "/FictionBook/body"
end

-- LitRes's path -> crengine's xpointer, or nil when the path is not in this book.
function Path.to_xpointer(index, path)
    local p = Path.parse(path)
    if not (p and index and p.steps[1] == 1) then
        return nil
    end
    local out, el = { body_step(index) }, index
    for i = 2, #p.steps do
        local child = counted(el)[p.steps[i]]
        if not (child and child.t) or child.t == "notes" then
            return nil
        end
        out[#out + 1] = cre_step(el, child)
        el = child
    end
    local leaf = counted(el)[p.node]
    if not (leaf and leaf.n) or p.offset > leaf.n then
        return nil
    end
    out[#out + 1] = cre_step(el, leaf)
    local offset = leaf.r and Locate.collapse(leaf.r, p.offset) or p.offset
    return table.concat(out, "/") .. "." .. offset
end

-- The first text LitRes counts inside `el`, as child numbers below it, or nil.
local function first_text(el, trail)
    for i, c in ipairs(counted(el)) do
        local t = { unpack(trail) }
        t[#t + 1] = i
        if c.n then
            return t
        end
        if c.t and c.t ~= "notes" then
            local found = first_text(c, t)
            if found then
                return found
            end
        end
    end
    return nil
end

-- The first text LitRes counts at the child `raw` of the last element of `chain` (an index in
-- its full child list) or after it, in reading order.
local function text_from(chain, raw)
    for depth = #chain, 1, -1 do
        local link = chain[depth]
        local el = link.el
        local start = depth == #chain and raw or link.raw + 1
        for j = start, #el.k do
            local c = el.k[j]
            if c.t == "notes" then
                return nil
            end
            local n = link.counted_before(j)
            if c.n then
                local t = { unpack(link.trail) }
                t[#t + 1] = n
                return t
            end
            if c.t then
                local t = { unpack(link.trail) }
                t[#t + 1] = n
                local found = first_text(c, t)
                if found then
                    return found
                end
            end
        end
    end
    return nil
end

-- A link of the walk: the element, the LitRes steps to it, and LitRes's number of its j-th child.
local function link_of(el, trail)
    return {
        el = el,
        trail = trail,
        counted_before = function(j)
            local n = 0
            for x = 1, j do
                if not el.k[x].w then
                    n = n + 1
                end
            end
            return n
        end,
    }
end

local function render(trail, offset)
    return "/" .. table.concat(trail, "/") .. "." .. offset
end

-- crengine's xpointer -> LitRes's path, or nil. A place LitRes does not count (whitespace
-- crengine keeps, an element) is the next letter LitRes has.
function Path.from_xpointer(index, xp)
    if not (index and type(xp) == "string") then
        return nil
    end
    local rest = xp:match("^/FictionBook/(.*)$")
    if not rest then
        return nil
    end
    local parts = {}
    for s in rest:gmatch("[^/]+") do
        parts[#parts + 1] = s
    end
    local last = parts[#parts]
    local offset
    if last then
        local name, off = last:match("^(.-)%.(%d+)$")
        if name then
            parts[#parts] = name
            offset = tonumber(off)
        end
    end
    local first = table.remove(parts, 1)
    local bname, bk = (first or ""):match("^([^%[]+)%[?(%d*)%]?$")
    if bname ~= "body" or (bk ~= "" and bk ~= "1") then
        return nil
    end
    local el, trail = index, { 1 }
    local chain = { link_of(index, trail) }
    for i, step in ipairs(parts) do
        local name, k = step:match("^([^%[]+)%[(%d+)%]$")
        name, k = name or step, tonumber(k) or 1
        local seen, found = 0, nil
        for j, c in ipairs(el.k) do
            local match
            if name == "text()" then
                match = c.t == nil
            else
                match = c.t ~= nil and cre_name(c.t) == name
            end
            if match then
                seen = seen + 1
                if seen == k then
                    found = j
                    break
                end
            end
        end
        if not found then
            return nil
        end
        local link = chain[#chain]
        link.raw = found
        local child = el.k[found]
        if name == "text()" then
            if i ~= #parts then
                return nil
            end
            if child.w then
                local t = text_from(chain, found + 1)
                return t and render(t, 0) or nil
            end
            offset = offset or 0
            local length = child.r and Locate.collapse(child.r, child.n) or child.n
            if offset > length then
                return nil
            end
            local t = { unpack(trail) }
            t[#t + 1] = link.counted_before(found)
            return render(t, child.r and Locate.expand(child.r, offset) or offset)
        end
        if child.t == "notes" then
            return nil
        end
        trail = { unpack(trail) }
        trail[#trail + 1] = link.counted_before(found)
        el = child
        chain[#chain + 1] = link_of(el, trail)
    end
    -- An element: its first letter, or the next one after it.
    local t = first_text(el, trail)
    if not t and #chain > 1 then
        chain[#chain] = nil
        t = text_from(chain, chain[#chain].raw + 1)
    end
    return t and render(t, 0) or nil
end

-- Every text LitRes counts, as paths without the offset, in reading order (notes left out).
function Path.texts(index)
    local out = {}
    local function walk(el, trail)
        for i, c in ipairs(counted(el)) do
            local t = { unpack(trail) }
            t[#t + 1] = i
            if c.n then
                out[#out + 1] = "/" .. table.concat(t, "/")
            elseif c.t and c.t ~= "notes" then
                walk(c, t)
            end
        end
    end
    walk(index, { 1 })
    return out
end

return Path
