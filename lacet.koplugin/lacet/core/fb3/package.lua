-- Where an FB3 file keeps its text. FB3 is an OPC package (a ZIP): [Content_Types].xml names
-- the body by its content type; else the description's relations point at it; else it is where
-- every LitRes book has it.
local Package = {}

local DEFAULT = "fb3/body.xml"
local BODY_TYPE = "application/fb3-body+xml"

-- A path inside the package, without "..", or nil.
local function clean(path)
    if type(path) ~= "string" then
        return nil
    end
    path = path:gsub("^/+", "")
    if path == "" or path:find("\\", 1, true) then
        return nil
    end
    for part in path:gmatch("[^/]+") do
        if part == ".." or part == "." then
            return nil
        end
    end
    return path
end

local function attr(tag, name)
    return tag:match("%s" .. name .. '%s*=%s*"([^"]*)"') or tag:match("%s" .. name .. "%s*=%s*'([^']*)'")
end

-- content_types: [Content_Types].xml; description_rels: fb3/_rels/description.xml.rels (both
-- may be nil). -> the body's path inside the package.
function Package.body_path(content_types, description_rels)
    for tag in (content_types or ""):gmatch("<Override%s[^>]*>") do
        if attr(tag, "ContentType") == BODY_TYPE then
            local path = clean(attr(tag, "PartName"))
            if path then
                return path
            end
        end
    end
    for tag in (description_rels or ""):gmatch("<Relationship%s[^>]*>") do
        local typ = attr(tag, "Type") or ""
        if typ:match("/relationships/body$") then
            local target = attr(tag, "Target")
            local path = target and clean(target:sub(1, 1) == "/" and target or ("fb3/" .. target))
            if path then
                return path
            end
        end
    end
    return DEFAULT
end

return Package
