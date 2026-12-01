-- The contract of a book service. A provider is a table with these fields; what it can do
-- beyond them it lists in `capabilities` (a set), and screens show only those.
--
--   id, title, badge                      "litres", "Литрес", "Л"
--   title_genitive (optional)             "Литреса", for «Выйти из …?»
--   account()                             -> object with state() "signed_in" | "expired" | "signed_out"
--                                            ("expired": the session ended by itself) and sign-in/out
--   library(cursor, report)               -> { items = {Book}, next = cursor|nil } | nil, Err
--                                            (report(n), optional: progress while it reads)
--   search(query, kind, cursor)           -> { items = {Book|Link}, next = cursor|nil, total = n|nil,
--                                               others = n|true|nil } | nil, Err
--     kind: nil (what can be read) or "purchase_only" (LitRes: what only a purchase gives; the
--     capability search_kinds says a provider has it). total: only if the service tells it.
--     others: how many more are "purchase_only" (true: some, the number unknown).
--     Link: an author, a series or a serial (core/catalog.lua).
--   book(id)                              -> Details | nil, Err  (a book's card)
--     Details = { book = Book, annotation (text, no HTML) | nil, authors = { { id, name } },
--                 series = { id, title } | nil, readable = bool }
--   open(id, state)                       -> BookSource (how to get the file) | nil, Err
--
-- A BookSource "in parts" (a book that comes file by file, built into an EPUB here):
--   { kind = "parts",
--     describe() -> { container = bytes|nil, opf = bytes, ncx = bytes|nil, state = table } | nil, Err,
--     fetch(path) -> bytes | nil, Err }        -- path inside the EPUB
-- state is the provider's own; the app keeps it with the book and passes it to open() again.
-- Both functions do network work: call them inside a job.
--   pull_position(id, ctx)                -> { start (a point | nil), percent, accessed_at } | nil, Err
--   push_position(id, position, ctx)      -> true | nil, Err
--     position: { start, end_ (points), percent, read_at (unix), session, timespent_ms }
--     A point is the service's form of a place: an EPUB CFI (Yandex), an FB3 path (LitRes).
--     ctx, what the app knows of the book: { extra (the Book's), state (its BookSource's),
--     finished (it is on «Прочитано»), available }. Never called for a book that is not
--     available. Network work: inside a job.
--
--
-- Optional, by capabilities (network work, inside a job):
--   showcase(cursor)                      -> { sections = { { id, title, items = {Book}, next } },
--                                               next = cursor|nil, note = text|nil }   [showcase]
--     note: said instead of sections that are not to be had («Подписка Литреса закончилась»).
--     A section's next: the cursor for section(id, next), when there is more of it.
--   section(id, cursor), author_books(id, cursor), series_books(id, cursor)
--                                         -> { items = {Book}, next = cursor|nil } | nil, Err
--   take(id)                              -> Book | nil, Err   «Читать»: the book as it stands in
--                                            the service's library once taken (Yandex adds a card)
--   want(id)                              -> true | nil, Err   «Хочу прочитать»   [add_to_library]
--
-- Failures are values (nil, Err), never exceptions.
local Provider = {}

Provider.REQUIRED = {
    "id",
    "title",
    "badge",
    "account",
    "library",
    "search",
    "book",
    "open",
    "pull_position",
    "push_position",
}

Provider.CAPABILITIES = {
    "showcase",
    "notes",
    "shelves",
    "serials",
    "upload",
    "mark_finished",
    "remove_from_library",
    "add_to_library",
    "search_kinds",
}

function Provider.check(p)
    if type(p) ~= "table" then
        return false, { "provider" }
    end
    local missing = {}
    for _, k in ipairs(Provider.REQUIRED) do
        if p[k] == nil then
            missing[#missing + 1] = k
        end
    end
    if #missing > 0 then
        return false, missing
    end
    return true
end

function Provider.can(p, capability)
    return p.capabilities ~= nil and p.capabilities[capability] ~= nil
end

return Provider
