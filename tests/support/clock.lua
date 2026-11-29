-- A scheduler and clock driven by hand: advance(sec) runs what has come due, in order.
local Clock = {}
Clock.__index = Clock

function Clock.new()
    return setmetatable({ t = 0, tasks = {}, seq = 0 }, Clock)
end

function Clock:now()
    return self.t
end

function Clock:schedule_in(sec, fn)
    self.seq = self.seq + 1
    self.tasks[#self.tasks + 1] = { at = self.t + sec, seq = self.seq, fn = fn }
end

function Clock:next_tick(fn)
    self:schedule_in(0, fn)
end

function Clock:unschedule(fn)
    for i = #self.tasks, 1, -1 do
        if self.tasks[i].fn == fn then
            table.remove(self.tasks, i)
        end
    end
end

function Clock:pending()
    return #self.tasks
end

-- Moves time forward, running every task due by then (including ones they schedule).
function Clock:advance(sec)
    local target = self.t + (sec or 0)
    while true do
        table.sort(self.tasks, function(a, b)
            if a.at ~= b.at then
                return a.at < b.at
            end
            return a.seq < b.seq
        end)
        local first = self.tasks[1]
        if not first or first.at > target then
            break
        end
        table.remove(self.tasks, 1)
        self.t = math.max(self.t, first.at)
        first.fn()
    end
    self.t = target
end

return Clock
