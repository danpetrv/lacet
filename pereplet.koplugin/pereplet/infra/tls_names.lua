-- Host name check for TLS: does a certificate's names cover the host we connected to?
-- (RFC 6125: a wildcard only as the whole left-most label, and never alone or over a TLD.)
local TlsNames = {}

local function label_count(name)
    local n = 0
    for _ in name:gmatch("[^.]+") do
        n = n + 1
    end
    return n
end

local function one(name, host)
    name, host = name:lower(), host:lower()
    if name == host then
        return true
    end
    local rest = name:match("^%*%.(.+)$")
    if not rest or label_count(rest) < 2 then
        return false
    end
    local first, host_rest = host:match("^([^.]+)%.(.+)$")
    return first ~= nil and host_rest == rest
end

function TlsNames.matches(names, host)
    if type(names) ~= "table" or type(host) ~= "string" then
        return false
    end
    for _, name in ipairs(names) do
        if type(name) == "string" and one(name, host) then
            return true
        end
    end
    return false
end

-- Names from a LuaSec certificate: subjectAltName DNS names, else the subject's common name.
function TlsNames.of_certificate(cert)
    local names = {}
    local ok, ext = pcall(cert.extensions, cert)
    local san = ok and ext and ext["2.5.29.17"]
    if san and san.dNSName then
        for _, n in ipairs(san.dNSName) do
            names[#names + 1] = n
        end
        return names
    end
    local sok, subject = pcall(cert.subject, cert)
    for _, entry in ipairs(sok and subject or {}) do
        if entry.name == "commonName" then
            names[#names + 1] = entry.value
        end
    end
    return names
end

return TlsNames
