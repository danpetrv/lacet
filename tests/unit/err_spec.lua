local Err = require("pereplet.core.err")

describe("Err", function()
    it("carries a kind and a detail", function()
        local e = Err.new("network", "timeout")
        expect(e.kind):to_be("network")
        expect(e.detail):to_be("timeout")
        expect(Err.is(e)):to_be(true)
    end)

    it("knows its own values from anything else", function()
        expect(Err.is({ kind = "network" })):to_be(false)
        expect(Err.is(nil)):to_be(false)
        expect(Err.is("network")):to_be(false)
    end)

    it("refuses a kind it does not know, as that is a programming error", function()
        expect(function()
            Err.new("oops")
        end):to_fail("unknown error kind")
    end)

    it("lists every kind the app reacts to", function()
        for _, k in ipairs({
            "auth",
            "denied",
            "network",
            "not_found",
            "server",
            "rate_limit",
            "invalid",
            "io",
        }) do
            expect(Err.new(k).kind):to_be(k)
        end
    end)

    it("reads well in logs", function()
        expect(tostring(Err.new("io", "disk full"))):to_be("io: disk full")
        expect(tostring(Err.new("auth"))):to_be("auth")
    end)
end)
