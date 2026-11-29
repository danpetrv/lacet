-- A small event bus inside the app: "book downloaded", "position sent", "session expired".
-- emit is synchronous; deferring to the next UI tick is the caller's business.
local Events = {}
Events.__index = Events

function Events.new()
    return setmetatable({
        handlers = {},
        next_token = 0,
        on_error = function(err, name)
            print("pereplet: handler of " .. name .. " failed: " .. tostring(err))
        end,
    }, Events)
end

function Events:on(name, fn)
    self.next_token = self.next_token + 1
    local token = { name = name, id = self.next_token }
    local list = self.handlers[name] or {}
    list[#list + 1] = { token = token, fn = fn }
    self.handlers[name] = list
    return token
end

function Events:off(token)
    local list = token and self.handlers[token.name]
    if not list then
        return
    end
    for i, h in ipairs(list) do
        if h.token == token then
            -- Mark first: an emit in progress holds a snapshot and must skip it.
            h.removed = true
            table.remove(list, i)
            return
        end
    end
end

function Events:emit(name, ...)
    local list = self.handlers[name]
    if not list then
        return
    end
    -- A snapshot, so handlers may subscribe or unsubscribe while we go.
    local snapshot = {}
    for i, h in ipairs(list) do
        snapshot[i] = h
    end
    for _, h in ipairs(snapshot) do
        if not h.removed then
            local ok, err = pcall(h.fn, ...)
            if not ok then
                self.on_error(err, name)
            end
        end
    end
end

return Events
