-- Is there room for one more child process? A forked LuaJIT grows as its pages get touched,
-- and a Kindle has little memory, so jobs wait while less than 64 MB is free.
local Memory = {}

local MIN_KB = 64 * 1024

-- read: returns the text of /proc/meminfo (injected in tests).
function Memory.available_kb(read)
    local text = read()
    if not text then
        return nil
    end
    local kb = text:match("MemAvailable:%s*(%d+)")
    return kb and tonumber(kb)
end

function Memory.checker(read)
    read = read
        or function()
            local f = io.open("/proc/meminfo", "r")
            if not f then
                return nil
            end
            local s = f:read("*a")
            f:close()
            return s
        end
    return function()
        local kb = Memory.available_kb(read)
        -- Unknown (an old kernel without MemAvailable): do not block the work.
        return kb == nil or kb >= MIN_KB
    end
end

return Memory
