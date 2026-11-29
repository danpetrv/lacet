local HttpKo = require("pereplet.infra.http_ko")

describe("HttpKo.sink_with_limit", function()
    it("keeps chunks up to the limit", function()
        local chunks = {}
        local sink = HttpKo.sink_with_limit(chunks, 10)
        expect(sink("hello")):to_be(1)
        expect(sink("world")):to_be(1)
        expect(table.concat(chunks)):to_be("helloworld")
    end)

    it("stops reading past the limit", function()
        local chunks = {}
        local sink = HttpKo.sink_with_limit(chunks, 10)
        sink("hello")
        local ok, err = sink("world!")
        expect(ok):to_be_nil()
        expect(err):to_be("too large")
        expect(table.concat(chunks)):to_be("hello")
    end)

    it("passes the end of the stream through", function()
        local sink = HttpKo.sink_with_limit({}, 10)
        expect(sink(nil)):to_be(1)
    end)
end)

describe("HttpKo.limited_receive", function()
    -- A socket that sends the same line forever, like a server with an endless header.
    local function endless()
        return {
            receive = function()
                return string.rep("x", 1000)
            end,
        }
    end

    it("passes data through below the limit", function()
        local receive = HttpKo.limited_receive(endless(), 5000)
        expect(#receive()):to_be(1000)
    end)

    it("stops a connection that sends more than the limit, headers included", function()
        local receive = HttpKo.limited_receive(endless(), 5000)
        local last, err
        for _ = 1, 10 do
            last, err = receive()
            if not last then
                break
            end
        end
        expect(last):to_be_nil()
        expect(err):to_be("too large")
    end)

    it("counts partial data of a failed read too", function()
        local sock = {
            receive = function()
                return nil, "timeout", string.rep("y", 3000)
            end,
        }
        local receive = HttpKo.limited_receive(sock, 5000)
        receive()
        local data, err = receive()
        expect(data):to_be_nil()
        expect(err):to_be("too large")
    end)
end)
