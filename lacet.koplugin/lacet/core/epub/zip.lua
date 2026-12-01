-- A ZIP writer for EPUBs: files stored as they are (no compression), CRC-32, UTF-8 names,
-- written as it goes through write(bytes), so a big book never sits in memory twice.
local bit = require("bit")

local Zip = {}

local CRC = {}
for i = 0, 255 do
    local c = i
    for _ = 1, 8 do
        if bit.band(c, 1) == 1 then
            c = bit.bxor(0xEDB88320, bit.rshift(c, 1))
        else
            c = bit.rshift(c, 1)
        end
    end
    CRC[i] = c
end

function Zip.crc32(s)
    local c = bit.bnot(0)
    local band, bxor, rshift, byte = bit.band, bit.bxor, bit.rshift, string.byte
    for i = 1, #s do
        c = bxor(CRC[band(bxor(c, byte(s, i)), 0xFF)], rshift(c, 8))
    end
    c = bit.bnot(c)
    return c < 0 and c + 4294967296 or c
end

local function u16(n)
    return string.char(n % 256, math.floor(n / 256) % 256)
end

local function u32(n)
    return u16(n % 65536) .. u16(math.floor(n / 65536) % 65536)
end

local DATE = 33 -- 1980-01-01 in DOS format
local VERSION = 20

local Writer = {}
Writer.__index = Writer

function Zip.writer(write)
    return setmetatable({ write = write, offset = 0, central = {}, names = {} }, Writer)
end

function Writer:out(s)
    self.write(s)
    self.offset = self.offset + #s
end

-- crc: the data's CRC-32 when the caller knows it already (a part built in before).
function Writer:add(name, data, crc)
    if self.names[name] then
        error("zip: " .. name .. " added twice", 2)
    end
    self.names[name] = true
    local flags = name:find("[\128-\255]") and 0x0800 or 0 -- the name is UTF-8
    local size = #data
    crc = crc or Zip.crc32(data)
    local common = u16(VERSION)
        .. u16(flags)
        .. u16(0)
        .. u16(0)
        .. u16(DATE)
        .. u32(crc)
        .. u32(size)
        .. u32(size)
    self.central[#self.central + 1] = "PK\1\2"
        .. u16(VERSION)
        .. common
        .. u16(#name)
        .. u16(0)
        .. u16(0)
        .. u16(0)
        .. u16(0)
        .. u32(0)
        .. u32(self.offset)
        .. name
    self:out("PK\3\4" .. common .. u16(#name) .. u16(0) .. name)
    self:out(data)
end

function Writer:close()
    local start = self.offset
    local cd = table.concat(self.central)
    self:out(cd)
    local n = #self.central
    self:out("PK\5\6" .. u16(0) .. u16(0) .. u16(n) .. u16(n) .. u32(#cd) .. u32(start) .. u16(0))
end

return Zip
