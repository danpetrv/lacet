-- Errors are values: a function that can fail returns nil, Err. The kind says what the
-- screen should do about it; the detail is for the log.
local Err = {}
Err.__index = Err
Err.__tostring = function(e)
    if e.detail ~= nil then
        return e.kind .. ": " .. tostring(e.detail)
    end
    return e.kind
end

Err.KINDS = {
    auth = true, -- signed out or the session is gone: show sign-in
    denied = true, -- signed in, but no access to this (no subscription)
    network = true, -- no connection, timeout, DNS
    not_found = true,
    server = true, -- the service answered with nonsense or 5xx
    rate_limit = true,
    invalid = true, -- data that breaks our own rules
    io = true, -- disk
    too_large = true, -- an answer over the size we take (a book's file, say)
}

function Err.new(kind, detail)
    if not Err.KINDS[kind] then
        error("unknown error kind: " .. tostring(kind), 2)
    end
    return setmetatable({ kind = kind, detail = detail }, Err)
end

function Err.is(x)
    return type(x) == "table" and getmetatable(x) == Err
end

return Err
