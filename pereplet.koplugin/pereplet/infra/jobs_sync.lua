-- Runs a job at once, in this process. For tests, and for work too small to fork for.
local Err = require("pereplet.core.err")

local JobsSync = {}
JobsSync.__index = JobsSync

function JobsSync.new()
    return setmetatable({}, JobsSync)
end

function JobsSync:start(job)
    local h = {}
    local ok, res, err = pcall(job.fn, job.args, function(p)
        h.progress = p
    end)
    if not ok then
        h.err = Err.new("invalid", "job " .. job.name .. " failed: " .. tostring(res))
    else
        h.result, h.err = res, err
    end
    return h
end

function JobsSync:poll(h)
    return "done", h.result, h.err
end

function JobsSync:kill() end

return JobsSync
