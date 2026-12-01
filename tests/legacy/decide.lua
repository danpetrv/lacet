-- luajit tests/legacy/decide.lua MANIFEST VERSION KOREADER
-- What the updater of v0.8.5 makes of MANIFEST on a copy at VERSION with KOREADER: prints
-- "valid" or "invalid: <why>", then its decision ("none", "manual" or "download").
local here = arg[0]:match("^(.*)/[^/]*$") or "."
package.path = here .. "/0.8.5/?.lua;" .. here .. "/../?.lua;" .. package.path

local Updater = require(("pere" .. "plet") .. ".platform.updater")
local json = require("support.json")

local f = assert(io.open(arg[1], "r"))
local m = json.decode(f:read("*a"))
f:close()

local ok, err = Updater.validate(m)
print(ok and "valid" or ("invalid: " .. tostring(err and err.detail or err)))
print(Updater.decide(m, { version = arg[2], koreader = arg[3] }))
