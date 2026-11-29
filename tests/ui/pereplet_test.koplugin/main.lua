-- Drives the real app inside KOReader: runs each scenario, writes results.json and, if all
-- passed, a PASS file into $PEREPLET_TEST_OUT, then quits KOReader.
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")

local OUT = os.getenv("PEREPLET_TEST_OUT")

local Test = WidgetContainer:extend({ name = "pereplet_test", is_doc_only = false })

local started = false
local results = {}

local function log(...)
    logger.info("[driver]", ...)
    print("[driver]", ...)
end

local function write(path, text)
    local f = assert(io.open(path, "w"))
    f:write(text)
    f:close()
end

local function check(cond, what)
    if not cond then
        error(what, 2)
    end
end

-- Waits for cond() up to `seconds`, then calls k(ok).
local function wait_for(cond, seconds, k)
    local deadline = os.time() + seconds
    local function poll()
        local ok, v = pcall(cond)
        if ok and v then
            return k(true)
        end
        if os.time() >= deadline then
            return k(false)
        end
        UIManager:scheduleIn(0.2, poll)
    end
    poll()
end

local function app()
    return require("pereplet.app.app").instance()
end

local scenarios = {}

scenarios[#scenarios + 1] = {
    name = "shell_tabs",
    run = function(done)
        wait_for(function()
            return app() and app().shell and UIManager:isWidgetShown(app().shell)
        end, 20, function(ok)
            local res, err = pcall(function()
                check(ok, "the app window never appeared")
                local shell = app().shell
                check(shell.current == "library", "starts on " .. tostring(shell.current))
                local titles = { library = "Мои книги", showcase = "Витрины", search = "Поиск", settings = "Настройки" }
                for _, id in ipairs({ "showcase", "search", "settings", "library" }) do
                    shell:show(id)
                    check(shell.current == id, "tab " .. id .. " not current")
                    check(shell:title() == titles[id], id .. " title is " .. tostring(shell:title()))
                    UIManager:forceRePaint()
                    require("device").screen:shot(OUT .. "/tab-" .. id .. ".png")
                end
                local labels = shell.tabbar:labels()
                check(table.concat(labels, "|") == "Библиотека|Витрины|Поиск|Настройки", table.concat(labels, "|"))
            end)
            done(res, err)
        end)
    end,
}

scenarios[#scenarios + 1] = {
    name = "healthy_written",
    run = function(done)
        wait_for(function()
            return app() and app().was_healthy
        end, 20, function(ok)
            local res, err = pcall(function()
                check(ok, "the app never became healthy")
                local h = app().store:read("health.json")
                check(h and h.version == app().version, "health.json missing or wrong")
            end)
            done(res, err)
        end)
    end,
}

local function finish()
    local lines, all = {}, true
    for _, r in ipairs(results) do
        lines[#lines + 1] = string.format('  {"name": %q, "ok": %s, "error": %q}', r.name, tostring(r.ok), r.err or "")
        all = all and r.ok
    end
    write(OUT .. "/results.json", "[\n" .. table.concat(lines, ",\n") .. "\n]\n")
    if all then
        write(OUT .. "/PASS", "")
    end
    log(all and "all passed" or "FAILED")
    UIManager:quit(0)
end

local function run(i)
    local s = scenarios[i]
    if not s then
        return finish()
    end
    log("scenario", s.name)
    s.run(function(ok, err)
        results[#results + 1] = { name = s.name, ok = ok, err = not ok and tostring(err) or nil }
        log(s.name, ok and "ok" or ("FAIL " .. tostring(err)))
        UIManager:nextTick(function()
            run(i + 1)
        end)
    end)
end

function Test:init()
    if started or not OUT or self.ui.document then
        return
    end
    started = true
    UIManager:scheduleIn(1, function()
        run(1)
    end)
end

return Test
