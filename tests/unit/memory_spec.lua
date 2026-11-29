local Memory = require("pereplet.infra.memory")

local function reader(text)
    return function()
        return text
    end
end

describe("Memory", function()
    it("reads MemAvailable", function()
        expect(Memory.available_kb(reader("MemTotal: 500000 kB\nMemAvailable:   123456 kB\n"))):to_be(123456)
    end)

    it("lets jobs run with 64 MB free and holds them below", function()
        expect(Memory.checker(reader("MemAvailable: 65536 kB"))()):to_be(true)
        expect(Memory.checker(reader("MemAvailable: 65535 kB"))()):to_be(false)
    end)

    it("does not block when it cannot tell", function()
        expect(Memory.checker(reader("MemTotal: 1 kB"))()):to_be(true)
        expect(Memory.checker(reader(nil))()):to_be(true)
    end)
end)
