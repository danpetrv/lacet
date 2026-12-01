-- container.xml and the OPF, read with patterns: only the few tags and attributes a book needs
-- (rootfile; manifest items, spine itemrefs, the cover meta), in any quotes and order.
local Err = require("lacet.core.err")
local Paths = require("lacet.core.epub.paths")

local Opf = {}

local ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }

local function utf8(n)
    if n < 0x80 then
        return string.char(n)
    elseif n < 0x800 then
        return string.char(0xC0 + math.floor(n / 0x40), 0x80 + n % 0x40)
    elseif n < 0x10000 then
        return string.char(0xE0 + math.floor(n / 0x1000), 0x80 + math.floor(n / 0x40) % 0x40, 0x80 + n % 0x40)
    elseif n < 0x110000 then
        return string.char(
            0xF0 + math.floor(n / 0x40000),
            0x80 + math.floor(n / 0x1000) % 0x40,
            0x80 + math.floor(n / 0x40) % 0x40,
            0x80 + n % 0x40
        )
    end
    return nil
end

-- XML's character references and the five named entities, in an attribute's value.
function Opf.decode(s)
    return (
        s:gsub("&(#?[xX]?)(%w+);", function(kind, name)
            if kind == "" then
                return ENTITIES[name]
            end
            local n = kind == "#" and tonumber(name) or tonumber(name, 16)
            return n and n > 0 and utf8(n) or nil
        end)
    )
end
local decode = Opf.decode

local function attrs(tag)
    local out = {}
    for name, _, value in tag:gmatch("([%w_:%-]+)%s*=%s*([\"'])(.-)%2") do
        out[name:lower()] = decode(value)
    end
    return out
end

-- Every <name ...> tag (with or without a namespace prefix) as a table of its attributes.
local function tags(xml, name)
    local out = {}
    for prefix, body in xml:gmatch("<([%w_]*:?)" .. name .. "(%s[^>]*)>") do
        if prefix == "" or prefix:sub(-1) == ":" then
            out[#out + 1] = attrs(body)
        end
    end
    return out
end

function Opf.rootfile(container)
    if type(container) == "string" then
        local root = tags(container, "rootfile")[1]
        if root and root["full-path"] and root["full-path"] ~= "" then
            return root["full-path"]
        end
    end
    return "OEBPS/content.opf"
end

function Opf.is_document(item)
    local mt, path = item.media_type or "", (item.path or ""):lower()
    return mt:find("html", 1, true) ~= nil or path:match("%.x?html?$") ~= nil
end

local function is_image(item)
    return (item.media_type or ""):match("^image/") ~= nil
end

function Opf.parse(xml, opf_path)
    if type(xml) ~= "string" or not xml:find("<[%w_]*:?manifest[%s>]") then
        return nil, Err.new("invalid", "not an OPF")
    end
    xml = xml:gsub("<!%-%-.-%-%->", "")
    local items, order = {}, {}
    for _, a in ipairs(tags(xml, "item")) do
        local path = a.id and Paths.resolve(opf_path, a.href)
        if a.id and not items[a.id] then
            if path then
                items[a.id] = { path = path, media_type = a["media-type"], properties = a.properties }
                order[#order + 1] = a.id
            else
                -- Out of the book (or no href): no file, but crengine still counts its itemref,
                -- so it keeps its place in the spine under a name no file has.
                items[a.id] = { path = "#" .. a.id, rejected = true }
            end
        end
    end
    local spine = {}
    for _, a in ipairs(tags(xml, "itemref")) do
        if a.idref and items[a.idref] then
            spine[#spine + 1] = a.idref
        end
    end
    local ncx = tags(xml, "spine")[1]
    ncx = ncx and ncx.toc
    if not (ncx and items[ncx]) then
        ncx = nil
        for _, id in ipairs(order) do
            if items[id].media_type == "application/x-dtbncx+xml" then
                ncx = id
                break
            end
        end
    end
    local cover
    for _, m in ipairs(tags(xml, "meta")) do
        if m.name == "cover" and m.content and items[m.content] then
            cover = m.content
        end
    end
    for _, id in ipairs(order) do
        local props = " " .. (items[id].properties or "") .. " "
        if not cover and props:find(" cover%-image ") then
            cover = id
        end
    end
    for _, id in ipairs(order) do
        if not cover and is_image(items[id]) and (id .. items[id].path):lower():find("cover", 1, true) then
            cover = id
        end
    end
    return { items = items, order = order, spine = spine, ncx = ncx, cover = cover }
end

return Opf
