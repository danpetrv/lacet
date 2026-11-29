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
