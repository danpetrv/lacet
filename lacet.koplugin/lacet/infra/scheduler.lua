-- KOReader's UIManager behind the small scheduler and clock interface the app uses.
local Scheduler = {}
Scheduler.__index = Scheduler

function Scheduler.new(uimanager)
    return setmetatable({ ui = uimanager }, Scheduler)
end

function Scheduler:schedule_in(sec, fn)
    self.ui:scheduleIn(sec, fn)
end

function Scheduler:unschedule(fn)
    self.ui:unschedule(fn)
end

function Scheduler:next_tick(fn)
    self.ui:nextTick(fn)
end

function Scheduler:now()
    return os.time()
end

return Scheduler
