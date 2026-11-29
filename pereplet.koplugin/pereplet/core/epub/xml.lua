-- A chapter's XHTML as a tree, just enough to count EPUB CFI steps in it. Element nodes are
-- { tag, children }, text nodes { text, chars }: the text exactly as written (entities and
-- whitespace untouched) and its length in characters, a code point or an entity being one.
-- Comments, <?…?> and <!DOCTYPE> make no nodes; the text on both sides of a comment stays two
-- text nodes (crengine keeps them apart too). Void elements (br, img…) never have children.
local Err = require("pereplet.core.err")

local Xml = {}

local VOID = {
    area = true,
    base = true,
    br = true,
    col = true,
    embed = true,
    hr = true,
    img = true,
    input = true,
    link = true,
    meta = true,
    source = true,
    track = true,
    wbr = true,
}

-- The characters of a raw text: each code point or entity (&name; &#n;) on its own.
function Xml.units(raw)
    local out, i, n = {}, 1, #raw
    while i <= n do
        local c = raw:byte(i)
        local j
        if c == 38 then -- &
            j = select(2, raw:find("^&#?[%w]+;", i))
        end
        if not j then
            j = i
            while j < n do
                local b = raw:byte(j + 1)
                if b < 0x80 or b >= 0xC0 then
                    break
                end
                j = j + 1
            end
        end
        out[#out + 1] = raw:sub(i, j)
        i = j + 1
    end
    return out
end

function Xml.chars(raw)
    return #Xml.units(raw)
end

local function local_name(tag)
    return (tag:match(":([^:]+)$") or tag):lower()
end

-- The end of a tag that starts at `i` (after "<"): the position of its ">", skipping quoted
-- attribute values; nil if it never ends.
local function tag_end(s, i)
    while true do
        local j, _, ch = s:find("([\"'>])", i)
        if not j then
            return nil
        end
        if ch == ">" then
            return j
        end
        local q = s:find(ch, j + 1, true)
        if not q then
            return nil
        end
        i = q + 1
    end
end

local function bad(what)
    return nil, Err.new("invalid", "xhtml: " .. what)
end

function Xml.parse(s)
    if type(s) ~= "string" then
        return bad("no text")
    end
    if s:sub(1, 3) == "\239\187\191" then
        s = s:sub(4)
    end
    local root = { tag = "#document", children = {} }
    local stack = { root }
    local function add_text(raw)
        if raw ~= "" then
            local kids = stack[#stack].children
            kids[#kids + 1] = { text = raw, chars = Xml.chars(raw) }
        end
    end
    local i, n = 1, #s
    while i <= n do
        local lt = s:find("<", i, true)
        if not lt then
            add_text(s:sub(i))
            break
        end
        add_text(s:sub(i, lt - 1))
        if s:sub(lt, lt + 3) == "<!--" then
            local e = s:find("-->", lt + 4, true)
            if not e then
                return bad("a comment never ends")
            end
            i = e + 3
        elseif s:sub(lt, lt + 8) == "<![CDATA[" then
            local e = s:find("]]>", lt + 9, true)
            if not e then
                return bad("CDATA never ends")
            end
            local raw = s:sub(lt + 9, e - 1)
            local kids = stack[#stack].children
            -- In CDATA "&" is a character like any other.
            kids[#kids + 1] = { text = raw, chars = Xml.chars((raw:gsub("&", "?"))) }
            i = e + 3
        elseif s:sub(lt + 1, lt + 1) == "?" then
            local e = s:find("?>", lt + 2, true)
            if not e then
                return bad("<? never ends")
            end
            i = e + 2
        elseif s:sub(lt + 1, lt + 1) == "!" then
            local e = s:find(">", lt + 2, true)
            if not e then
                return bad("<! never ends")
            end
            i = e + 1
        elseif s:sub(lt + 1, lt + 1) == "/" then
            local e = s:find(">", lt + 2, true)
            local name = e and s:sub(lt + 2, e - 1):match("^%s*([^%s>]+)%s*$")
            if not name then
                return bad("a broken closing tag")
            end
            local top = stack[#stack]
            if top.tag == name then
                stack[#stack] = nil
            elseif not VOID[local_name(name)] then
                return bad("</" .. name .. "> closes <" .. tostring(top.tag) .. ">")
            end
            i = e + 1
        else
            local e = tag_end(s, lt + 1)
            local name = e and s:match("^([%w_:%.%-]+)", lt + 1)
            if not name then
                return bad("a broken tag")
            end
            local node = { tag = name, children = {} }
            local kids = stack[#stack].children
            kids[#kids + 1] = node
            if s:sub(e - 1, e - 1) ~= "/" and not VOID[local_name(name)] then
                stack[#stack + 1] = node
            end
            i = e + 1
        end
    end
    if #stack > 1 then
        return bad("<" .. stack[#stack].tag .. "> is never closed")
    end
    if #Xml.elements(root) == 0 then
        return bad("no elements")
    end
    return root
end

-- The element children of a node, in order.
function Xml.elements(node)
    local out = {}
    for _, c in ipairs(node.children or {}) do
        if c.tag then
            out[#out + 1] = c
        end
    end
    return out
end

local function find(node, name, depth)
    for _, c in ipairs(Xml.elements(node)) do
        if local_name(c.tag) == name then
            return c
        end
    end
    if depth > 0 then
        for _, c in ipairs(Xml.elements(node)) do
            local f = find(c, name, depth - 1)
            if f then
                return f
            end
        end
    end
    return nil
end

-- The <body> of the chapter: under <html>, or on its own.
function Xml.body(root)
    return find(root, "body", 1)
end

return Xml
