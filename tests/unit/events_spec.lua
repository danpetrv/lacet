local Events = require("pereplet.core.events")

describe("Events", function()
    it("calls handlers in the order they subscribed, with the arguments", function()
        local bus, got = Events.new(), {}
        bus:on("x", function(a, b)
            got[#got + 1] = "first " .. a .. b
        end)
        bus:on("x", function(a)
            got[#got + 1] = "second " .. a
        end)
        bus:emit("x", "1", "2")
        expect(got):to_equal({ "first 12", "second 1" })
    end)

    it("does not call handlers of other events", function()
        local bus, called = Events.new(), false
        bus:on("y", function()
            called = true
        end)
        bus:emit("x")
        expect(called):to_be(false)
    end)

    it("stops calling a handler after off", function()
        local bus, n = Events.new(), 0
        local token = bus:on("x", function()
            n = n + 1
        end)
        bus:emit("x")
        bus:off(token)
        bus:emit("x")
        expect(n):to_be(1)
    end)

    it("handler error does not stop others", function()
        local bus, reached, reported = Events.new(), false, nil
        bus.on_error = function(err, name)
            reported = name .. ": " .. tostring(err)
        end
        bus:on("x", function()
            error("broken")
        end)
        bus:on("x", function()
            reached = true
        end)
        bus:emit("x")
        expect(reached):to_be(true)
        expect(reported:find("x: .*broken") ~= nil):to_be(true)
    end)

    it("off inside emit is safe", function()
        local bus, calls = Events.new(), {}
        local t1
        t1 = bus:on("x", function()
            calls[#calls + 1] = 1
            bus:off(t1)
        end)
        bus:on("x", function()
            calls[#calls + 1] = 2
        end)
        bus:emit("x")
        bus:emit("x")
        expect(calls):to_equal({ 1, 2, 2 })
    end)

    it("a handler subscribed during emit waits for the next emit", function()
        local bus, calls = Events.new(), {}
        bus:on("x", function()
            calls[#calls + 1] = "a"
            if #calls == 1 then
                bus:on("x", function()
                    calls[#calls + 1] = "late"
                end)
            end
        end)
        bus:emit("x")
        bus:emit("x")
        expect(calls):to_equal({ "a", "a", "late" })
    end)
end)
