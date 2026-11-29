-- The app: what lives as long as KOReader runs. KOReader makes a new plugin instance each
-- time it switches between the library and a book; they all talk to this one object.
local Events = require("pereplet.core.events")
local Providers = require("pereplet.app.providers")

local App = {}
App.__index = App

local current = nil

-- deps: scheduler, clock, jobs, store, version, events (new by default), providers (new).
function App.new(deps)
    return setmetatable({
        scheduler = deps.scheduler,
        clock = deps.clock,
        jobs = deps.jobs,
        store = deps.store,
        version = deps.version,
        events = deps.events or Events.new(),
        providers = deps.providers or Providers.new(),
        started = false,
        was_healthy = false,
    }, App)
end

function App.instance()
    return current
end

function App.set_instance(app)
    current = app
end

function App:start()
    if self.started then
        return
    end
    self.started = true
    self.events:emit("started")
end

function App:on_suspend()
    if self.jobs then
        self.jobs:suspend()
    end
    self.events:emit("suspend")
end

function App:on_resume()
    if self.jobs then
        self.jobs:resume()
    end
    self.events:emit("resume")
end

function App:on_network()
    self.events:emit("network")
end

function App:on_flush()
    self.events:emit("flush")
end

-- clean: KOReader is closing normally (not a crash on the way).
function App:on_exit(clean)
    self.events:emit("exit", clean)
end

-- This run works: the library was shown and the data directory could be written.
-- The updater takes it as the sign that a new version is good.
function App:healthy()
    if self.was_healthy then
        return
    end
    self.was_healthy = true
    self.events:emit("healthy")
end

return App
