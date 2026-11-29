local App = require("pereplet.app.app")
local Clock = require("support.clock")

local function make()
    local clock = Clock.new()
    return App.new({ scheduler = clock, clock = clock, version = "0.1.0" }), clock
end

describe("App", function()
    it("app events on lifecycle", function()
        local app = make()
        local seen = {}
        for _, name in ipairs({ "suspend", "resume", "network", "flush", "exit" }) do
            app.events:on(name, function(...)
                seen[#seen + 1] = { name, ... }
            end)
        end
        app:start()
        app:on_suspend()
        app:on_resume()
        app:on_network()
        app:on_flush()
        app:on_exit(true)
        expect(seen):to_equal({ { "suspend" }, { "resume" }, { "network" }, { "flush" }, { "exit", true } })
    end)

    it("healthy published once", function()
        local app = make()
        local n = 0
        app.events:on("healthy", function()
            n = n + 1
        end)
        app:healthy()
        app:healthy()
        expect(n):to_be(1)
    end)

    it("starts once even if KOReader creates the plugin again", function()
        local app = make()
        local n = 0
        app.events:on("started", function()
            n = n + 1
        end)
        app:start()
        app:start()
        expect(n):to_be(1)
    end)

    it("has an event bus and an empty provider registry of its own", function()
        local a, b = make(), make()
        expect(a.events ~= b.events):to_be(true)
        expect(#a.providers:all()):to_be(0)
        expect(a.version):to_be("0.1.0")
    end)

    it("keeps one instance for the module", function()
        local app = make()
        App.set_instance(app)
        expect(App.instance()):to_be(app)
        App.set_instance(nil)
        expect(App.instance()):to_be_nil()
    end)

    it("tells the job queue when the device sleeps and wakes", function()
        local clock = Clock.new()
        local calls = {}
        local jobs = {
            suspend = function()
                calls[#calls + 1] = "suspend"
            end,
            resume = function()
                calls[#calls + 1] = "resume"
            end,
        }
        local app = App.new({ scheduler = clock, clock = clock, jobs = jobs, version = "0.1.0" })
        app:on_suspend()
        app:on_resume()
        expect(calls):to_equal({ "suspend", "resume" })
    end)
end)
