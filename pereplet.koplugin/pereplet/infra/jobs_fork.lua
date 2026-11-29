-- Runs each job in a child process, so a slow DNS lookup, a stuck TLS handshake or a crash
-- never freezes the screen. The child writes its answer to a file (atomically, through the
-- Store); the parent sees the child has exited and reads it.
local Err = require("pereplet.core.err")

local JobsFork = {}
JobsFork.__index = JobsFork

-- opts: store (for result files), spawn / is_done / kill (KOReader's ffi/util by default).
function JobsFork.new(opts)
    local self = setmetatable({ store = opts.store }, JobsFork)
    if opts.spawn then
        self.spawn, self.is_done, self.kill_pid = opts.spawn, opts.is_done, opts.kill
    else
        local ffiutil = require("ffi/util")
        self.spawn = function(fn)
            return ffiutil.runInSubProcess(fn)
        end
        self.is_done = function(pid)
            return ffiutil.isSubProcessDone(pid)
        end
        self.kill_pid = function(pid)
            ffiutil.terminateSubProcess(pid)
            -- Reap it, so no zombie is left behind.
            ffiutil.isSubProcessDone(pid, true)
        end
    end
    return self
end

local function to_wire(ok, res, err, name)
    if not ok then
        return { err = { kind = "invalid", detail = "job " .. name .. " failed: " .. tostring(res) } }
    end
    if res == nil and Err.is(err) then
        return { err = { kind = err.kind, detail = err.detail } }
    end
    return { result = res }
end

function JobsFork:start(job)
    local store = self.store
    local rel = "jobs/" .. job.id .. ".result"
    local prel = "jobs/" .. job.id .. ".progress"
    store:remove(rel)
    store:remove(prel)
    local pid = self.spawn(function()
        local report = function(p)
            store:write(prel, { p = p })
        end
        local ok, res, err = pcall(job.fn, job.args, report)
        store:write(rel, to_wire(ok, res, err, job.name or tostring(job.id)))
    end)
    -- No memory for a child, say: runInSubProcess returns false. Never wait on or kill a
    -- pid we do not have — kill(-0) would hit KOReader's own process group.
    if type(pid) ~= "number" or pid <= 0 then
        return { failed = true }
    end
    return { pid = pid, rel = rel, prel = prel }
end

function JobsFork:poll(h)
    if h.failed then
        return "done", nil, Err.new("io", "fork failed")
    end
    if not self.is_done(h.pid) then
        local p = self.store:read(h.prel)
        return "running", p and p.p
    end
    local out = self.store:read(h.rel)
    self.store:remove(h.rel)
    self.store:remove(h.prel)
    if not out then
        return "done", nil, Err.new("io", "the job left no result")
    end
    if out.err then
        local kind = Err.KINDS[out.err.kind] and out.err.kind or "invalid"
        return "done", nil, Err.new(kind, out.err.detail)
    end
    return "done", out.result
end

function JobsFork:kill(h)
    if h.failed then
        return
    end
    self.kill_pid(h.pid)
    self.store:remove(h.rel)
    self.store:remove(h.prel)
end

return JobsFork
