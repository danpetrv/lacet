local Credentials = require("lacet.infra.credentials")
local Store = require("lacet.infra.store")
local Json = require("lacet.core.json")
local tmp = require("support.tmp")
local codec = require("support.json")

local function make()
    local root = tmp.dir()
    local store = Store.new({ root = root, fs = tmp.fs(), json = Json.new(codec) })
    return Credentials.new({ store = store }), root, store
end

describe("Credentials", function()
    it("keeps what was set, in a file of its service", function()
        local c, root = make()
        expect(c:get("yandex")):to_be_nil()
        c:set("yandex", { access = "a1", refresh = "r1" })
        expect(c:get("yandex")):to_equal({ access = "a1", refresh = "r1" })
        expect(tmp.read(root .. "/accounts/yandex.json") ~= nil):to_be(true)
        expect(tmp.read(root .. "/accounts.json")):to_be_nil()
    end)

    it("another instance over the same files sees it (a job writes, the app reads)", function()
        local c, _, store = make()
        c:set("yandex", { access = "a1" })
        local other = Credentials.new({ store = store })
        other:set("yandex", { access = "a2" })
        expect(c:get("yandex")):to_equal({ access = "a2" })
    end)

    it("clear forgets one source", function()
        local c = make()
        c:set("yandex", { access = "a1" })
        c:clear("yandex")
        expect(c:get("yandex")):to_be_nil()
    end)

    it("sources do not get in each other's way", function()
        local c = make()
        c:set("yandex", { access = "a1" })
        c:set("litres", { sid = "s1" })
        c:clear("yandex")
        expect(c:get("litres")):to_equal({ sid = "s1" })
        c:set("yandex", { access = "a3" })
        expect(c:get("litres")):to_equal({ sid = "s1" })
        expect(c:get("yandex")):to_equal({ access = "a3" })
    end)

    it("a damaged file means nobody is signed in, not a crash", function()
        local c, root = make()
        c:set("yandex", { access = "a1" })
        tmp.write(root .. "/accounts/yandex.json", "{not json")
        expect(c:get("yandex")):to_be_nil()
        expect(c:get("litres")):to_be_nil()
        c:set("litres", { sid = "s1" })
        expect(c:get("litres")):to_equal({ sid = "s1" })
    end)

    it("a file that holds something else than a table is damaged too", function()
        local c, root = make()
        os.execute("mkdir -p '" .. root .. "/accounts'")
        tmp.write(root .. "/accounts/yandex.json", '"oops"')
        expect(c:get("yandex")):to_be_nil()
    end)

    -- Two jobs at once (Yandex renews its token while LitRes signs in again): both stay.
    it("two services written at once: neither is lost", function()
        local c1, root, store = make()
        local c2 =
            Credentials.new({ store = Store.new({ root = root, fs = tmp.fs(), json = Json.new(codec) }) })
        local done = false
        local function meanwhile()
            if not done then
                done = true
                c2:set("litres", { sid = "s1" })
            end
        end
        local read, write = store.read, store.write
        store.read = function(self, rel)
            local v = read(self, rel)
            meanwhile()
            return v
        end
        store.write = function(self, rel, v)
            meanwhile()
            return write(self, rel, v)
        end
        c1:set("yandex", { access = "a1" })
        expect(c2:get("litres")):to_equal({ sid = "s1" })
        expect(c2:get("yandex")):to_equal({ access = "a1" })
    end)
end)

describe("Credentials from before 0.10.0", function()
    local OLD = '{"yandex":{"access":"a1","refresh":"r1"},"litres":{"sid":"s1","login":"me"}}'

    it("the old file is read until it is moved over, then it goes", function()
        local c, root = make()
        tmp.write(root .. "/accounts.json", OLD)
        expect(c:get("yandex")):to_equal({ access = "a1", refresh = "r1" })
        expect(c:get("litres")):to_equal({ sid = "s1", login = "me" })
        assert(c:finish_migration())
        expect(tmp.read(root .. "/accounts.json")):to_be_nil()
        expect(c:get("yandex")):to_equal({ access = "a1", refresh = "r1" })
        expect(c:get("litres")):to_equal({ sid = "s1", login = "me" })
    end)

    it("a newer value wins over the old file; the old file stays as it was until the move", function()
        local c, root = make()
        tmp.write(root .. "/accounts.json", OLD)
        c:set("yandex", { access = "a2", refresh = "r2" })
        expect(c:get("yandex")):to_equal({ access = "a2", refresh = "r2" })
        -- a rollback to 0.9.x before this version was confirmed finds its file whole
        expect(tmp.read(root .. "/accounts.json")):to_be(OLD)
        assert(c:finish_migration())
        expect(c:get("yandex")):to_equal({ access = "a2", refresh = "r2" })
    end)

    it("signing out is not undone by the old file", function()
        local c, root = make()
        tmp.write(root .. "/accounts.json", OLD)
        c:clear("yandex")
        expect(c:get("yandex")):to_be_nil()
        assert(c:finish_migration())
        expect(c:get("yandex")):to_be_nil()
        expect(c:get("litres")):to_equal({ sid = "s1", login = "me" })
    end)

    it("a move cut short is finished next time", function()
        local c, root, store = make()
        tmp.write(root .. "/accounts.json", OLD)
        local write, n = store.write, 0
        store.write = function(self, rel, v)
            n = n + 1
            if n == 2 then
                return nil, "power cut"
            end
            return write(self, rel, v)
        end
        expect(c:finish_migration()):to_be_nil()
        expect(tmp.read(root .. "/accounts.json")):to_be(OLD)
        store.write = write
        assert(c:finish_migration())
        expect(tmp.read(root .. "/accounts.json")):to_be_nil()
        expect(c:get("yandex")):to_equal({ access = "a1", refresh = "r1" })
        expect(c:get("litres")):to_equal({ sid = "s1", login = "me" })
    end)
end)
