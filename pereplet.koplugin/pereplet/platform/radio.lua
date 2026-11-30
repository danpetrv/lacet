-- Airplane mode and Wi-Fi for the shade. Airplane mode is the Kindle's own switch of all its
-- radios (com.lab126.cmd wirelessEnable, over lipc); Wi-Fi is KOReader's NetworkMgr. On a Kindle
-- KOReader turning Wi-Fi off flips that same switch too: it is flipped back, so what is off
-- afterwards is Wi-Fi alone. Without lipc (not a Kindle) airplane mode is only remembered.
local Radio = {}
Radio.__index = Radio

local SERVICE, PROP = "com.lab126.cmd", "wirelessEnable"

-- deps: lipc (the liblipclua module; false for none; by default required if there is one),
-- net (NetworkMgr by default).
function Radio.new(deps)
    deps = deps or {}
    local lipc = deps.lipc
    if lipc == nil then
        local ok, m = pcall(require, "liblipclua")
        lipc = ok and m or false
    end
    return setmetatable({
        lipc = lipc or nil,
        net = deps.net or require("ui/network/manager"),
        remembered = false,
    }, Radio)
end

-- fn(handle) over a fresh lipc handle; nil when there is no lipc or it fails.
local function with_lipc(self, fn)
    if not self.lipc then
        return nil
    end
    local h = self.lipc.init("com.github.pereplet.radio")
    if not h then
        return nil
    end
    local ok, res = pcall(fn, h)
    h:close()
    if ok then
        return res
    end
    return nil
end

function Radio:airplane()
    -- KOReader flips the switch while it turns Wi-Fi off; it is flipped back after.
    if self.wifi_going_off then
        return false
    end
    local v = with_lipc(self, function(h)
        return h:get_int_property(SERVICE, PROP)
    end)
    if v == nil then
        return self.remembered
    end
    return v == 0
end

local function switch(self, on)
    self.remembered = on and true or false
    with_lipc(self, function(h)
        h:set_int_property(SERVICE, PROP, on and 0 or 1)
        return true
    end)
end

-- With Wi-Fi on, KOReader turns it off first (so it knows the network is gone), then the radios
-- go. done() after.
function Radio:set_airplane(on, done)
    if on and self.net:isWifiOn() then
        self.net:toggleWifiOff(function()
            switch(self, true)
            if done then
                done()
            end
        end, true)
        return
    end
    switch(self, on)
    if done then
        done()
    end
end

function Radio:wifi()
    return self.net:isWifiOn() and not self:airplane() or false
end

-- done() after KOReader has done it (it may ask for a network first).
function Radio:set_wifi(on, done)
    if on then
        if self:airplane() then
            switch(self, false)
        end
        self.net:toggleWifiOn(done, nil, true)
        return
    end
    local was_airplane = self:airplane()
    self.wifi_going_off = not was_airplane
    self.net:toggleWifiOff(function()
        self.wifi_going_off = false
        if not was_airplane then
            switch(self, false)
        end
        if done then
            done()
        end
    end, true)
end

return Radio
