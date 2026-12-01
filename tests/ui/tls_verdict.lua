-- What tls_check makes of an answer. The test hosts on the internet (badssl.com) now and then
-- drop connections for a while: a network error is tried again, longer each time, and a host
-- that never answered is "unreachable", which is not a certificate accepted.
local TlsVerdict = {}

-- The waits between the attempts: five attempts in all.
TlsVerdict.DELAYS = { 3, 6, 12, 24 }

function TlsVerdict.is_cert_error(err)
    local s = tostring(err)
    return s:find("certificate", 1, true) ~= nil or s:find("match", 1, true) ~= nil
end

-- get_once(url) -> status | nil, err; sleep(seconds).
function TlsVerdict.fetch(get_once, url, sleep)
    local status, err
    for attempt = 1, #TlsVerdict.DELAYS + 1 do
        status, err = get_once(url)
        if status ~= nil or TlsVerdict.is_cert_error(err) then
            return status, err
        end
        if attempt <= #TlsVerdict.DELAYS then
            sleep(TlsVerdict.DELAYS[attempt])
        end
    end
    return status, err
end

-- -> "refused" (for the certificate) | "unreachable" (never answered) | "accepted"
function TlsVerdict.refusal(status, err)
    if status ~= nil then
        return "accepted"
    end
    return TlsVerdict.is_cert_error(err) and "refused" or "unreachable"
end

return TlsVerdict
