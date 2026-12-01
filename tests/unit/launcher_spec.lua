local Launcher = require("pereplet.platform.launcher")
local tmp = require("support.tmp")

local function setup()
    local from, to = tmp.dir(), tmp.dir()
    for _, f in ipairs({ "run.sh", "apply-update.sh", "seed.lua" }) do
        tmp.write(from .. "/" .. f, "new " .. f)
    end
    return from, to
end

describe("Launcher.install", function()
    it("copies only the files that changed, in the given order", function()
        local from, to = setup()
        tmp.write(to .. "/run.sh", "new run.sh")
        local copied = assert(Launcher.install({
            from = from,
            to = to,
            files = { "seed.lua", "run.sh", "apply-update.sh" },
            fs = tmp.fs(),
        }))
        expect(copied):to_equal({ "seed.lua", "apply-update.sh" })
        expect(tmp.read(to .. "/apply-update.sh")):to_be("new apply-update.sh")
    end)

    it("the KUAL menu (the app's name in it) goes with an update, run.sh last", function()
        local files = Launcher.FILES
        local at = {}
        for i, f in ipairs(files) do
            at[f] = i
        end
        expect(at["menu.json"] ~= nil and at["config.xml"] ~= nil):to_be(true)
        expect(files[#files]):to_be("run.sh")
    end)

    it("a file can come from another one the plugin carries (the shortcut chosen)", function()
        local from, to = setup()
        tmp.write(from .. "/pereplet-books.sh", "books")
        tmp.write(to .. "/pereplet.sh", "lacet")
        local copied = assert(Launcher.install({
            from = from,
            to = to,
            files = { "pereplet.sh" },
            sources = { ["pereplet.sh"] = "pereplet-books.sh" },
            fs = tmp.fs(),
        }))
        expect(copied):to_equal({ "pereplet.sh" })
        expect(tmp.read(to .. "/pereplet.sh")):to_be("books")
    end)

    it("does nothing when all is current", function()
        local from, to = setup()
        Launcher.install({ from = from, to = to, files = { "run.sh" }, fs = tmp.fs() })
        expect(Launcher.install({ from = from, to = to, files = { "run.sh" }, fs = tmp.fs() })):to_equal({})
    end)

    it("an error stops the copying and says which file", function()
        local from, to = setup()
        local fs = tmp.fs()
        local write = fs.write
        fs.write = function(self, path, data)
            if path:find("apply%-update") then
                return nil, "read-only"
            end
            return write(self, path, data)
        end
        local copied, err = Launcher.install({
            from = from,
            to = to,
            files = { "run.sh", "apply-update.sh", "seed.lua" },
            fs = fs,
        })
        expect(copied):to_be_nil()
        expect(err.kind):to_be("io")
        expect(err.detail:find("apply-update.sh", 1, true) ~= nil):to_be(true)
        expect(tmp.read(to .. "/seed.lua")):to_be_nil()
    end)

    it("skips files the plugin does not carry", function()
        local from, to = setup()
        expect(Launcher.install({ from = from, to = to, files = { "nope.sh", "run.sh" }, fs = tmp.fs() })):to_equal({
            "run.sh",
        })
    end)
end)

describe("Launcher.attach", function()
    local Events = require("pereplet.core.events")

    it("waits until the version proves it works before touching the start-up files", function()
        local from, to = setup()
        local events = Events.new()
        Launcher.attach(events, { from = from, to = to, files = { "run.sh" }, fs = tmp.fs() })
        expect(tmp.read(to .. "/run.sh")):to_be_nil()
        events:emit("started")
        expect(tmp.read(to .. "/run.sh")):to_be_nil()
        events:emit("healthy")
        expect(tmp.read(to .. "/run.sh")):to_be("new run.sh")
    end)

    it("reports a failure instead of raising it", function()
        local from, to = setup()
        local fs = tmp.fs()
        fs.write = function()
            return nil, "read-only"
        end
        local events, logged = Events.new(), nil
        Launcher.attach(events, {
            from = from,
            to = to,
            files = { "run.sh" },
            fs = fs,
            log = function(msg)
                logged = msg
            end,
        })
        events:emit("healthy")
        expect(logged:find("run.sh", 1, true) ~= nil):to_be(true)
    end)
end)

describe("Launcher.install only_existing", function()
    it("refreshes a file that is there and never creates one the user removed", function()
        local from, to = setup()
        tmp.write(from .. "/pereplet.sh", "new shortcut")
        local opts = { from = from, to = to, files = { "pereplet.sh" }, fs = tmp.fs(), only_existing = true }
        local first = Launcher.install(opts)
        expect(first):to_equal({})
        expect(tmp.read(to .. "/pereplet.sh")):to_be_nil()
        tmp.write(to .. "/pereplet.sh", "old shortcut")
        local second = Launcher.install(opts)
        expect(second):to_equal({ "pereplet.sh" })
        expect(tmp.read(to .. "/pereplet.sh")):to_be("new shortcut")
    end)
end)
