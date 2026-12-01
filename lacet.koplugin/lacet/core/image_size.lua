-- A picture's width and height from its first bytes, without decoding it: PNG (IHDR) and JPEG
-- (the frame header, SOFn, after whatever segments come first). Nil for anything else.
local ImageSize = {}

local function u16(s, i)
    local a, b = s:byte(i, i + 1)
    return b and a * 256 + b or nil
end

local function u32(s, i)
    local hi, lo = u16(s, i), u16(s, i + 2)
    return lo and hi * 65536 + lo or nil
end

-- SOF markers: C0–CF but C4 (DHT), C8 (JPG) and CC (DAC).
local function is_sof(m)
    return m >= 0xC0 and m <= 0xCF and m ~= 0xC4 and m ~= 0xC8 and m ~= 0xCC
end

local function jpeg(s)
    local i = 3
    while i + 3 <= #s do
        if s:byte(i) ~= 0xFF then
            return nil
        end
        local m = s:byte(i + 1)
        if m == 0xFF then
            i = i + 1 -- fill byte
        elseif m == 0xD8 or m == 0x01 or (m >= 0xD0 and m <= 0xD7) then
            i = i + 2 -- no length
        else
            local len = u16(s, i + 2)
            if not len then
                return nil
            end
            if is_sof(m) then
                local h, w = u16(s, i + 5), u16(s, i + 7)
                if not w then
                    return nil
                end
                return w, h
            end
            i = i + 2 + len
        end
    end
    return nil
end

function ImageSize.of(s)
    if type(s) ~= "string" then
        return nil
    end
    if s:sub(1, 8) == "\137PNG\r\n\26\n" and s:sub(13, 16) == "IHDR" then
        local w, h = u32(s, 17), u32(s, 21)
        if h then
            return w, h
        end
        return nil
    end
    if s:sub(1, 2) == "\255\216" then
        return jpeg(s)
    end
    return nil
end

return ImageSize
