-- What goes into a book's EPUB, from the parts on the device: the original container, OPF and
-- NCX as they are, then the manifest's files in its order. A chapter not fetched yet is a stub
-- at its place, so the spine (and every position in it) stays the same.
local Assemble = {}

Assemble.STUB = '<?xml version="1.0" encoding="utf-8"?>\n'
    .. '<html xmlns="http://www.w3.org/1999/xhtml"><head><title></title></head>'
    .. '<body class="lacet-stub"><p>Глава загружается…</p></body></html>\n'

-- A chapter the device cannot keep (its name differs from another's in case only: one file on
-- FAT32): a page that says so, never fetched, not a stub.
Assemble.UNAVAILABLE = '<?xml version="1.0" encoding="utf-8"?>\n'
    .. '<html xmlns="http://www.w3.org/1999/xhtml"><head><title></title></head>'
    .. '<body class="lacet-stub"><p>Эта глава недоступна на Kindle.</p></body></html>\n'

-- book: book.json (opf, ncx, spine, docs, files, clash); has(path) -> whether the part is on the
-- device.
-- Returns { entries = { {name, data | from | stub} ... }, stubs = { [spine_index] = path } }.
function Assemble.plan(book, has)
    local entries, added = {}, {}
    local function add(e)
        entries[#entries + 1] = e
        added[e.name] = true
    end
    add({ name = "mimetype", data = "application/epub+zip" })
    for _, path in ipairs({ "META-INF/container.xml", book.opf, book.ncx }) do
        if path and not added[path] and has(path) then
            add({ name = path, from = path })
        end
    end
    local stubs, spine_index = {}, {}
    for i, path in ipairs(book.spine or {}) do
        spine_index[path] = spine_index[path] or i
    end
    for _, path in ipairs(book.files or {}) do
        if not added[path] then
            if (book.clash or {})[path] then
                if book.docs[path] then
                    add({ name = path, data = Assemble.UNAVAILABLE })
                end
            elseif has(path) then
                add({ name = path, from = path })
            elseif book.docs[path] and spine_index[path] then
                add({ name = path, stub = Assemble.STUB })
                stubs[spine_index[path]] = path
            end
        end
    end
    return { entries = entries, stubs = stubs }
end

function Assemble.has_text(html)
    local body = html:match("<body[^>]*>(.*)</body>") or html
    local text = body:gsub("<[^>]*>", " "):gsub("&#?%w+;", " ")
    -- ASCII letters, or the lead byte of a two-byte UTF-8 letter (Latin-1 to Cyrillic).
    return text:find("[%a\195-\212]") ~= nil
end

-- Of the first spine documents (up to 4), the index of the first with any letter in its body:
-- a new book opens past its picture pages, as the Yandex app does.
function Assemble.first_text(docs)
    for i = 1, math.min(4, #docs) do
        if Assemble.has_text(docs[i]) then
            return i
        end
    end
    return 1
end

return Assemble
