-- container.xml and the OPF, read with patterns: only the few tags and attributes a book needs
-- (rootfile; manifest items, spine itemrefs, the cover meta), in any quotes and order.
local Err = require("pereplet.core.err")
local Paths = require("pereplet.core.epub.paths")

local Opf = {}

local ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }

local function decode(s)
    return (
        s:gsub("&(#?[xX]?)(%w+);", function(kind, name)
            if kind == "" then
                return ENTITIES[name]
            end
            local n = kind == "#" and tonumber(name) or tonumber(name, 16)
            if n and n < 128 then
                return string.char(n)
            end
            return nil
        end)
    )
end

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
    local items, order = {}, {}
    for _, a in ipairs(tags(xml, "item")) do
        local path = a.id and Paths.resolve(opf_path, a.href)
        if path and not items[a.id] then
            items[a.id] = { path = path, media_type = a["media-type"], properties = a.properties }
            order[#order + 1] = a.id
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
