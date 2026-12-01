-- A Yandex book "in parts": its description (container, OPF, NCX) comes encrypted as arrays of
-- bytes (AES-256-CBC, the IV first) under one key for all books; every other file of the book
-- comes as it is, by its path inside the EPUB. Used inside jobs only.
local Base64 = require("lacet.core.base64")
local Cbc = require("lacet.core.cbc")
local Err = require("lacet.core.err")
local Url = require("lacet.core.url")

local Parts = {}
Parts.__index = Parts

local SECRET_FILE = "yandex/secret.json"

-- deps: client, ecb_decrypt(key, blocks), cache (a Store for the key).
function Parts.new(deps)
    return setmetatable({ client = deps.client, ecb_decrypt = deps.ecb_decrypt, cache = deps.cache }, Parts)
end

-- Yandex does not promise a field name: any string that is base64 of exactly 32 bytes.
local function find_key(v, depth)
    if type(v) == "string" then
        local key = Base64.decode(v)
        return key and #key == 32 and key or nil
    end
    if type(v) == "table" and depth < 6 then
        for _, x in pairs(v) do
            local key = find_key(x, depth + 1)
            if key then
                return key
            end
        end
    end
    return nil
end

function Parts:secret(renew)
    if not renew then
        local cached = self.cache:read(SECRET_FILE)
        local key = type(cached) == "table" and find_key(cached.secret, 0)
        if key then
            return key, true
        end
    end
    local data, err = self.client:get("/metadata_secret")
    if not data then
        return nil, err
    end
    local key = find_key(data, 0)
    if not key then
        return nil, Err.new("server", "metadata_secret: no key")
    end
    self.cache:write(SECRET_FILE, { secret = Base64.encode(key) })
    return key, false
end

local function bytes(list)
    if type(list) ~= "table" or #list == 0 then
        return nil
    end
    local out, char = {}, string.char
    for i, b in ipairs(list) do
        if type(b) ~= "number" or b < 0 or b > 255 or b % 1 ~= 0 then
            return nil
        end
        out[i] = char(b)
    end
    return table.concat(out)
end

local function decrypt(self, key, data)
    local out = {}
    for _, name in ipairs({ "opf", "container", "ncx" }) do
        if data[name] ~= nil then
            local raw = bytes(data[name])
            if not raw then
                return nil, Err.new("invalid", "metadata: " .. name .. " is not bytes")
            end
            local plain, err = Cbc.decrypt(self.ecb_decrypt, key, raw)
            if not plain then
                return nil, err
            end
            out[name] = plain
        end
    end
    return out
end

-- A decryption with the wrong key passes the padding now and then and gives garbage: what came
-- out must be an OPF (a manifest in it) to count.
local function usable(out)
    return out ~= nil and type(out.opf) == "string" and out.opf:find("<[%w_]*:?manifest[%s>]") ~= nil
end

-- The BookSource of book `id`; state is what describe() returned before ({ document }).
function Parts:source(id, state)
    local parts = self
    state = state or {}
    local src = { kind = "parts" }

    function src.describe()
        local data, err = parts.client:get("/books/" .. Url.encode(id) .. "/metadata/v4")
        if not data then
            return nil, err
        end
        if data.opf == nil or type(data.document_uuid) ~= "string" then
            return nil, Err.new("invalid", "metadata without opf or document")
        end
        local key, cached = parts:secret()
        if not key then
            return nil, cached
        end
        local out, derr = decrypt(parts, key, data)
        if not usable(out) and cached then
            -- The key may have changed: one fresh one.
            key, cached = parts:secret(true)
            if not key then
                return nil, cached
            end
            out, derr = decrypt(parts, key, data)
        end
        if not out then
            return nil, derr
        end
        if not usable(out) then
            return nil, Err.new("invalid", "the book's description is not an OPF")
        end
        state.document = data.document_uuid
        out.state = { document = data.document_uuid }
        return out
    end

    function src.fetch(path)
        if type(state.document) ~= "string" then
            return nil, Err.new("invalid", "no document: describe first")
        end
        return parts.client:raw("/documents/" .. Url.encode(state.document) .. "/content", { path = path })
    end

    return src
end

return Parts
