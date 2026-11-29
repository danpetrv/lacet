local Providers = require("pereplet.app.providers")
local Fake = require("contract.fake_provider")

describe("Providers", function()
    it("register rejects incomplete provider", function()
        local reg = Providers.new()
        local p = Fake.new()
        p.open = nil
        expect(function()
            reg:register(p)
        end):to_fail("open")
    end)

    it("refuses two providers with one id", function()
        local reg = Providers.new()
        reg:register(Fake.new({ id = "a" }))
        expect(function()
            reg:register(Fake.new({ id = "a" }))
        end):to_fail("already")
    end)

    it("finds by id and keeps the order of registration", function()
        local reg = Providers.new()
        reg:register(Fake.new({ id = "yandex" }))
        reg:register(Fake.new({ id = "litres" }))
        expect(reg:get("litres").id):to_be("litres")
        expect(reg:get("nope")):to_be_nil()
        local ids = {}
        for _, p in ipairs(reg:all()) do
            ids[#ids + 1] = p.id
        end
        expect(ids):to_equal({ "yandex", "litres" })
    end)

    it("connected filters signed out", function()
        local reg = Providers.new()
        reg:register(Fake.new({ id = "yandex", signed_in = false }))
        reg:register(Fake.new({ id = "litres" }))
        local ids = {}
        for _, p in ipairs(reg:connected()) do
            ids[#ids + 1] = p.id
        end
        expect(ids):to_equal({ "litres" })
    end)
end)
