-- A place in a chapter two ways: as crengine (KOReader's reader) names it, and as EPUB CFI steps
-- over the chapter's original XHTML (core/epub/xml.lua).
--
-- crengine, inside a chapter's body: "p[3]/em/text()[2]" and an offset. "[k]" is the k-th child
-- with that tag, written only when there are several; "text()[k]" the k-th text node, "[k]"
-- only when there are several. crengine's text has every whitespace run made one space (a
-- leading one too, it stays), and drops whitespace-only text between blocks.
--
-- CFI: steps from the document: /2 is <html>, its children /2 <head>, /4 <body>, and so on: an
-- even step 2k is the k-th element, an odd 2k+1 the text after the k-th element (comments do not
-- split it). The offset counts characters as written: an entity is one, whitespace runs are
-- not made one.
local Xml = require("pereplet.core.epub.xml")

local Locate = {}

local WS = { [" "] = true, ["\t"] = true, ["\n"] = true, ["\r"] = true, ["\f"] = true }

-- Elements whose whitespace-only text crengine drops (a block holding blocks).
local BLOCK = {}
for name in
    ([[address article aside blockquote body center dd details div dl dt figcaption figure footer form
    h1 h2 h3 h4 h5 h6 head header hr html li main nav ol p pre section summary table tbody td tfoot th
    thead tr ul]]):gmatch("%S+")
do
    BLOCK[name] = true
end

local function local_name(tag)
    return (tag:match(":([^:]+)$") or tag):lower()
end

local function blank(raw)
    return raw:match("^[ \t\n\r\f]*$") ~= nil
end

-- The offset in crengine's text of the place `raw_offset` characters into the original.
function Locate.collapse(raw, raw_offset)
    local units = Xml.units(raw)
    local n, prev = 0, false
    for i = 1, math.min(raw_offset, #units) do
        local ws = WS[units[i]] or false
        if not (ws and prev) then
            n = n + 1
        end
        prev = ws
    end
    return n
end

-- The other way: the offset in the original of crengine's character `offset`.
function Locate.expand(raw, offset)
    local units = Xml.units(raw)
    local n, prev = 0, false
    for i = 1, #units do
        local ws = WS[units[i]] or false
        if not (ws and prev) then
            if n == offset then
                return i - 1
            end
            n = n + 1
        end
        prev = ws
    end
    return #units
end

-- Whether crengine has this text node of `parent`.
local function kept(parent, node)
    if not blank(node.text) then
        return true
    end
    local name = local_name(parent.tag)
    if name == "body" or name == "html" or name == "head" or name == "#document" then
        return false
    end
    -- Nothing before it in its parent (a run of blanks at a paragraph's start): dropped.
    local first = true
    for _, c in ipairs(parent.children) do
        if c == node then
            break
        end
        if c.tag or not blank(c.text) then
            first = false
            break
        end
    end
    if first then
        return false
    end
    local holds_blocks = false
    for _, c in ipairs(parent.children) do
        if c.text and not blank(c.text) then
            return true
        end
        if c.tag and BLOCK[local_name(c.tag)] then
            holds_blocks = true
        end
    end
    return not holds_blocks
end

-- Every text node in document order: { trail = child indexes from the root, node, parent }.
local cache = setmetatable({}, { __mode = "k" })

local function texts(root)
    if cache[root] then
        return cache[root]
    end
    local out = {}
    local function walk(el, trail)
        for i, c in ipairs(el.children) do
            local t = { unpack(trail) }
            t[#t + 1] = i
            if c.tag then
                walk(c, t)
            else
                out[#out + 1] = { trail = t, node = c, parent = el }
            end
        end
    end
    walk(root, {})
    cache[root] = out
    return out
end

local function before(a, b)
    for i = 1, math.min(#a, #b) do
        if a[i] ~= b[i] then
            return a[i] < b[i]
        end
    end
    return #a < #b
end

-- The first text crengine shows at `trail` or after it.
local function next_text(root, trail)
    for _, e in ipairs(texts(root)) do
        if not before(e.trail, trail) and not blank(e.node.text) and kept(e.parent, e.node) then
            return e
        end
    end
    return nil
end

local function body_trail(root)
    local function find(el, depth)
        for i, c in ipairs(el.children) do
            if c.tag and local_name(c.tag) == "body" then
                return { i }
            end
        end
        if depth > 0 then
            for i, c in ipairs(el.children) do
                if c.tag then
                    local t = find(c, depth - 1)
                    if t then
                        table.insert(t, 1, i)
                        return t
                    end
                end
            end
        end
        return nil
    end
    return find(root, 1)
end

local function node_at(root, trail)
    local node = root
    for _, i in ipairs(trail) do
        node = node.children[i]
    end
    return node
end

-- crengine's path below the body -> the trail it names, and whether it ends at a text node.
local function resolve(root, xpath)
    local trail = body_trail(root)
    if not trail then
        return nil
    end
    local el = node_at(root, trail)
    for step in xpath:gmatch("[^/]+") do
        local name, k = step:match("^([^%[]+)%[(%d+)%]$")
        name, k = name or step, tonumber(k) or 1
        local seen, found = 0, nil
        for i, c in ipairs(el.children) do
            local match
            if name == "text()" then
                match = c.text ~= nil and kept(el, c)
            else
                match = c.tag ~= nil and local_name(c.tag) == name
            end
            if match then
                seen = seen + 1
                if seen == k then
                    found = i
                    break
                end
            end
        end
        if not found then
            return nil
        end
        trail[#trail + 1] = found
        if name == "text()" then
            return trail, true
        end
        el = el.children[found]
    end
    return trail, false
end

-- A trail to a text node and an offset in its original text -> CFI steps and offset.
local function steps_of(root, trail, raw)
    local steps, node = {}, root
    local offset = raw
    for depth, i in ipairs(trail) do
        local elements = 0
        local chunk = 0
        for j = 1, i - 1 do
            local c = node.children[j]
            if c.tag then
                elements = elements + 1
                chunk = 0
            else
                chunk = chunk + c.chars
            end
        end
        local child = node.children[i]
        if child.tag then
            steps[depth] = 2 * (elements + 1)
        else
            steps[depth] = 2 * elements + 1
            offset = chunk + raw
        end
        node = child
    end
    return steps, offset
end

-- crengine's path (below the chapter's body) and offset -> CFI steps and offset, or nil.
-- A path to an element (a picture) stands for the first text after it.
function Locate.to_cfi(root, xpath, offset)
    local trail, at_text = resolve(root, xpath or "")
    if not trail then
        return nil
    end
    local raw
    if at_text then
        local node = node_at(root, trail)
        offset = offset or 0
        if offset < 0 or offset > Locate.collapse(node.text, node.chars) then
            return nil
        end
        raw = Locate.expand(node.text, offset)
    else
        local e = next_text(root, trail)
        local body = body_trail(root)
        if not e or before(e.trail, body) then
            return nil
        end
        trail, raw = e.trail, 0
    end
    return steps_of(root, trail, raw)
end

-- A text node's trail and an offset in its original text -> crengine's path and offset.
local function xpointer_of(root, trail, raw)
    local body = body_trail(root)
    if not body or #trail <= #body then
        return nil
    end
    for i = 1, #body do
        if trail[i] ~= body[i] then
            return nil
        end
    end
    local out = {}
    local el = node_at(root, body)
    for depth = #body + 1, #trail do
        local child = el.children[trail[depth]]
        local count, k = 0, 0
        for j, c in ipairs(el.children) do
            local same
            if child.tag then
                same = c.tag ~= nil and local_name(c.tag) == local_name(child.tag)
            else
                same = c.text ~= nil and kept(el, c)
            end
            if same then
                count = count + 1
                if j == trail[depth] then
                    k = count
                end
            end
        end
        local name = child.tag and local_name(child.tag) or "text()"
        out[#out + 1] = count > 1 and (name .. "[" .. k .. "]") or name
        if child.text then
            return table.concat(out, "/"), Locate.collapse(child.text, raw)
        end
        el = child
    end
    return nil
end

-- CFI steps and offset -> crengine's path (below the chapter's body) and offset, or nil.
-- A CFI at an element or at text crengine does not keep goes to the next text it shows.
function Locate.to_xpointer(root, steps, raw)
    local node, trail = root, {}
    for depth, s in ipairs(steps or {}) do
        local last = depth == #steps
        if s % 2 == 0 then
            local k, seen, found = s / 2, 0, nil
            for i, c in ipairs(node.children or {}) do
                if c.tag then
                    seen = seen + 1
                    if seen == k then
                        found = i
                        break
                    end
                end
            end
            if not found then
                return nil
            end
            trail[#trail + 1] = found
            node = node.children[found]
            if last then
                local e = next_text(root, trail)
                if not e then
                    return nil
                end
                return xpointer_of(root, e.trail, 0)
            end
        elseif not last then
            return nil
        else
            -- The text after the k-th element: the text nodes up to the next element.
            local k, seen = (s - 1) / 2, 0
            local chunk, after = {}, nil
            for i, c in ipairs(node.children) do
                if c.tag then
                    seen = seen + 1
                    if seen > k then
                        break
                    end
                elseif seen == k then
                    chunk[#chunk + 1] = i
                end
                if seen == k and not after then
                    after = i
                end
            end
            if seen < k then
                return nil
            end
            local left = raw or 0
            for n, i in ipairs(chunk) do
                local c = node.children[i]
                if left < c.chars or (left == c.chars and n == #chunk) then
                    local t = { unpack(trail) }
                    t[#t + 1] = i
                    if kept(node, c) then
                        return xpointer_of(root, t, left)
                    end
                    local e = next_text(root, t)
                    if not e then
                        return nil
                    end
                    return xpointer_of(root, e.trail, 0)
                end
                left = left - c.chars
            end
            if #chunk == 0 and left == 0 then
                local t = { unpack(trail) }
                t[#t + 1] = (after or 0) + 1
                local e = next_text(root, t)
                if not e then
                    return nil
                end
                return xpointer_of(root, e.trail, 0)
            end
            return nil
        end
    end
    return nil
end

return Locate
