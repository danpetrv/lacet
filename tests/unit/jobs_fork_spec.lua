local JobsFork = require("pereplet.infra.jobs_fork")
local Store = require("pereplet.infra.store")
local Json = require("pereplet.core.json")
local Err = require("pereplet.core.err")
local tmp = require("support.tmp")
local codec = require("support.json")

-- "Fork" that runs the child function right here, and lets the test decide when it has exited.
local function fake_spawn(opts)
    opts = opts or {}
    local s = { exited = {}, killed = {}, next_pid = 100 }
    s.deps = {
        spawn = function(fn)
            s.next_pid = s.next_pid + 1
            if not opts.child_never_writes then
                fn()
            end
            return s.next_pid
        end,
        is_done = function(pid)
            return s.exited[pid] == true
        end,
        kill = function(pid)
            s.killed[#s.killed + 1] = pid
            s.exited[pid] = true
        end,
    }
    return s
end

local function store()
    return Store.new({ root = tmp.dir(), fs = tmp.fs(), json = Json.new(codec) })
end

describe("JobsFork", function()
    it("returns the child's result once the child has exited", function()
        local s = fake_spawn()
        local r = JobsFork.new({
            store = store(),
            spawn = s.deps.spawn,
            is_done = s.deps.is_done,
            kill = s.deps.kill,
        })
        local h = r:start({
            id = 1,
            args = { x = 2 },
            fn = function(a)
                return { y = a.x * 10 }
            end,
        })
        expect((r:poll(h))):to_be("running")
        s.exited[h.pid] = true
        local state, res, err = r:poll(h)
        expect(state):to_be("done")
        expect(res):to_equal({ y = 20 })
        expect(err):to_be_nil()
    end)

    it("brings an error value back across the process boundary", function()
        local s = fake_spawn()
        local r = JobsFork.new({
            store = store(),
            spawn = s.deps.spawn,
            is_done = s.deps.is_done,
            kill = s.deps.kill,
        })
        local h = r:start({
            id = 2,
            fn = function()
                return nil, Err.new("auth", "expired")
            end,
        })
        s.exited[h.pid] = true
        local _, res, err = r:poll(h)
        expect(res):to_be_nil()
        expect(Err.is(err)):to_be(true)
        expect(err.kind):to_be("auth")
        expect(err.detail):to_be("expired")
    end)

    it("missing result file is io error", function()
        local s = fake_spawn({ child_never_writes = true })
        local r = JobsFork.new({
            store = store(),
            spawn = s.deps.spawn,
            is_done = s.deps.is_done,
            kill = s.deps.kill,
        })
        local h = r:start({ id = 3, fn = function() end })
        s.exited[h.pid] = true
        local state, res, err = r:poll(h)
        expect(state):to_be("done")
        expect(res):to_be_nil()
        expect(err.kind):to_be("io")
    end)

    it("fork timeout kills and continues: kill reaches the process", function()
        local s = fake_spawn({ child_never_writes = true })
        local r = JobsFork.new({
            store = store(),
            spawn = s.deps.spawn,
            is_done = s.deps.is_done,
            kill = s.deps.kill,
        })
        local h = r:start({ id = 4, fn = function() end })
        r:kill(h)
        expect(s.killed):to_equal({ h.pid })
    end)

    it("reports progress the child wrote", function()
        local s = fake_spawn()
        local r = JobsFork.new({
            store = store(),
            spawn = s.deps.spawn,
            is_done = s.deps.is_done,
            kill = s.deps.kill,
        })
        local h = r:start({
            id = 5,
            fn = function(_, report)
                report(55)
                return {}
            end,
        })
        local state, progress = r:poll(h)
        expect(state):to_be("running")
        expect(progress):to_be(55)
    end)

    it("does not leave result files behind", function()
        local s = fake_spawn()
        local st = store()
        local r =
            JobsFork.new({ store = st, spawn = s.deps.spawn, is_done = s.deps.is_done, kill = s.deps.kill })
        local h = r:start({
            id = 6,
            fn = function()
                return { ok = true }
            end,
        })
        s.exited[h.pid] = true
        r:poll(h)
        expect((st:read("jobs/6.result"))):to_be_nil()
    end)

    it("a fork that failed is an error at once, and nothing is ever killed", function()
        local killed = {}
        local r = JobsFork.new({
            store = store(),
            spawn = function()
                return false
            end,
            is_done = function()
                error("must not wait on a process that does not exist")
            end,
            kill = function(pid)
                killed[#killed + 1] = pid
            end,
        })
        local h = r:start({ id = 7, fn = function() end })
        local state, res, err = r:poll(h)
        expect(state):to_be("done")
        expect(res):to_be_nil()
        expect(err.kind):to_be("io")
        expect(err.detail):to_be("fork failed")
        r:kill(h)
        expect(killed):to_equal({})
    end)
end)
