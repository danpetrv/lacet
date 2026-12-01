-- Run with KOReader's luajit from its directory, with the plugin on package.path:
--   cd <koreader> && ./luajit <repo>/tests/ui/tls_check.lua <repo>/lacet.koplugin
-- Needs the internet. A good host must answer; broken certificates must be refused.
local plugin = arg[1]
package.path = plugin .. "/?.lua;common/?.lua;frontend/?.lua;" .. package.path
package.cpath = "common/?.so;" .. package.cpath

-- socketutil is a KOReader module that needs its runtime; a stand-in is enough here.
package.loaded["socketutil"] = {
    set_timeout = function(self, block, total)
        require("socket.http").TIMEOUT = block
    end,
    reset_timeout = function() end,
}

local HttpKo = require("lacet.infra.http_ko")

local function get_once(url)
    return HttpKo.transport({
        method = "GET",
        url = url,
        headers = { ["user-agent"] = "Lacet-tls-check" },
        max_bytes = 1024 * 1024,
        timeout = { block = 15, total = 30 },
    })
end

-- Retries and verdicts: tls_verdict.lua, next to this file.
local TlsVerdict = dofile((arg[0]:match("^(.*)/[^/]*$") or ".") .. "/tls_verdict.lua")

local function get(url)
    return TlsVerdict.fetch(get_once, url, require("socket").sleep)
end

local fails = 0
local badssl_refused = 0
local function expect_ok(url)
    local status, err = get(url)
    if type(status) == "number" and status < 500 then
        print("ok   " .. url .. " -> " .. status)
    else
        print("FAIL " .. url .. " should work: " .. tostring(err))
        fails = fails + 1
    end
end
-- badssl: a test site that may be out of reach for a while; that is a skip, not a failure.
local function expect_refused(url, badssl)
    local status, err = get(url)
    local verdict = TlsVerdict.refusal(status, err)
    -- Refused for the certificate, not for any other reason the connection may close.
    if verdict == "refused" then
        print("ok   " .. url .. " refused: " .. tostring(err))
        if badssl then
            badssl_refused = badssl_refused + 1
        end
    elseif verdict == "unreachable" and badssl then
        print("skip " .. url .. " unreachable: " .. tostring(err))
    else
        print("FAIL " .. url .. " not refused for its certificate: " .. tostring(status or err))
        fails = fails + 1
    end
end

expect_ok("https://github.com/")
expect_ok("https://api.github.com/")
-- Yandex Books: the API, sign-in and the covers' host verify against KOReader's CA bundle.
expect_ok("https://api.bookmate.yandex.net/api/v5/")
expect_ok("https://oauth.yandex.ru/")
expect_ok("https://api.bookmate.ru/assets/")
expect_refused("https://expired.badssl.com/", true)
expect_refused("https://self-signed.badssl.com/", true)
expect_refused("https://wrong.host.badssl.com/", true)
expect_refused("https://untrusted-root.badssl.com/", true)
-- A host name the certificate does not cover, without relying on a test site: GitHub by its
-- address (its certificate names github.com, not the IP).
local ip = require("socket").dns.toip("github.com")
expect_refused("https://" .. ip .. "/")

-- Every badssl host out of reach would prove nothing: at least one must refuse.
if badssl_refused == 0 then
    print("FAIL no badssl host refused for its certificate")
    fails = fails + 1
end

print(fails == 0 and "tls_check: all passed" or ("tls_check: " .. fails .. " failed"))
os.exit(fails == 0 and 0 or 1)
