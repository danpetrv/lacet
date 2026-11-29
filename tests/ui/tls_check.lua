-- Run with KOReader's luajit from its directory, with the plugin on package.path:
--   cd <koreader> && ./luajit <repo>/tests/ui/tls_check.lua <repo>/pereplet.koplugin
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

local HttpKo = require("pereplet.infra.http_ko")

local function get_once(url)
    return HttpKo.transport({
        method = "GET",
        url = url,
        headers = { ["user-agent"] = "Pereplet-tls-check" },
        max_bytes = 1024 * 1024,
        timeout = { block = 15, total = 30 },
    })
end

-- The test hosts on the internet sometimes drop a connection: a network error is retried,
-- a certificate error is an answer.
local function get(url)
    local status, err
    for attempt = 1, 3 do
        status, err = get_once(url)
        local cert_error = status == nil
            and (tostring(err):find("certificate") or tostring(err):find("match"))
        if status ~= nil or cert_error then
            return status, err
        end
        if attempt < 3 then
            require("socket").sleep(3)
        end
    end
    return status, err
end

local fails = 0
local function expect_ok(url)
    local status, err = get(url)
    if type(status) == "number" and status < 500 then
        print("ok   " .. url .. " -> " .. status)
    else
        print("FAIL " .. url .. " should work: " .. tostring(err))
        fails = fails + 1
    end
end
local function expect_refused(url)
    local status, err = get(url)
    -- Refused for the certificate, not for any other reason the connection may close.
    if status == nil and (tostring(err):find("certificate") or tostring(err):find("match")) then
        print("ok   " .. url .. " refused: " .. tostring(err))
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
expect_refused("https://expired.badssl.com/")
expect_refused("https://self-signed.badssl.com/")
expect_refused("https://wrong.host.badssl.com/")
expect_refused("https://untrusted-root.badssl.com/")
-- A host name the certificate does not cover, without relying on a test site: GitHub by its
-- address (its certificate names github.com, not the IP).
local ip = require("socket").dns.toip("github.com")
expect_refused("https://" .. ip .. "/")

print(fails == 0 and "tls_check: all passed" or ("tls_check: " .. fails .. " failed"))
os.exit(fails == 0 and 0 or 1)
