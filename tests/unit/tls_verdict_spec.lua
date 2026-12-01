local TlsVerdict = require("ui.tls_verdict")

-- get_once that answers from a script: each entry is { status, err }.
local function scripted(answers)
    local calls = 0
    return function()
        calls = calls + 1
        local a = answers[calls] or answers[#answers]
        return a[1], a[2]
    end, function()
        return calls
    end
end

local function sleeper()
    local slept = {}
    return function(s)
        slept[#slept + 1] = s
    end, slept
end

describe("TlsVerdict.fetch", function()
    it("retries a network error five times, waiting longer each time", function()
        local get, calls = scripted({ { nil, "Connection reset by peer" } })
        local sleep, slept = sleeper()
        local status, err = TlsVerdict.fetch(get, "https://x/", sleep)
        expect(status):to_be_nil()
        expect(err):to_be("Connection reset by peer")
        expect(calls()):to_be(5)
        expect(table.concat(slept, ",")):to_be("3,6,12,24")
    end)

    it("takes a certificate error as the answer at once", function()
        local get, calls = scripted({ { nil, "certificate verify failed" } })
        local sleep, slept = sleeper()
        local status, err = TlsVerdict.fetch(get, "https://x/", sleep)
        expect(status):to_be_nil()
        expect(err):to_be("certificate verify failed")
        expect(calls()):to_be(1)
        expect(#slept):to_be(0)
    end)

    it("stops at the first status", function()
        local get, calls = scripted({ { nil, "timeout" }, { nil, "timeout" }, { 200 } })
        local sleep = sleeper()
        expect((TlsVerdict.fetch(get, "https://x/", sleep))):to_be(200)
        expect(calls()):to_be(3)
    end)
end)

describe("TlsVerdict.refusal", function()
    it("a certificate error is a refusal", function()
        expect(TlsVerdict.refusal(nil, "certificate verify failed")):to_be("refused")
        expect(TlsVerdict.refusal(nil, "hostname does not match")):to_be("refused")
    end)

    it("a network error is unreachable, an answer is accepted", function()
        expect(TlsVerdict.refusal(nil, "Connection reset by peer")):to_be("unreachable")
        expect(TlsVerdict.refusal(200)):to_be("accepted")
    end)
end)
