local Events = require("pereplet.core.events")
local Shortcut = require("pereplet.platform.shortcut")
local tmp = require("support.tmp")

-- Settings as KOReader keeps them, in memory.
local function settings()
    local s = { data = {} }
    function s:readSetting(k)
        return self.data[k]
    end
    function s:saveSetting(k, v)
        self.data[k] = v
    end
    return s
end

local function make(opts)
    opts = opts or {}
    local from, documents = tmp.dir(), tmp.dir()
    tmp.write(from .. "/pereplet.sh", "# Name: Ляссе")
    tmp.write(from .. "/pereplet-books.sh", "# Name: Книги")
    if opts.shortcut ~= false then
        tmp.write(documents .. "/pereplet.sh", "# Name: Переплёт")
    end
    local s = settings()
    local shortcut = Shortcut.new({ from = from, documents = documents, fs = tmp.fs(), settings = s })
    return shortcut, documents, s
end

describe("The shortcut among the books", function()
    it("is «Ляссе» unless chosen otherwise", function()
        local shortcut, documents = make()
        expect(shortcut:variant()):to_be("lacet")
        assert(shortcut:apply())
        expect(tmp.read(documents .. "/pereplet.sh")):to_be("# Name: Ляссе")
    end)

    it("«Книги» chosen: kept, and the shortcut becomes it at once", function()
        local shortcut, documents, s = make()
        assert(shortcut:set("books"))
        expect(s.data.pereplet_shortcut):to_be("books")
        expect(shortcut:variant()):to_be("books")
        expect(tmp.read(documents .. "/pereplet.sh")):to_be("# Name: Книги")
        assert(shortcut:set("lacet"))
        expect(tmp.read(documents .. "/pereplet.sh")):to_be("# Name: Ляссе")
    end)

    it("a shortcut the person removed is not made again", function()
        local shortcut, documents = make({ shortcut = false })
        assert(shortcut:set("books"))
        expect(tmp.read(documents .. "/pereplet.sh")):to_be_nil()
    end)

    it("an unknown choice is «Ляссе»", function()
        local shortcut, _, s = make()
        s.data.pereplet_shortcut = "something"
        expect(shortcut:variant()):to_be("lacet")
        expect(shortcut:set("nope")):to_be_nil()
    end)

    it("put in place once the version proves it works", function()
        local shortcut, documents, s = make()
        s.data.pereplet_shortcut = "books"
        local events = Events.new()
        shortcut:attach(events)
        events:emit("started")
        expect(tmp.read(documents .. "/pereplet.sh")):to_be("# Name: Переплёт")
        events:emit("healthy")
        expect(tmp.read(documents .. "/pereplet.sh")):to_be("# Name: Книги")
    end)
end)
