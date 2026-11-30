local Radio = require("pereplet.platform.radio")

-- liblipclua as far as the radios go: one shared set of properties.
local function lipc(props)
    props = props or { ["com.lab126.cmd wirelessEnable"] = 1 }
    return {
        props = props,
        init = function()
            return {
                get_int_property = function(_, svc, prop)
                    return props[svc .. " " .. prop]
                end,
                set_int_property = function(_, svc, prop, v)
                    props[svc .. " " .. prop] = v
                end,
                close = function() end,
            }
        end,
    }
end

-- NetworkMgr: turning Wi-Fi off also turns off the Kindle's radios, as KOReader does on a Kindle.
local function net(l, on)
    local n = { on = on or false, calls = {} }
    function n:isWifiOn()
        return self.on
    end
    function n:toggleWifiOn(cb, long_press, interactive)
        self.calls[#self.calls + 1] = { "on", long_press, interactive }
        self.on = true
        if cb then
            cb()
        end
    end
    function n:toggleWifiOff(cb, interactive)
        self.calls[#self.calls + 1] = { "off", interactive }
        self.on = false
        if l then
            l.props["com.lab126.cmd wirelessEnable"] = 0
        end
        if cb then
            cb()
        end
    end
    return n
end

describe("Radio", function()
    it("airplane mode is the Kindle's radios switched off", function()
        local l = lipc()
        local r = Radio.new({ lipc = l, net = net(l) })
        expect(r:airplane()):to_be(false)
        r:set_airplane(true)
        expect(l.props["com.lab126.cmd wirelessEnable"]):to_be(0)
        expect(r:airplane()):to_be(true)
        r:set_airplane(false)
        expect(l.props["com.lab126.cmd wirelessEnable"]):to_be(1)
        expect(r:airplane()):to_be(false)
    end)

    it("Wi-Fi off leaves the radios on: only Wi-Fi is off, not airplane mode", function()
        local l = lipc()
        local n = net(l, true)
        local r = Radio.new({ lipc = l, net = n })
        expect(r:wifi()):to_be(true)
        local done = false
        r:set_wifi(false, function()
            done = true
        end)
        expect(done):to_be(true)
        expect(r:wifi()):to_be(false)
        expect(r:airplane()):to_be(false)
        expect(l.props["com.lab126.cmd wirelessEnable"]):to_be(1)
        expect(n.calls[1]):to_equal({ "off", true })
    end)

    it("Wi-Fi on in airplane mode: airplane mode goes first", function()
        local l = lipc({ ["com.lab126.cmd wirelessEnable"] = 0 })
        local n = net(l, false)
        local r = Radio.new({ lipc = l, net = n })
        expect(r:wifi()):to_be(false)
        r:set_wifi(true)
        expect(r:airplane()):to_be(false)
        expect(r:wifi()):to_be(true)
        expect(n.calls[1]):to_equal({ "on", nil, true })
    end)

    it("Wi-Fi seen on by KOReader is still off in airplane mode", function()
        local l = lipc({ ["com.lab126.cmd wirelessEnable"] = 0 })
        expect(Radio.new({ lipc = l, net = net(l, true) }):wifi()):to_be(false)
    end)

    it("Wi-Fi off in airplane mode does not end airplane mode", function()
        local l = lipc({ ["com.lab126.cmd wirelessEnable"] = 0 })
        local r = Radio.new({ lipc = l, net = net(l, true) })
        r:set_wifi(false)
        expect(r:airplane()):to_be(true)
    end)

    it(
        "airplane mode with Wi-Fi on: KOReader turns Wi-Fi off first, so it knows, then the radios go",
        function()
            local l = lipc()
            local n = net(l, true)
            local r = Radio.new({ lipc = l, net = n })
            local done = false
            r:set_airplane(true, function()
                done = true
            end)
            expect(n.calls[1]):to_equal({ "off", true })
            expect(l.props["com.lab126.cmd wirelessEnable"]):to_be(0)
            expect(r:airplane()):to_be(true)
            expect(r:wifi()):to_be(false)
            expect(done):to_be(true)
            -- Wi-Fi already off: nothing for KOReader to do.
            r:set_airplane(false)
            n.calls = {}
            r:set_airplane(true)
            expect(#n.calls):to_be(0)
            expect(r:airplane()):to_be(true)
        end
    )

    it("while KOReader turns Wi-Fi off, airplane mode is not shown on", function()
        local l = lipc()
        local n = net(l, true)
        local later
        n.toggleWifiOff = function(self, cb)
            self.on = false
            l.props["com.lab126.cmd wirelessEnable"] = 0
            later = cb
        end
        local r = Radio.new({ lipc = l, net = n })
        r:set_wifi(false)
        expect(r:airplane()):to_be(false)
        later()
        expect(r:airplane()):to_be(false)
        expect(l.props["com.lab126.cmd wirelessEnable"]):to_be(1)
    end)

    it("without lipc (not a Kindle) airplane mode is only remembered", function()
        local n = net(nil, true)
        local r = Radio.new({ lipc = false, net = n })
        expect(r:airplane()):to_be(false)
        r:set_airplane(true)
        expect(r:airplane()):to_be(true)
        expect(r:wifi()):to_be(false)
        r:set_airplane(false)
        expect(r:airplane()):to_be(false)
        -- Wi-Fi was turned off by KOReader on the way: it stays off until it is turned on.
        expect(r:wifi()):to_be(false)
    end)
end)
