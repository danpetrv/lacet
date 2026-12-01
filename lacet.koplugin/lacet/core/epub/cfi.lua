-- EPUB CFI (EPUB Canonical Fragment Identifiers 1.1), the part a reading position needs:
-- "/6/N!" picks the spine item, then steps go down from the chapter's document (even steps are
-- elements, odd ones the text between them) to a character offset. A range is
-- "/6/N!<common>,<start>,<end>". Assertions in brackets are read past and never written.
--
-- A parsed CFI: { spine = zero-based index, start = { steps = {…}, offset = n },
-- end_ = { … } | nil }.
local Cfi = {}

-- "/2/4/1:7" -> { 2, 4, 1 }, 7. Empty string -> {}, nil.
local function path(s)
    local steps = {}
    local offset
    local rest = s
    local tail = rest:match(":(%d+)$")
    if tail then
        offset = tonumber(tail)
        rest = rest:sub(1, #rest - #tail - 1)
    end
    if rest == "" then
        return steps, offset
    end
    if rest:sub(1, 1) ~= "/" then
        return nil
    end
    for step in (rest .. "/"):sub(2):gmatch("([^/]*)/") do
        if not step:match("^%d+$") then
            return nil
        end
        steps[#steps + 1] = tonumber(step)
    end
    return steps, offset
end

local function join(a, b)
    local out = {}
    for _, x in ipairs(a) do
        out[#out + 1] = x
    end
    for _, x in ipairs(b) do
        out[#out + 1] = x
    end
    return out
end

function Cfi.parse(s)
    if type(s) ~= "string" then
        return nil
    end
    s = s:match("^epubcfi%((.*)%)$") or s
    s = s:gsub("%b[]", "")
    local n, inner = s:match("^/6/(%d+)!(.*)$")
    n = tonumber(n)
    if not n or n < 2 or n % 2 ~= 0 then
        return nil
    end
    local c = { spine = n / 2 - 1 }
    local parts = {}
    for p in (inner .. ","):gmatch("([^,]*),") do
        parts[#parts + 1] = p
    end
    if #parts == 1 then
        local steps, offset = path(inner)
        if not steps then
            return nil
        end
        c.start = { steps = steps, offset = offset }
        return c
    end
    if #parts ~= 3 then
        return nil
    end
    local common = parts[1] == "/" and "" or parts[1]
    local base = path(common)
    local a, ao = path(parts[2])
    local b, bo = path(parts[3])
    if not (base and a and b) or #a == 0 or #b == 0 then
        return nil
    end
    c.start = { steps = join(base, a), offset = ao }
    c.end_ = { steps = join(base, b), offset = bo }
    return c
end

local function write(steps, offset)
    local out = {}
    for _, x in ipairs(steps) do
        out[#out + 1] = "/" .. x
    end
    if offset then
        out[#out + 1] = ":" .. offset
    end
    return table.concat(out)
end

local function spine_step(spine)
    return "/6/" .. ((spine + 1) * 2) .. "!"
end

function Cfi.point(spine, steps, offset)
    return spine_step(spine) .. write(steps, offset)
end

-- a, b: { steps, offset }. Written with an empty common part, as Yandex writes it.
function Cfi.range(spine, a, b)
    return spine_step(spine) .. "," .. write(a.steps, a.offset) .. "," .. write(b.steps, b.offset)
end

-- The start of a CFI of any form, as a point; nil for rubbish.
function Cfi.start(s)
    local c = Cfi.parse(s)
    return c and Cfi.point(c.spine, c.start.steps, c.start.offset) or nil
end

-- Where a reader is, is the start: two CFIs are one place when their starts are.
function Cfi.same_place(a, b)
    local x, y = Cfi.start(a), Cfi.start(b)
    return x ~= nil and x == y
end

return Cfi
