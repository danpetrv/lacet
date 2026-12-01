local ImageSize = require("lacet.core.image_size")

local function u32(n)
    return string.char(
        math.floor(n / 16777216) % 256,
        math.floor(n / 65536) % 256,
        math.floor(n / 256) % 256,
        n % 256
    )
end
local function u16(n)
    return string.char(math.floor(n / 256) % 256, n % 256)
end

local function png(w, h)
    return "\137PNG\r\n\26\n" .. "\0\0\0\13IHDR" .. u32(w) .. u32(h) .. "\8\2\0\0\0" .. string.rep("p", 20)
end

-- An APP0 segment first, then the frame: as cameras and covers have it.
local function jpeg(w, h, sof)
    return "\255\216"
        .. "\255\224"
        .. u16(16)
        .. "JFIF\0\1\1\0\0\1\0\1\0\0"
        .. "\255"
        .. (sof or "\192")
        .. u16(17)
        .. "\8"
        .. u16(h)
        .. u16(w)
        .. string.rep("j", 20)
end

describe("ImageSize", function()
    it("a PNG's size from its header", function()
        expect({ ImageSize.of(png(600, 900)) }):to_equal({ 600, 900 })
    end)

    it("a JPEG's size from its frame, past other segments", function()
        expect({ ImageSize.of(jpeg(415, 640)) }):to_equal({ 415, 640 })
        expect({ ImageSize.of(jpeg(5000, 7000, "\194")) }):to_equal({ 5000, 7000 }) -- progressive
    end)

    it("not a picture, or cut short: nil", function()
        expect(ImageSize.of("hello")):to_be_nil()
        expect(ImageSize.of("\255\216\255\224\0\16JF")):to_be_nil()
        expect(ImageSize.of("\137PNG\r\n\26\n\0\0")):to_be_nil()
    end)
end)
