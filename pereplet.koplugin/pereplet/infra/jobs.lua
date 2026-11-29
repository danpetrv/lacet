-- One queue for background work. A job is a function that runs elsewhere (a child process
-- on the device, right away in tests) and returns a serialisable table or nil, Err. Its
-- callbacks always arrive on the UI loop, never in the middle of something else.
local Err = require("pereplet.core.err")

local Jobs = {}
Jobs.__index = Jobs

-- opts: runner, scheduler (schedule_in / unschedule / next_tick), clock (now),
-- max_parallel (2), poll (seconds, 0.25), mem_ok (function, may be nil).
function Jobs.new(opts)
    local self = setmetatable({
        runner = opts.runner,
        scheduler = opts.scheduler,
        clock = opts.clock,
        max_parallel = opts.max_parallel or 2,
        poll = opts.poll or 0.25,
        mem_ok = opts.mem_ok or function()
            return true
        end,
        pending = {},
        active = {},
        last_id = 0,
        scheduled = false,
    }, Jobs)
    self.pump_fn = function()
        self.scheduled = false
        self:pump()
    end
    return self
end

function Jobs:submit(spec)
    self.last_id = self.last_id + 1
    local job = {
        id = self.last_id,
        name = spec.name or ("job" .. self.last_id),
        fn = spec.fn,
        args = spec.args,
        timeout = spec.timeout,
        on_done = spec.on_done,
        on_progress = spec.on_progress,
    }
    self.pending[#self.pending + 1] = job
    self:wake(0)
    return job.id
end

function Jobs:cancel(id)
    for i, job in ipairs(self.pending) do
        if job.id == id then
            table.remove(self.pending, i)
            return
        end
    end
    for i, job in ipairs(self.active) do
        if job.id == id then
            table.remove(self.active, i)
            self.runner:kill(job.handle)
            return
        end
    end
end

-- The device goes to sleep: remember when, so the time asleep is not counted against the
-- timeouts of the jobs in progress.
function Jobs:suspend()
    self.asleep_since = self.clock:now()
end

function Jobs:resume()
    if not self.asleep_since then
        return
    end
    local slept = self.clock:now() - self.asleep_since
    self.asleep_since = nil
    for _, job in ipairs(self.active) do
        job.started = job.started + slept
    end
end

function Jobs:running()
    return #self.active
end

function Jobs:wake(delay)
    if self.scheduled then
        return
    end
    self.scheduled = true
    if delay == 0 then
        self.scheduler:next_tick(self.pump_fn)
    else
        self.scheduler:schedule_in(delay, self.pump_fn)
    end
end

function Jobs:deliver(job, result, err)
    if job.on_done then
        self.scheduler:next_tick(function()
            job.on_done(result, err)
        end)
    end
end

function Jobs:pump()
    -- Start what fits.
    while #self.pending > 0 and #self.active < self.max_parallel and self.mem_ok() do
        local job = table.remove(self.pending, 1)
        job.started = self.clock:now()
        job.handle = self.runner:start(job)
        self.active[#self.active + 1] = job
    end
    -- Look at what runs.
    local i = 1
    while i <= #self.active do
        local job = self.active[i]
        local state, a, b = self.runner:poll(job.handle)
        if state == "done" then
            table.remove(self.active, i)
            self:deliver(job, a, b)
        elseif job.timeout and self.clock:now() - job.started >= job.timeout then
            table.remove(self.active, i)
            self.runner:kill(job.handle)
            self:deliver(job, nil, Err.new("network", "timeout"))
        else
            if a ~= nil and a ~= job.progress then
                -- News from the job: its timeout counts from now (a long list read page by page).
                job.progress = a
                job.started = self.clock:now()
                if job.on_progress then
                    local p = a
                    self.scheduler:next_tick(function()
                        job.on_progress(p)
                    end)
                end
            end
            i = i + 1
        end
    end
    if #self.pending > 0 or #self.active > 0 then
        self:wake(self.poll)
    end
end

return Jobs
