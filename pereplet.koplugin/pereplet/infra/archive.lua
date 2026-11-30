-- Files out of a ZIP on disk, through KOReader's libarchive binding (ffi/archiver): an FB3 book
-- is a ZIP. Only inside KOReader.
local Err = require("pereplet.core.err")

local Archive = {}

-- path: the archive; name: a file inside it. -> its bytes, or nil, Err.
function Archive.read(path, name)
    local ok, Archiver = pcall(require, "ffi/archiver")
    if not ok then
        return nil, Err.new("io", "no archiver")
    end
    local reader = Archiver.Reader:new()
    if not reader:open(path) then
        return nil, Err.new("invalid", "not an archive")
    end
    local data
    for entry in reader:iterate() do
        if entry.path == name and entry.mode == "file" then
            data = reader:extractToMemory(name)
            break
        end
    end
    reader:close()
    if not data then
        return nil, Err.new("not_found", "no " .. name .. " in the archive")
    end
    return data
end

return Archive
