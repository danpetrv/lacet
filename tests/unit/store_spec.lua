local Store = require("lacet.infra.store")
local Json = require("lacet.core.json")
local Err = require("lacet.core.err")
local tmp = require("support.tmp")
local codec = require("support.json")

local function make(fs)
    return Store.new({ root = tmp.dir(), fs = fs or tmp.fs(), json = Json.new(codec) })
end

describe("Store", function()
    it("write then read", function()
        local s = make()
        expect(s:write("a.json", { title = "Задача трех тел", n = 3, list = { 1, 2 } })):to_be(
            true
        )
        expect(s:read("a.json")):to_equal({ title = "Задача трех тел", n = 3, list = { 1, 2 } })
    end)

    it("missing is not found", function()
        local v, err = make():read("nope.json")
        expect(v):to_be_nil()
        expect(err.kind):to_be("not_found")
    end)

    it("corrupt is invalid", function()
        local s = make()
        tmp.write(s:path("bad.json"), "{not json")
        local v, err = s:read("bad.json")
        expect(v):to_be_nil()
        expect(Err.is(err)):to_be(true)
        expect(err.kind):to_be("invalid")
    end)

    it("nested dirs created", function()
        local s = make()
        expect(s:write("books/litres/24427853/state.json", { whole = true })):to_be(true)
        expect(s:read("books/litres/24427853/state.json").whole):to_be(true)
    end)

    it("write is atomic: a failed rename leaves the old file whole", function()
        local fs = tmp.fs()
        local s = make(fs)
        s:write("a.json", { v = 1 })
        local rename = fs.rename
        fs.rename = function()
            return nil, "no space left"
        end
        local ok, err = s:write("a.json", { v = 2 })
        fs.rename = rename
        expect(ok):to_be_nil()
        expect(err.kind):to_be("io")
        expect(s:read("a.json")):to_equal({ v = 1 })
        expect(tmp.read(s:path("a.json.tmp"))):to_be_nil()
    end)

    it("remove deletes, and removing a missing file is fine", function()
        local s = make()
        s:write("a.json", { v = 1 })
        expect(s:remove("a.json")):to_be(true)
        expect((s:read("a.json"))):to_be_nil()
        expect(s:remove("a.json")):to_be(true)
    end)

    it("refuses paths that climb out of its root", function()
        local s = make()
        local ok, err = s:write("../x.json", { v = 1 })
        expect(ok):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)

    it("an unencodable value is an error, not a crash", function()
        local s = make()
        local ok, err = s:write("f.json", { f = function() end })
        expect(ok):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)

    it("each write has a temporary file of its own (the app and a job may write one file at once)", function()
        local fs = tmp.fs()
        local names = {}
        local write = fs.write
        fs.write = function(self, path, data)
            names[#names + 1] = path
            return write(self, path, data)
        end
        local s = make(fs)
        s:write("accounts.json", { a = 1 })
        s:write("accounts.json", { a = 2 })
        expect(#names):to_be(2)
        expect(names[1] ~= names[2]):to_be(true)
        expect(names[1]:find(s:path("accounts.json") .. ".tmp", 1, true) == 1):to_be(true)
        expect(s:read("accounts.json")):to_equal({ a = 2 })
    end)

    it("tells whether a file is there, without reading it", function()
        local store = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = Json.new(codec) })
        expect(store:exists("a/b.json")):to_be(false)
        store:write("a/b.json", { x = 1 })
        expect(store:exists("a/b.json")):to_be(true)
        expect(store:exists("../x")):to_be(false)
    end)
end)
