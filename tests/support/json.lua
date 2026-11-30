-- A plain JSON codec for tests (the device uses KOReader's rapidjson).
-- encode(t) -> string; decode(s) -> value, or nil + message.
local M = {}

local escapes = {
    ['"'] = '\\"',
    ["\\"] = "\\\\",
    ["\b"] = "\\b",
    ["\f"] = "\\f",
    ["\n"] = "\\n",
    ["\r"] = "\\r",
    ["\t"] = "\\t",
}

local function is_array(t)
    local n = 0
    for _ in pairs(t) do
        n = n + 1
    end
    for i = 1, n do
        if t[i] == nil then
            return false
        end
    end
    return true
end

local function encode(v, out)
    local t = type(v)
    if t == "nil" then
        out[#out + 1] = "null"
    elseif t == "boolean" then
        out[#out + 1] = tostring(v)
    elseif t == "number" then
        out[#out + 1] = string.format("%.14g", v)
    elseif t == "string" then
        out[#out + 1] = '"'
            .. v:gsub('[%c"\\]', function(c)
                return escapes[c] or string.format("\\u%04x", c:byte())
            end)
            .. '"'
    elseif t == "table" then
        -- As rapidjson: a table marked __jsontype = "array" is an array even when empty.
        local mt = getmetatable(v)
        if (mt and mt.__jsontype == "array") or (next(v) ~= nil and is_array(v)) then
            out[#out + 1] = "["
            for i, x in ipairs(v) do
                if i > 1 then
                    out[#out + 1] = ","
                end
                encode(x, out)
            end
            out[#out + 1] = "]"
        else
            out[#out + 1] = "{"
            local keys = {}
            for k in pairs(v) do
                keys[#keys + 1] = tostring(k)
            end
            table.sort(keys)
            for i, k in ipairs(keys) do
                if i > 1 then
                    out[#out + 1] = ","
                end
                encode(k, out)
                out[#out + 1] = ":"
                local x = v[k]
                if x == nil then
                    x = v[tonumber(k)]
                end
                encode(x, out)
            end
            out[#out + 1] = "}"
        end
    else
        error("cannot encode " .. t)
    end
end

function M.encode(v)
    local out = {}
    encode(v, out)
    return table.concat(out)
end

local function decoder(s)
    local i = 1
    local function ws()
        i = s:find("[^ \t\r\n]", i) or #s + 1
    end
    local function fail(what)
        error({ json = what .. " at " .. i })
    end
    local value
    local function str()
        local out = {}
        i = i + 1
        while true do
            local c = s:sub(i, i)
            if c == "" then
                fail("unterminated string")
            elseif c == '"' then
                i = i + 1
                return table.concat(out)
            elseif c == "\\" then
                local e = s:sub(i + 1, i + 1)
                local map = {
                    b = "\b",
                    f = "\f",
                    n = "\n",
                    r = "\r",
                    t = "\t",
                    ['"'] = '"',
                    ["\\"] = "\\",
                    ["/"] = "/",
                }
                if map[e] then
                    out[#out + 1] = map[e]
                    i = i + 2
                elseif e == "u" then
                    local code = tonumber(s:sub(i + 2, i + 5), 16) or fail("bad escape")
                    if code < 0x80 then
                        out[#out + 1] = string.char(code)
                    elseif code < 0x800 then
                        out[#out + 1] = string.char(0xC0 + math.floor(code / 64), 0x80 + code % 64)
                    else
                        out[#out + 1] = string.char(
                            0xE0 + math.floor(code / 4096),
                            0x80 + math.floor(code / 64) % 64,
                            0x80 + code % 64
                        )
                    end
                    i = i + 6
                else
                    fail("bad escape")
                end
            else
                out[#out + 1] = c
                i = i + 1
            end
        end
    end
    function value()
        ws()
        local c = s:sub(i, i)
        if c == "{" then
            local t = {}
            i = i + 1
            ws()
            if s:sub(i, i) == "}" then
                i = i + 1
                return t
            end
            while true do
                ws()
                if s:sub(i, i) ~= '"' then
                    fail("expected key")
                end
                local k = str()
                ws()
                if s:sub(i, i) ~= ":" then
                    fail("expected colon")
                end
                i = i + 1
                t[k] = value()
                ws()
                local d = s:sub(i, i)
                i = i + 1
                if d == "}" then
                    return t
                elseif d ~= "," then
                    fail("expected , or }")
                end
            end
        elseif c == "[" then
            local t = {}
            i = i + 1
            ws()
            if s:sub(i, i) == "]" then
                i = i + 1
                return t
            end
            while true do
                t[#t + 1] = value()
                ws()
                local d = s:sub(i, i)
                i = i + 1
                if d == "]" then
                    return t
                elseif d ~= "," then
                    fail("expected , or ]")
                end
            end
        elseif c == '"' then
            return str()
        elseif s:sub(i, i + 3) == "true" then
            i = i + 4
            return true
        elseif s:sub(i, i + 4) == "false" then
            i = i + 5
            return false
        elseif s:sub(i, i + 3) == "null" then
            i = i + 4
            return nil
        else
            local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
            if not num or num == "" then
                fail("unexpected " .. (c == "" and "end" or c))
            end
            i = i + #num
            return tonumber(num)
        end
    end
    return function()
        local v = value()
        ws()
        if i <= #s then
            fail("trailing data")
        end
        return v
    end
end

function M.decode(s)
    local ok, v = pcall(decoder(s))
    if ok then
        return v
    end
    return nil, type(v) == "table" and v.json or tostring(v)
end

return M
