-- The transport on the device: LuaSocket / LuaSec as KOReader ships them (certificate and host
-- name checks are on by default there), with KOReader's socket timeouts. Runs inside a job.
local HttpKo = {}

local function sink_with_limit(chunks, max_bytes)
    local size = 0
    return function(chunk, err)
        if chunk then
            size = size + #chunk
            if size > max_bytes then
                return nil, "too large"
            end
            chunks[#chunks + 1] = chunk
        end
        return 1, err
    end
end

function HttpKo.transport(req)
    local http = require("socket.http")
    local https = require("ssl.https")
    local ltn12 = require("ltn12")
    local socketutil = require("socketutil")

    local chunks = {}
    local headers = req.headers or {}
    if req.body then
        headers["content-length"] = tostring(#req.body)
    end
    socketutil:set_timeout(req.timeout.block, req.timeout.total)
    local ok, code, res_headers, status = pcall(function()
        local client = req.url:match("^https://") and https or http
        local _, c, h, s = client.request({
            method = req.method,
            url = req.url,
            headers = headers,
            source = req.body and ltn12.source.string(req.body) or nil,
            sink = sink_with_limit(chunks, req.max_bytes),
            redirect = false,
        })
        return c, h, s
    end)
    socketutil:reset_timeout()
    if not ok then
        return nil, tostring(code)
    end
    if type(code) ~= "number" then
        -- LuaSocket puts the failure text where the status would be.
        return nil, tostring(code or status)
    end
    return code, res_headers or {}, table.concat(chunks)
end

return HttpKo
