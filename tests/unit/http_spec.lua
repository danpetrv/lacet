local Http = require("pereplet.infra.http")
local Err = require("pereplet.core.err")

-- A transport that answers from a table url -> { status, headers, body } and records calls.
local function transport(routes)
    local calls = {}
    local t = function(req)
        calls[#calls + 1] = req
        local r = routes[req.url]
        if r == nil then
            return nil, "connection refused"
        end
        if type(r) == "function" then
            return r(req)
        end
        return r[1], r[2] or {}, r[3] or ""
    end
    return t, calls
end

describe("Http", function()
    it("returns status, lower-cased headers and body", function()
        local t = transport({ ["https://a.test/x"] = { 200, { ["Content-Type"] = "text/plain" }, "hi" } })
        local res = assert(Http.new({ transport = t }):request({ url = "https://a.test/x" }))
        expect(res.status):to_be(200)
        expect(res.headers["content-type"]):to_be("text/plain")
        expect(res.body):to_be("hi")
    end)

    it("sends a user agent and the method", function()
        local t, calls = transport({ ["https://a.test/x"] = { 204 } })
        Http.new({ transport = t, user_agent = "Pereplet/0.1.0" })
            :request({ method = "POST", url = "https://a.test/x" })
        expect(calls[1].method):to_be("POST")
        expect(calls[1].headers["user-agent"]):to_be("Pereplet/0.1.0")
    end)

    it("rejects plain http", function()
        local t, calls = transport({})
        local res, err = Http.new({ transport = t }):request({ url = "http://a.test/x" })
        expect(res):to_be_nil()
        expect(err.kind):to_be("invalid")
        expect(#calls):to_be(0)
    end)

    it("allows http to 127.0.0.1 only when told to", function()
        local t = transport({ ["http://127.0.0.1:8080/m"] = { 200, {}, "{}" } })
        expect((Http.new({ transport = t }):request({ url = "http://127.0.0.1:8080/m" }))):to_be_nil()
        expect(
            Http.new({ transport = t, allow_local = true })
                :request({ url = "http://127.0.0.1:8080/m" }).status
        ):to_be(200)
        expect((Http.new({ transport = t, allow_local = true }):request({ url = "http://a.test/m" }))):to_be_nil()
    end)

    it("follows https redirect, absolute and relative", function()
        local t = transport({
            ["https://a.test/1"] = { 302, { Location = "https://b.test/2" } },
            ["https://b.test/2"] = { 301, { location = "/3" } },
            ["https://b.test/3"] = { 200, {}, "end" },
        })
        expect(Http.new({ transport = t }):request({ url = "https://a.test/1" }).body):to_be("end")
    end)

    it("turns POST into GET after 303", function()
        local t, calls = transport({
            ["https://a.test/1"] = { 303, { location = "https://a.test/2" } },
            ["https://a.test/2"] = { 200 },
        })
        Http.new({ transport = t }):request({ method = "POST", url = "https://a.test/1", body = "x" })
        expect(calls[2].method):to_be("GET")
        expect(calls[2].body):to_be_nil()
    end)

    it("refuses redirect to http", function()
        local t = transport({ ["https://a.test/1"] = { 302, { location = "http://a.test/2" } } })
        local res, err = Http.new({ transport = t }):request({ url = "https://a.test/1" })
        expect(res):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)

    it("redirect limit", function()
        local routes = {}
        for i = 1, 10 do
            routes["https://a.test/" .. i] = { 302, { location = "https://a.test/" .. (i + 1) } }
        end
        local res, err = Http.new({ transport = transport(routes) }):request({ url = "https://a.test/1" })
        expect(res):to_be_nil()
        expect(err.kind):to_be("server")
        expect(err.detail:find("redirect") ~= nil):to_be(true)
    end)

    it("body over limit", function()
        local t, calls = transport({ ["https://a.test/big"] = { 200, {}, string.rep("x", 2000) } })
        local res, err = Http.new({ transport = t }):request({ url = "https://a.test/big", max_bytes = 1000 })
        expect(res):to_be_nil()
        expect(err.kind):to_be("server")
        expect(err.detail):to_be("too large")
        expect(calls[1].max_bytes):to_be(1000)
    end)

    it("a transport that stopped reading at the limit says so", function()
        local t = transport({
            ["https://a.test/big"] = function()
                return nil, "too large"
            end,
        })
        local _, err = Http.new({ transport = t }):request({ url = "https://a.test/big" })
        expect(err.kind):to_be("server")
        expect(err.detail):to_be("too large")
    end)

    it("transport failure is network err", function()
        local t = transport({})
        local res, err = Http.new({ transport = t }):request({ url = "https://down.test/" })
        expect(res):to_be_nil()
        expect(Err.is(err)):to_be(true)
        expect(err.kind):to_be("network")
        expect(err.detail):to_be("connection refused")
    end)

    it("a 500 is an answer, not an error of the transport", function()
        local t = transport({ ["https://a.test/x"] = { 500, {}, "oops" } })
        expect(Http.new({ transport = t }):request({ url = "https://a.test/x" }).status):to_be(500)
    end)

    it("passes the timeouts on", function()
        local t, calls = transport({ ["https://a.test/x"] = { 200 } })
        Http.new({ transport = t, timeout = { block = 3, total = 9 } }):request({ url = "https://a.test/x" })
        expect(calls[1].timeout):to_equal({ block = 3, total = 9 })
    end)

    it("with a host list, goes only to those hosts, redirects included", function()
        local t = transport({
            ["https://github.com/r/latest/download/m.json"] = {
                302,
                { location = "https://objects.githubusercontent.com/x" },
            },
            ["https://objects.githubusercontent.com/x"] = { 200, {}, "ok" },
            ["https://github.com/r/evil"] = { 302, { location = "https://evil.example/x" } },
        })
        local http = Http.new({ transport = t, hosts = { "github.com", "*.githubusercontent.com" } })
        expect(http:request({ url = "https://github.com/r/latest/download/m.json" }).body):to_be("ok")
        local res, err = http:request({ url = "https://github.com/r/evil" })
        expect(res):to_be_nil()
        expect(err.kind):to_be("invalid")
        local res2 = http:request({ url = "https://evil.example/x" })
        expect(res2):to_be_nil()
    end)

    it("a host pattern does not match look-alikes", function()
        local t = transport({
            ["https://notgithub.com/"] = { 200 },
            ["https://github.com.evil.example/"] = { 200 },
        })
        local http = Http.new({ transport = t, hosts = { "github.com", "*.githubusercontent.com" } })
        expect((http:request({ url = "https://notgithub.com/" }))):to_be_nil()
        expect((http:request({ url = "https://github.com.evil.example/" }))):to_be_nil()
    end)

    it("a redirect to another host drops the headers that carry credentials", function()
        local t, calls = transport({
            ["https://api.test/1"] = { 302, { location = "https://api.test/2" } },
            ["https://api.test/2"] = { 302, { location = "https://cdn.test/3" } },
            ["https://cdn.test/3"] = { 200 },
        })
        Http.new({ transport = t }):request({
            url = "https://api.test/1",
            headers = {
                ["Auth-Token"] = "secret",
                Authorization = "OAuth x",
                Cookie = "SID=1",
                ["Session-Id"] = "s",
                Accept = "*/*",
            },
        })
        expect(calls[2].headers["auth-token"]):to_be("secret")
        expect(calls[3].headers["auth-token"]):to_be_nil()
        expect(calls[3].headers["authorization"]):to_be_nil()
        expect(calls[3].headers["cookie"]):to_be_nil()
        expect(calls[3].headers["session-id"]):to_be_nil()
        expect(calls[3].headers["accept"]):to_be("*/*")
    end)
end)
