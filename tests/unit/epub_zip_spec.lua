local Zip = require("lacet.core.epub.zip")
local tmp = require("support.tmp")

local function build(entries)
    local chunks = {}
    local w = Zip.writer(function(s)
        chunks[#chunks + 1] = s
    end)
    for _, e in ipairs(entries) do
        w:add(e[1], e[2])
    end
    w:close()
    return table.concat(chunks)
end

describe("Zip", function()
    it("CRC-32 of the check string", function()
        expect(Zip.crc32("123456789")):to_be(0xCBF43926)
        expect(Zip.crc32("")):to_be(0)
    end)

    it("an archive Python's zipfile reads back byte for byte", function()
        local files = {
            { "mimetype", "application/epub+zip" },
            { "OEBPS/Текст/глава 1.xhtml", "<p>Привет</p>" .. string.rep("\0\255", 300) },
            { "empty.css", "" },
        }
        local dir = tmp.dir()
        tmp.write(dir .. "/t.zip", build(files))
        expect(os.execute("python3 -m zipfile -t '" .. dir .. "/t.zip' > /dev/null 2>&1")):to_be(0)
        expect(os.execute("cd '" .. dir .. "' && python3 -m zipfile -e t.zip out > /dev/null 2>&1")):to_be(0)
        for _, f in ipairs(files) do
            expect(tmp.read(dir .. "/out/" .. f[1])):to_be(f[2])
        end
        -- Names in their order, the first one stored at offset 0 with its name right after the header.
        local py = "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1]); "
            .. "print('|'.join(i.filename+':'+str(i.compress_type) for i in z.infolist()))"
        local p = io.popen('python3 -c "' .. py .. "\" '" .. dir .. "/t.zip'")
        local listing = p:read("*l")
        p:close()
        expect(listing):to_be("mimetype:0|OEBPS/Текст/глава 1.xhtml:0|empty.css:0")
        local raw = tmp.read(dir .. "/t.zip")
        expect(raw:sub(31, 38)):to_be("mimetype")
        expect(raw:sub(39, 58)):to_be("application/epub+zip")
    end)

    it("a CRC given is taken as it is, not counted again", function()
        local crc32, counted = Zip.crc32, 0
        Zip.crc32 = function(data)
            counted = counted + 1
            return crc32(data)
        end
        local chunks = {}
        local w = Zip.writer(function(s)
            chunks[#chunks + 1] = s
        end)
        w:add("a.txt", "alpha", crc32("alpha"))
        w:add("b.txt", "beta")
        w:close()
        Zip.crc32 = crc32
        expect(counted):to_be(1)
        local dir = tmp.dir()
        tmp.write(dir .. "/t.zip", table.concat(chunks))
        expect(os.execute("python3 -m zipfile -t '" .. dir .. "/t.zip' > /dev/null 2>&1")):to_be(0)
    end)

    it("the same name twice is an error", function()
        local w = Zip.writer(function() end)
        w:add("a", "1")
        expect(function()
            w:add("a", "2")
        end):to_fail("twice")
    end)
end)
