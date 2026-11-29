-- The transport on the device: LuaSocket and LuaSec as KOReader ships them, with KOReader's
-- socket timeouts. Runs inside a job.
--
-- KOReader's ssl.https checks neither the certificate (verify = "none") nor the host name,
-- and does not let a caller replace its connection. So https goes through LuaSocket with a
-- connection of our own: the chain is verified against KOReader's CA bundle, and the host
-- name against the certificate's names.
local TlsNames = require("pereplet.infra.tls_names")

local HttpKo = {}

HttpKo.CA_FILE = "data/ca-bundle.crt" -- relative to KOReader's directory, its working one

local TLS = {
    mode = "client",
    protocol = "any",
    options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1", "no_tlsv1_1" },
    verify = "peer",
}

-- Stops reading past max_bytes: an endless answer must not fill the memory.
function HttpKo.sink_with_limit(chunks, max_bytes)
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

-- Room for the status line and headers on top of the body limit.
HttpKo.HEADER_ROOM = 64 * 1024

-- A receive that counts everything read from the socket, headers included: LuaSocket reads a
-- header line without end, so an endless header must be cut here, not by the body's sink.
function HttpKo.limited_receive(sock, limit)
    local total = 0
    return function(_, ...)
        local data, err, partial = sock:receive(...)
        total = total + #(data or partial or "")
        if total > limit then
            return nil, "too large"
        end
        return data, err, partial
    end
end

-- A LuaSocket "create" function whose connections are verified TLS.
local function tls_create(max_bytes)
    local socket = require("socket")
    local ssl = require("ssl")
    local params = { cafile = HttpKo.CA_FILE }
    for k, v in pairs(TLS) do
        params[k] = v
    end
    return function()
        local conn = { sock = socket.tcp(), timeout = nil }
        function conn:settimeout(t, ...)
            self.timeout = t
            return self.sock:settimeout(t, ...)
        end
        function conn:connect(host, port)
            local ok, err = self.sock:connect(host, port)
            if not ok then
                return nil, err
            end
            local s, werr = ssl.wrap(self.sock, params)
            if not s then
                return nil, werr
            end
            self.sock = s
            s:sni(host)
            s:settimeout(self.timeout)
            local done, herr = s:dohandshake()
            if not done then
                return nil, herr
            end
            local cert = s:getpeercertificate()
            if not cert or not TlsNames.matches(TlsNames.of_certificate(cert), host) then
                s:close()
                return nil, "certificate does not match " .. host
            end
            self.receive = HttpKo.limited_receive(s, max_bytes + HttpKo.HEADER_ROOM)
            return 1
        end
        return setmetatable(conn, {
            __index = function(t, k)
                local v = t.sock[k]
                if type(v) == "function" then
                    return function(self, ...)
                        return v(self.sock, ...)
                    end
                end
                return v
            end,
        })
    end
end

function HttpKo.transport(req)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socketutil = require("socketutil")

    local chunks = {}
    local headers = req.headers or {}
    if req.body then
        headers["content-length"] = tostring(#req.body)
    end
    socketutil:set_timeout(req.timeout.block, req.timeout.total)
    local ok, code, res_headers, status = pcall(function()
        local _, c, h, s = http.request({
            method = req.method,
            url = req.url,
            headers = headers,
            source = req.body and ltn12.source.string(req.body) or nil,
            sink = HttpKo.sink_with_limit(chunks, req.max_bytes),
            redirect = false,
            create = req.url:match("^https://") and tls_create(req.max_bytes) or nil,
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
