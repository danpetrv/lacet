local Jobs = require("pereplet.infra.jobs")
local JobsSync = require("pereplet.infra.jobs_sync")
local Err = require("pereplet.core.err")
local Clock = require("support.clock")

-- A runner whose jobs finish only when the test says so.
local function held_runner()
    local r = { started = {}, killed = {} }
    function r:start(job)
        local h = { job = job }
        self.started[#self.started + 1] = job.name
        return h
    end
    function r:poll(h)
        if h.finish then
            return "done", h.finish.result, h.finish.err
        end
        return "running", h.progress
    end
    function r:kill(h)
        self.killed[#self.killed + 1] = h.job.name
    end
    function r:finish(name, result, err)
        for _, h in ipairs(self.handles or {}) do
            if h.job.name == name then
                h.finish = { result = result, err = err }
            end
        end
    end
    local start = r.start
    function r:start(job)
        local h = start(self, job)
        self.handles = self.handles or {}
        self.handles[#self.handles + 1] = h
        return h
    end
    return r
end

describe("Jobs", function()
    local clock
    before_each(function()
        clock = Clock.new()
    end)

    it("runs and calls done on next tick", function()
        local jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock })
        local got
        jobs:submit({
            name = "sum",
            args = { 2, 3 },
            fn = function(a)
                return { sum = a[1] + a[2] }
            end,
            on_done = function(res, err)
                got = { res = res, err = err }
            end,
        })
        expect(got):to_be_nil()
        clock:advance(1)
        expect(got.res):to_equal({ sum = 5 })
        expect(got.err):to_be_nil()
        expect(jobs:running()):to_be(0)
    end)

    it("error value reaches on done", function()
        local jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock })
        local got
        jobs:submit({
            name = "fail",
            fn = function()
                return nil, Err.new("network", "offline")
            end,
            on_done = function(res, err)
                got = { res = res, err = err }
            end,
        })
        clock:advance(1)
        expect(got.res):to_be_nil()
        expect(got.err.kind):to_be("network")
    end)

    it("a job that throws is reported as an error, not a crash", function()
        local jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock })
        local got
        jobs:submit({
            name = "throw",
            fn = function()
                error("bug")
            end,
            on_done = function(_, err)
                got = err
            end,
        })
        clock:advance(1)
        expect(Err.is(got)):to_be(true)
        expect(tostring(got):find("bug") ~= nil):to_be(true)
    end)

    it("max parallel queues rest", function()
        local r = held_runner()
        local jobs = Jobs.new({ runner = r, scheduler = clock, clock = clock, max_parallel = 2 })
        local done = {}
        for _, n in ipairs({ "a", "b", "c" }) do
            jobs:submit({
                name = n,
                fn = function() end,
                on_done = function()
                    done[#done + 1] = n
                end,
            })
        end
        clock:advance(1)
        expect(r.started):to_equal({ "a", "b" })
        r:finish("a", {})
        clock:advance(1)
        expect(done):to_equal({ "a" })
        expect(r.started):to_equal({ "a", "b", "c" })
    end)

    it("cancel pending never runs", function()
        local r = held_runner()
        local jobs = Jobs.new({ runner = r, scheduler = clock, clock = clock, max_parallel = 1 })
        jobs:submit({ name = "a", fn = function() end })
        local id = jobs:submit({ name = "b", fn = function() end })
        jobs:cancel(id)
        r:finish("a", {})
        clock:advance(5)
        expect(r.started):to_equal({ "a" })
    end)

    it("cancel running kills it and never reports", function()
        local r = held_runner()
        local jobs = Jobs.new({ runner = r, scheduler = clock, clock = clock })
        local reported = false
        local id = jobs:submit({
            name = "a",
            fn = function() end,
            on_done = function()
                reported = true
            end,
        })
        clock:advance(1)
        jobs:cancel(id)
        r:finish("a", {})
        clock:advance(5)
        expect(r.killed):to_equal({ "a" })
        expect(reported):to_be(false)
    end)

    it("waits while memory low", function()
        local r = held_runner()
        local enough = false
        local jobs = Jobs.new({
            runner = r,
            scheduler = clock,
            clock = clock,
            mem_ok = function()
                return enough
            end,
        })
        jobs:submit({ name = "a", fn = function() end })
        clock:advance(2)
        expect(r.started):to_equal({})
        enough = true
        clock:advance(2)
        expect(r.started):to_equal({ "a" })
    end)

    it("a job past its timeout is killed, reported, and the queue goes on", function()
        local r = held_runner()
        local jobs = Jobs.new({ runner = r, scheduler = clock, clock = clock, max_parallel = 1 })
        local err
        jobs:submit({
            name = "hang",
            timeout = 10,
            fn = function() end,
            on_done = function(_, e)
                err = e
            end,
        })
        jobs:submit({ name = "next", fn = function() end })
        clock:advance(5)
        expect(err):to_be_nil()
        clock:advance(6)
        expect(r.killed):to_equal({ "hang" })
        expect(err.kind):to_be("network")
        expect(err.detail):to_be("timeout")
        clock:advance(1)
        expect(r.started):to_equal({ "hang", "next" })
    end)

    it("passes progress to on_progress", function()
        local r = held_runner()
        local jobs = Jobs.new({ runner = r, scheduler = clock, clock = clock })
        local seen = {}
        jobs:submit({
            name = "a",
            fn = function() end,
            on_progress = function(p)
                seen[#seen + 1] = p
            end,
        })
        clock:advance(1)
        r.handles[1].progress = 40
        clock:advance(1)
        r.handles[1].progress = 40
        clock:advance(1)
        r.handles[1].progress = 80
        clock:advance(1)
        expect(seen):to_equal({ 40, 80 })
    end)

    it("stops polling when there is nothing to do", function()
        local jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock })
        jobs:submit({ name = "a", fn = function() end })
        clock:advance(5)
        expect(clock:pending()):to_be(0)
    end)

    it("time asleep does not count towards a timeout", function()
        local r = held_runner()
        local jobs = Jobs.new({ runner = r, scheduler = clock, clock = clock })
        local err
        jobs:submit({
            name = "download",
            timeout = 10,
            fn = function() end,
            on_done = function(_, e)
                err = e
            end,
        })
        clock:advance(5)
        jobs:suspend()
        clock.t = clock.t + 3600 -- the Kindle slept an hour; nothing ran
        jobs:resume()
        clock:advance(3)
        expect(err):to_be_nil()
        expect(r.killed):to_equal({})
        clock:advance(3)
        expect(err.detail):to_be("timeout")
    end)

    it("a job that keeps reporting progress is not cut off by its timeout", function()
        local r = held_runner()
        local jobs = Jobs.new({ runner = r, scheduler = clock, clock = clock })
        local err
        jobs:submit({
            name = "pages",
            timeout = 10,
            fn = function() end,
            on_done = function(_, e)
                err = e
            end,
        })
        clock:advance(1)
        for page = 1, 5 do
            r.handles[1].progress = page
            clock:advance(8)
        end
        expect(err):to_be_nil()
        expect(r.killed):to_equal({})
        -- Progress stops: the timeout counts from the last news.
        clock:advance(11)
        expect(r.killed):to_equal({ "pages" })
        expect(err.detail):to_be("timeout")
    end)
end)
