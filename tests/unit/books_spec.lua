local Books = require("lacet.app.books")
local App = require("lacet.app.app")
local Providers = require("lacet.app.providers")
local Err = require("lacet.core.err")
local Jobs = require("lacet.infra.jobs")
local JobsSync = require("lacet.infra.jobs_sync")
local Store = require("lacet.infra.store")
local Json = require("lacet.core.json")
local Clock = require("support.clock")
local fixtures = require("support.fixtures")
local tmp = require("support.tmp")
local codec = require("support.json")

local BOOK =
    { ref = "yandex:book-01", provider = "yandex", id = "book-01", title = "Маяк", kind = "book" }

-- A service whose book is the test book; opts.fail = { [path] = Err }, opts.all = Err.
local function service(opts)
    opts = opts or {}
    local p = {
        id = "yandex",
        title = "Яндекс Книги",
        badge = "Я",
        capabilities = {},
        calls = {},
        describes = 0,
    }
    function p.account()
        return {
            state = function()
                return "signed_in"
            end,
        }
    end
    function p.open(id, state)
        p.opened_with = state
        local src = { kind = "parts" }
        function src.describe()
            p.describes = p.describes + 1
            if opts.all or opts.describe then
                return nil, opts.all or opts.describe
            end
            return {
                container = fixtures.read("yandex/book-01/META-INF/container.xml"),
                opf = (opts.opf or function(x)
                    return x
                end)(fixtures.read("yandex/book-01/OEBPS/content.opf")),
                ncx = fixtures.read("yandex/book-01/OEBPS/toc.ncx"),
                state = { document = "doc-" .. id },
            }
        end
        function src.fetch(path)
            p.calls[#p.calls + 1] = path
            local fail = opts.all or (opts.fail or {})[path]
            if fail then
                return nil, fail
            end
            if (opts.extra or {})[path] then
                return opts.extra[path]
            end
            return fixtures.read("yandex/book-01/" .. path)
        end
        return src
    end
    for _, f in ipairs({ "library", "search", "book", "pull_position", "push_position" }) do
        p[f] = function()
            return nil, Err.new("invalid", "no")
        end
    end
    return p
end

local function make(p, dir)
    local clock = Clock.new()
    local providers = Providers.new()
    providers:register(p)
    local app = App.new({
        scheduler = clock,
        clock = clock,
        jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock }),
        store = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = Json.new(codec) }),
        providers = providers,
    })
    dir = dir or tmp.dir()
    local books = Books.new({ app = app, dir = dir, fs = tmp.fs(), json = Json.new(codec) })
    return books, clock, app, dir
end

-- name -> content of an EPUB, read by Python's zipfile.
local function unzip(file)
    local py = "import zipfile,json,sys; z=zipfile.ZipFile(sys.argv[1]); "
        .. "print(json.dumps({n: z.read(n).decode('utf-8','replace') for n in z.namelist()}))"
    local p = io.popen('python3 -c "' .. py .. "\" '" .. file .. "'")
    local out = p:read("*a")
    p:close()
    return codec.decode(out)
end

local function open(books, clock, book)
    local got = {}
    books:open(book or BOOK, function(file, err)
        got.file, got.err = file, err
        got.stubs = books:stubs((book or BOOK).ref)
    end)
    clock:advance(1)
    return got
end

describe("Books", function()
    it("test_open_builds_with_stubs", function()
        local p = service()
        local books, clock = make(p)
        local got = open(books, clock)
        expect(got.err):to_be_nil()
        expect(got.file:match("/yandex/book%-01/book%.epub$") ~= nil):to_be(true)
        -- Past the cover page to the first one with text; its style came along.
        expect(p.calls):to_equal({
            "OEBPS/Text/cover.xhtml",
            "OEBPS/Text/ch 1.xhtml",
            "OEBPS/Styles/style.css",
            -- then the rest, in a job of its own
            "OEBPS/Images/cover.png",
            "OEBPS/Text/ch2.xhtml",
            "OEBPS/Text/ch3.xhtml",
            "OEBPS/Text/ch4.xhtml",
            "OEBPS/Text/ch5.xhtml",
            "OEBPS/Images/map.png",
        })
        expect(got.stubs):to_equal({
            [3] = "OEBPS/Text/ch2.xhtml",
            [5] = "OEBPS/Text/ch3.xhtml",
            [6] = "OEBPS/Text/ch4.xhtml",
            [7] = "OEBPS/Text/ch5.xhtml",
        })
        local z = unzip(got.file)
        expect(z["OEBPS/Text/ch 1.xhtml"]:find("ветер пах солью", 1, true) ~= nil):to_be(true)
        expect(z["OEBPS/Text/ch2.xhtml"]:find("Глава загружается", 1, true) ~= nil):to_be(
            true
        )
        expect(z["OEBPS/content.opf"]):to_be(fixtures.read("yandex/book-01/OEBPS/content.opf"))
        expect(z["mimetype"]):to_be("application/epub+zip")
    end)

    it("the rest arrives: announced, the whole book waits in book.epub.next until swapped", function()
        local p = service()
        local books, clock, app = make(p)
        local events = {}
        for _, name in ipairs({ "book_parts", "book_whole" }) do
            app.events:on(name, function(ref)
                events[#events + 1] = name .. ":" .. ref
            end)
        end
        open(books, clock)
        clock:advance(2)
        expect(books:whole(BOOK.ref)):to_be(true)
        expect(events[#events]):to_be("book_whole:yandex:book-01")
        expect(#events >= 2):to_be(true)
        expect(books:stubs(BOOK.ref)[3] ~= nil):to_be(true) -- the open book is untouched
        expect(books:swap(BOOK.ref)):to_equal({})
        expect(books:stubs(BOOK.ref)):to_equal({})
        local z = unzip(books:file(BOOK.ref))
        expect(z["OEBPS/Text/ch5.xhtml"]:find("Последняя строка книги", 1, true) ~= nil):to_be(
            true
        )
    end)

    it("test_whole_book_opens_offline", function()
        local dir = tmp.dir()
        local first, fclock = make(service(), dir)
        open(first, fclock)
        fclock:advance(2)
        local offline = service({ all = Err.new("network", "no route") })
        local books, clock, app = make(offline, dir)
        local submitted = 0
        local submit = app.jobs.submit
        app.jobs.submit = function(...)
            submitted = submitted + 1
            return submit(...)
        end
        local got = open(books, clock)
        expect(got.err):to_be_nil()
        expect(got.stubs):to_equal({})
        expect(#offline.calls + offline.describes):to_be(0)
        expect(
            unzip(got.file)["OEBPS/Text/ch5.xhtml"]:find("Последняя строка", 1, true) ~= nil
        ):to_be(true)
        expect(submitted <= 1):to_be(true) -- at most a local rebuild, never the network
    end)

    it("test_rest_tolerates_missing", function()
        local p = service({
            fail = {
                ["OEBPS/Text/ch3.xhtml"] = Err.new("not_found", "404"),
                ["OEBPS/Text/ch4.xhtml"] = Err.new("network", "reset"),
            },
        })
        local books, clock = make(p)
        open(books, clock)
        clock:advance(2)
        local seen = {}
        for _, c in ipairs(p.calls) do
            seen[c] = true
        end
        expect(seen["OEBPS/Text/ch5.xhtml"]):to_be(true)
        expect(seen["OEBPS/Images/map.png"]):to_be(true)
        expect(books:whole(BOOK.ref)):to_be(false) -- ch4 may still come
    end)

    it("five failures in a row stop the rest; auth stops it at once", function()
        for _, case in ipairs({ { Err.new("network", "down"), 5 }, { Err.new("auth", "expired"), 1 } }) do
            local fail = {}
            for _, path in ipairs({
                "OEBPS/Images/cover.png",
                "OEBPS/Text/ch2.xhtml",
                "OEBPS/Text/ch3.xhtml",
                "OEBPS/Text/ch4.xhtml",
                "OEBPS/Text/ch5.xhtml",
                "OEBPS/Images/map.png",
            }) do
                fail[path] = case[1]
            end
            local p = service({ fail = fail })
            local books, clock = make(p)
            open(books, clock)
            clock:advance(2)
            expect(#p.calls):to_be(3 + case[2])
        end
    end)

    it("test_rest_order", function()
        local p = service()
        local books, clock = make(p)
        open(books, clock)
        clock:advance(2)
        local rest = {}
        for i = 4, #p.calls do
            rest[#rest + 1] = p.calls[i]
        end
        expect(rest):to_equal({
            "OEBPS/Images/cover.png",
            "OEBPS/Text/ch2.xhtml",
            "OEBPS/Text/ch3.xhtml",
            "OEBPS/Text/ch4.xhtml",
            "OEBPS/Text/ch5.xhtml",
            "OEBPS/Images/map.png",
        })
    end)

    it("test_denied_is_value", function()
        local p = service({ describe = Err.new("denied", "HTTP 403") })
        local books, clock = make(p)
        local got = open(books, clock)
        expect(got.file):to_be_nil()
        expect(got.err.kind):to_be("denied")
        expect(books:whole(BOOK.ref)):to_be(false)
    end)

    it("test_reopen_reuses_parts", function()
        local dir = tmp.dir()
        local p = service({ fail = { ["OEBPS/Text/ch4.xhtml"] = Err.new("network", "reset") } })
        local books, clock = make(p, dir)
        open(books, clock)
        clock:advance(2)
        local again = service()
        local books2, clock2 = make(again, dir)
        local got = open(books2, clock2)
        clock2:advance(2)
        expect(got.err):to_be_nil()
        expect(again.describes):to_be(0)
        expect(again.opened_with):to_equal({ document = "doc-book-01" })
        expect(again.calls):to_equal({ "OEBPS/Text/ch4.xhtml" })
        expect(books2:whole(BOOK.ref)):to_be(true)
    end)

    it("test_one_job_per_book", function()
        local p = service()
        local books, clock = make(p)
        local answers = 0
        for _ = 1, 2 do
            books:open(BOOK, function(file)
                if file then
                    answers = answers + 1
                end
            end)
        end
        clock:advance(1)
        expect(answers):to_be(2)
        expect(p.describes):to_be(1)
    end)

    it("knows its own files: the book of a file, what it is made of", function()
        local books, clock = make(service())
        open(books, clock)
        local file = books:file(BOOK.ref)
        expect(books:ref_of(file)):to_be(BOOK.ref)
        expect(books:ref_of("/somewhere/else/book.epub")):to_be_nil()
        expect(books:ref_of(nil)):to_be_nil()
        local meta = books:meta(BOOK.ref)
        expect(meta.target):to_be(2)
        expect(meta.spine[4]):to_be("OEBPS/Images/map.png")
    end)

    it("builds of one book never overlap: one asked for during another waits for it", function()
        local p = service()
        local books, clock, app = make(p)
        open(books, clock)
        clock:advance(2)
        local names, submit = {}, app.jobs.submit
        app.jobs.submit = function(jobs, spec)
            names[#names + 1] = spec.name
            return submit(jobs, spec)
        end
        local heard = 0
        books:rebuild(BOOK.ref, function()
            heard = heard + 1
        end)
        books:rebuild(BOOK.ref, function()
            heard = heard + 1
        end)
        expect(names):to_equal({ "book.build.yandex:book-01" })
        clock:advance(1)
        clock:advance(1)
        expect(heard):to_be(2)
        expect(names):to_equal({ "book.build.yandex:book-01", "book.build.yandex:book-01" })
    end)

    it("the rest job does not build: the app builds after it, in the same queue", function()
        local p = service()
        local books, clock, app = make(p)
        local names, submit = {}, app.jobs.submit
        app.jobs.submit = function(jobs, spec)
            names[#names + 1] = spec.name
            return submit(jobs, spec)
        end
        open(books, clock)
        clock:advance(2)
        expect(names):to_equal({
            "book.open.yandex:book-01",
            "book.rest.yandex:book-01",
            "book.build.yandex:book-01",
        })
        expect(books:swap(BOOK.ref)):to_equal({})
    end)

    it("swap without a newer build changes nothing and says so", function()
        local down = Err.new("network", "down")
        local fail = {}
        for _, path in ipairs({ "OEBPS/Images/cover.png", "OEBPS/Text/ch2.xhtml", "OEBPS/Text/ch3.xhtml" }) do
            fail[path] = down
        end
        fail["OEBPS/Text/ch4.xhtml"], fail["OEBPS/Text/ch5.xhtml"] = down, down
        local books, clock = make(service({ fail = fail }))
        open(books, clock)
        local stubs, swapped = books:swap(BOOK.ref)
        expect(swapped):to_be(false)
        expect(stubs[3]):to_be("OEBPS/Text/ch2.xhtml")
    end)

    it("a chapter the service did not have is not «whole», and is asked for again next time", function()
        local p = service({ fail = { ["OEBPS/Text/ch3.xhtml"] = Err.new("not_found", "404") } })
        local books, clock = make(p)
        open(books, clock)
        clock:advance(2)
        expect(books:whole(BOOK.ref)):to_be(false)
        books:rest(BOOK.ref)
        clock:advance(2)
        local asked = 0
        for _, c in ipairs(p.calls) do
            asked = asked + (c == "OEBPS/Text/ch3.xhtml" and 1 or 0)
        end
        expect(asked):to_be(2)
    end)

    it("a picture the service did not have: the book is whole without it, not asked for again", function()
        local dir = tmp.dir()
        local p = service({ fail = { ["OEBPS/Images/map.png"] = Err.new("not_found", "404") } })
        local books, clock = make(p, dir)
        open(books, clock)
        clock:advance(2)
        expect(books:whole(BOOK.ref)):to_be(true)
        local again = service({ fail = { ["OEBPS/Images/map.png"] = Err.new("not_found", "404") } })
        local books2, clock2 = make(again, dir)
        local got = open(books2, clock2)
        expect(got.err):to_be_nil()
        expect(again.calls):to_equal({})
    end)

    it("opening reports each file, so a slow first chapter is not cut off by the job's timeout", function()
        local books = make(service())
        local reports = 0
        assert(books:prepare(BOOK, function()
            reports = reports + 1
        end))
        expect(reports >= 3):to_be(true) -- the description, the cover page, chapter 1, its style
    end)
end)

-- A book that is one file (LitRes, FB3). The service's file for a version is "FB3:<version>";
-- "unzipping" it gives the fixture book (version 90012: the new edition, one paragraph more at
-- the start of chapter 5).
local FIX = "litres/book/"
local NEW_P = "<subtitle>* * *</subtitle>\n<p>Абзац нового издания.</p>"

local function file_book(extra)
    local b = {
        ref = "litres:9001",
        provider = "litres",
        id = "9001",
        title = "Проверочная книга",
        kind = "book",
        access = "subscription",
        extra = { release_file_id = 90011 },
    }
    for k, v in pairs(extra or {}) do
        b[k] = v
    end
    return b
end

local function file_service(opts)
    opts = opts or {}
    local p = { id = "litres", title = "Литрес", badge = "Л", capabilities = {}, calls = {} }
    function p.account()
        return {
            state = function()
                return "signed_in"
            end,
        }
    end
    function p.open(_, state)
        local src = { kind = "file", format = "fb3", version = state and state.release_file_id }
        function src.fetch()
            p.calls[#p.calls + 1] = src.version
            if opts.fail and opts.fail[src.version] then
                return nil, opts.fail[src.version]
            end
            return "FB3:" .. tostring(src.version)
        end
        return src
    end
    for _, f in ipairs({ "library", "search", "book", "pull_position", "push_position" }) do
        p[f] = function()
            return nil, Err.new("invalid", "no")
        end
    end
    return p
end

local function fake_unzip(fs)
    return function(path, name)
        local data = fs:read(path)
        if not (data and data:match("^FB3:")) then
            return nil, Err.new("invalid", "not an archive")
        end
        local body = fixtures.read(FIX .. name)
        if name == "fb3/body.xml" and data == "FB3:90012" then
            body = body:gsub("<subtitle>%* %* %*</subtitle>", NEW_P, 1)
        end
        return body
    end
end

local function make_file(p, dir)
    local _, clock, app
    _, clock, app, dir = make(p, dir)
    local fs = tmp.fs()
    local books = Books.new({ app = app, dir = dir, fs = fs, json = Json.new(codec), unzip = fake_unzip(fs) })
    return books, clock, app, dir, fs
end

describe("Books of one file", function()
    local Path = require("lacet.core.fb3.path")

    it("test_file_book_downloads_and_indexes", function()
        local p = file_service()
        local books, clock, _, _, fs = make_file(p)
        local got = open(books, clock, file_book())
        expect(got.err):to_be_nil()
        expect(got.file:match("/litres/9001/book%.fb3$") ~= nil):to_be(true)
        expect(fs:read(got.file)):to_be("FB3:90011")
        expect(p.calls):to_equal({ 90011 })
        local ref = "litres:9001"
        expect(books:file(ref)):to_be(got.file)
        expect(books:ref_of(got.file)):to_be(ref)
        expect(books:meta(ref)):to_equal({
            format = "file",
            provider = "litres",
            id = "9001",
            version = 90011,
            ext = "fb3",
        })
        expect(books:stubs(ref)):to_equal({})
        expect(books:whole(ref)):to_be(true)
        local index = assert(books:index(ref))
        expect(Path.to_xpointer(index, "/1/5/3/41/1.0")):to_be(
            "/FictionBook/body[1]/section[4]/section[2]/p[38]/text().0"
        )
    end)

    it("test_file_book_opens_offline", function()
        local p = file_service()
        local books, clock = make_file(p)
        open(books, clock, file_book())
        p.fail = nil
        local offline = file_service({ fail = { [90011] = Err.new("network", "offline") } })
        local again, clock2 = make_file(offline, books.dir)
        local got = open(again, clock2, file_book())
        expect(got.err):to_be_nil()
        expect(got.file:match("book%.fb3$") ~= nil):to_be(true)
        expect(offline.calls):to_equal({})
    end)

    it("test_new_edition_on_open", function()
        local p = file_service()
        local books, clock, _, _, fs = make_file(p)
        open(books, clock, file_book())
        local got = open(books, clock, file_book({ extra = { release_file_id = 90012 } }))
        expect(got.err):to_be_nil()
        expect(p.calls):to_equal({ 90011, 90012 })
        expect(fs:read(got.file)):to_be("FB3:90012")
        expect(books:meta("litres:9001").version):to_be(90012)
        -- the index is the new edition's: chapter 5's paragraphs moved one on
        expect(Path.to_xpointer(books:index("litres:9001"), "/1/5/3/42/1.0")):to_be(
            "/FictionBook/body[1]/section[4]/section[2]/p[39]/text().0"
        )
        expect(books:previous("litres:9001")):to_be(90011)
        -- the reader has dealt with it: the mark goes, the rest stays
        books:forget_previous("litres:9001")
        expect(books:previous("litres:9001")):to_be_nil()
        expect(books:meta("litres:9001").version):to_be(90012)
    end)

    it("test_new_edition_fails_keeps_old", function()
        local p = file_service({ fail = { [90012] = Err.new("network", "offline") } })
        local books, clock, _, _, fs = make_file(p)
        open(books, clock, file_book())
        local got = open(books, clock, file_book({ extra = { release_file_id = 90012 } }))
        expect(got.err):to_be_nil()
        expect(fs:read(got.file)):to_be("FB3:90011")
        expect(books:meta("litres:9001").version):to_be(90011)
        expect(books:index("litres:9001")):to_be_truthy()
        expect(books:previous("litres:9001")):to_be_nil()
    end)

    -- A power cut at any rename of a new edition's install: the next start (offline) opens a
    -- file whose index and version are its own, the old edition's or the new one's.
    for _, cut in ipairs({ "/install.json", "/book.fb3", "/fb3index.json", "/book.json" }) do
        it("a power cut at " .. cut .. " leaves a file, its index and its version together", function()
            local p = file_service()
            local books, clock = make_file(p)
            open(books, clock, file_book())
            local fs = tmp.fs()
            local rename = fs.rename
            fs.rename = function(self, from, to)
                if to:sub(-#cut) == cut then
                    error("power cut")
                end
                return rename(self, from, to)
            end
            local cutting = Books.new({
                app = books.app,
                dir = books.dir,
                fs = fs,
                json = Json.new(codec),
                unzip = fake_unzip(fs),
            })
            open(cutting, clock, file_book({ extra = { release_file_id = 90012 } }))

            local offline = file_service({ fail = { [90012] = Err.new("network", "offline") } })
            local again, clock2, _, _, fs2 = make_file(offline, books.dir)
            local got = open(again, clock2, file_book({ extra = { release_file_id = 90012 } }))
            expect(got.err):to_be_nil()
            local ref = "litres:9001"
            local content = fs2:read(got.file)
            local index = again:index(ref)
            if content == "FB3:90012" then
                expect(again:meta(ref).version):to_be(90012)
                expect(Path.to_xpointer(index, "/1/5/3/42/1.0")):to_be(
                    "/FictionBook/body[1]/section[4]/section[2]/p[39]/text().0"
                )
            else
                expect(content):to_be("FB3:90011")
                expect(again:meta(ref).version):to_be(90011)
                expect(Path.to_xpointer(index, "/1/5/3/41/1.0")):to_be(
                    "/FictionBook/body[1]/section[4]/section[2]/p[38]/text().0"
                )
            end
        end)
    end

    -- Covers ask whether a book is here whole on every paint, several times a cover.
    it("whole() answers without reading book.json", function()
        local p = file_service()
        local books, clock, _, _, fs = make_file(p)
        open(books, clock, file_book())
        local read, reads = fs.read, 0
        fs.read = function(self, path)
            if path:match("/book%.json$") then
                reads = reads + 1
            end
            return read(self, path)
        end
        expect(books:whole("litres:9001")):to_be(true)
        expect(books:whole("litres:9002")):to_be(false)
        expect(reads):to_be(0)
    end)

    it("test_unavailable_not_downloaded_denied", function()
        local p = file_service()
        local books, clock = make_file(p)
        local got = open(books, clock, file_book({ access = "unavailable" }))
        expect(got.file):to_be_nil()
        expect(got.err.kind):to_be("denied")
        expect(p.calls):to_equal({})
    end)

    it("test_unavailable_downloaded_opens_without_network", function()
        local p = file_service()
        local books, clock = make_file(p)
        open(books, clock, file_book())
        local got =
            open(books, clock, file_book({ access = "unavailable", extra = { release_file_id = 90012 } }))
        expect(got.err):to_be_nil()
        expect(got.file:match("book%.fb3$") ~= nil):to_be(true)
        expect(p.calls):to_equal({ 90011 })
    end)

    it("a failed first download leaves nothing behind", function()
        local p = file_service({ fail = { [90011] = Err.new("denied", "HTTP 403") } })
        local books, clock, _, dir, fs = make_file(p)
        local got = open(books, clock, file_book())
        expect(got.err.kind):to_be("denied")
        expect(books:meta("litres:9001")):to_be_nil()
        expect(fs:exists(dir .. "/litres/9001/book.fb3")):to_be(false)
    end)

    it("a file that is not an FB3 is an error, and leaves the old one", function()
        local p = file_service()
        local books, clock, _, _, fs = make_file(p)
        open(books, clock, file_book())
        p.open = function()
            return {
                kind = "file",
                format = "fb3",
                version = 90012,
                fetch = function()
                    return "<html>not a book</html>"
                end,
            }
        end
        local got = open(books, clock, file_book({ extra = { release_file_id = 90012 } }))
        expect(fs:read(got.file)):to_be("FB3:90011")
        expect(books:meta("litres:9001").version):to_be(90011)
    end)

    it("the download may take its full five minutes: the job is not cut off sooner", function()
        local p = file_service()
        local books, clock, app = make_file(p)
        local submit, timeout = app.jobs.submit, nil
        app.jobs.submit = function(jobs, spec)
            timeout = spec.timeout
            return submit(jobs, spec)
        end
        open(books, clock, file_book())
        expect(timeout >= 330):to_be(true)
    end)
end)

-- Opening a book whole: the waiting screen's side (ui/screens/reading.lua).
local function whole(books, clock, book, opts)
    opts = opts or {}
    local got = { progress = {}, partials = 0, seq = {} }
    local handle
    handle = books:open_whole(book or BOOK, {
        progress = function(d, t)
            got.progress[#got.progress + 1] = d .. "/" .. t
        end,
        partial = function(f)
            got.partials = got.partials + 1
            got.partial = f
            got.seq[#got.seq + 1] = "partial"
            if opts.stop_at_partial then
                handle.stop()
            end
        end,
        done = function(f)
            got.file = f
            got.stubs_at_done = books:stubs((book or BOOK).ref)
            got.seq[#got.seq + 1] = "done"
        end,
        failed = function(e, f)
            got.err, got.failed_partial = e, f
            got.seq[#got.seq + 1] = "failed"
        end,
    })
    clock:advance(opts.seconds or 3)
    return got, handle
end

describe("Books open whole", function()
    it("whole_book_done_without_jobs", function()
        local p = service()
        local books, clock, app = make(p)
        whole(books, clock)
        local submitted = 0
        local submit = app.jobs.submit
        app.jobs.submit = function(...)
            submitted = submitted + 1
            return submit(...)
        end
        local got = whole(books, clock)
        expect(got.file):to_be(books:file(BOOK.ref))
        expect(got.partials):to_be(0)
        expect(submitted):to_be(0)
    end)

    it("waits_for_the_whole_book", function()
        local p = service()
        local books, clock = make(p)
        local got = whole(books, clock)
        expect(got.err):to_be_nil()
        expect(got.seq):to_equal({ "partial", "done" })
        expect(got.file):to_be(books:file(BOOK.ref))
        expect(got.stubs_at_done):to_equal({})
        expect(books:whole(BOOK.ref)):to_be(true)
        local done, total = books:progress(BOOK.ref)
        expect(done):to_be(total)
        expect(got.progress[#got.progress]):to_be(total .. "/" .. total)
        expect(#got.progress >= 2):to_be(true)
        local z = unzip(got.file)
        expect(z["OEBPS/Text/ch5.xhtml"]:find("Последняя строка книги", 1, true) ~= nil):to_be(
            true
        )
    end)

    it("stop_keeps_downloading", function()
        local books, clock = make(service())
        local got = whole(books, clock, nil, { stop_at_partial = true })
        expect(got.seq):to_equal({ "partial" })
        expect(books:whole(BOOK.ref)):to_be(true)
    end)

    it("failure_after_partial", function()
        local opts = { fail = { ["OEBPS/Text/ch4.xhtml"] = Err.new("network", "offline") } }
        local books, clock = make(service(opts))
        local got = whole(books, clock)
        expect(got.seq):to_equal({ "partial", "failed" })
        expect(got.err.kind):to_be("network")
        expect(got.failed_partial):to_be(books:file(BOOK.ref))
        expect(books:whole(BOOK.ref)):to_be(false)
        opts.fail = nil
        local again = whole(books, clock)
        expect(again.seq[#again.seq]):to_be("done")
        expect(again.stubs_at_done):to_equal({})
    end)

    it("failure_before_anything", function()
        local books, clock = make(service({ describe = Err.new("denied", "no") }))
        local got = whole(books, clock)
        expect(got.seq):to_equal({ "failed" })
        expect(got.err.kind):to_be("denied")
        expect(got.failed_partial):to_be_nil()
    end)

    it("file_book", function()
        local books, clock, _, _, fs = make_file(file_service())
        local got = whole(books, clock, file_book())
        expect(got.seq):to_equal({ "done" })
        expect(fs:read(got.file)):to_be("FB3:90011")
    end)
end)

describe("Books ready", function()
    it("a book in parts is ready once whole", function()
        local books, clock = make(service())
        expect(books:ready(BOOK)):to_be(false)
        whole(books, clock)
        expect(books:ready(BOOK)):to_be(true)
    end)

    it("a one-file book is ready in the edition the library names", function()
        local books, clock = make_file(file_service())
        expect(books:ready(file_book())):to_be(false)
        open(books, clock, file_book())
        expect(books:ready(file_book())):to_be(true)
        expect(books:ready(file_book({ extra = { release_file_id = 90012 } }))):to_be(false)
        expect(books:ready(file_book({ access = "unavailable", extra = { release_file_id = 90012 } }))):to_be(
            true
        )
    end)
end)

describe("Books builds", function()
    it("a rebuild does not count the parts' CRC again", function()
        local Zip = require("lacet.core.epub.zip")
        local Assemble = require("lacet.core.epub.assemble")
        local books, clock = make(service())
        whole(books, clock)
        local meta = books:meta(BOOK.ref)
        local base = books:base(BOOK.ref)
        local plan = Assemble.plan(meta, function(path)
            return books:has(base, path)
        end)
        local made = 0
        for _, e in ipairs(plan.entries) do
            made = made + (e.from and 0 or 1)
        end
        local crc32, counted = Zip.crc32, 0
        Zip.crc32 = function(data)
            counted = counted + 1
            return crc32(data)
        end
        books:build(base, meta, "book.epub.next", "next.json")
        Zip.crc32 = crc32
        expect(counted):to_be(made)
        local z = unzip(base .. "/book.epub.next")
        expect(z["OEBPS/Text/ch5.xhtml"]:find("Последняя строка книги", 1, true) ~= nil):to_be(
            true
        )
    end)
end)

-- Two chapters more after ch5: one with a name FAT32 refuses, one that differs from ch5 in case only.
local function odd_opf(opf)
    opf = opf:gsub(
        "</manifest>",
        '<item id="odd1" href="Text/a%%3Ab.xhtml" media-type="application/xhtml+xml"/>'
            .. '<item id="odd2" href="Text/CH5.xhtml" media-type="application/xhtml+xml"/></manifest>'
    )
    return (opf:gsub("</spine>", '<itemref idref="odd1"/><itemref idref="odd2"/></spine>'))
end

local ODD = "<html><body><p>Странное имя</p></body></html>"

describe("Books robustness", function()
    it("a part with a name FAT32 refuses is kept under an escaped name", function()
        local p = service({
            opf = odd_opf,
            extra = { ["OEBPS/Text/a:b.xhtml"] = ODD, ["OEBPS/Text/CH5.xhtml"] = ODD },
        })
        local books, clock = make(p)
        local got = whole(books, clock)
        expect(got.seq[#got.seq]):to_be("done")
        expect(books:read_part(BOOK.ref, "OEBPS/Text/a:b.xhtml")):to_be(ODD)
        expect(tmp.read(books:base(BOOK.ref) .. "/parts/OEBPS/Text/a%3Ab.xhtml")):to_be(ODD)
    end)

    it("a part whose name differs from another in case only is not fetched, and not waited for", function()
        local p = service({
            opf = odd_opf,
            extra = { ["OEBPS/Text/a:b.xhtml"] = ODD, ["OEBPS/Text/CH5.xhtml"] = ODD },
        })
        local books, clock = make(p)
        local got = whole(books, clock)
        expect(got.seq[#got.seq]):to_be("done")
        for _, c in ipairs(p.calls) do
            expect(c ~= "OEBPS/Text/CH5.xhtml"):to_be(true)
        end
        expect(
            books
                :read_part(BOOK.ref, "OEBPS/Text/ch5.xhtml")
                :find("Последняя строка книги", 1, true) ~= nil
        ):to_be(true)
    end)

    it("a part that cannot be saved does not stop the rest", function()
        local p = service()
        local books, clock = make(p)
        local write = books.fs.write
        books.fs.write = function(self, path, data)
            if path:find("ch3.xhtml.tmp", 1, true) then
                return nil, "disk full"
            end
            return write(self, path, data)
        end
        local got = whole(books, clock)
        expect(got.seq[#got.seq]):to_be("failed")
        expect(got.err.kind):to_be("io")
        expect(books:has(books:base(BOOK.ref), "OEBPS/Text/ch5.xhtml")):to_be(true)
    end)

    it("a build whose file does not close is a failure; the old book stays", function()
        local books, clock = make(service())
        whole(books, clock)
        local base, meta = books:base(BOOK.ref), books:meta(BOOK.ref)
        local before = tmp.read(base .. "/book.epub")
        local open_ = books.fs.open
        books.fs.open = function(self, path, mode)
            local f = open_(self, path, mode)
            return setmetatable({}, {
                __index = function(_, k)
                    if k == "close" then
                        return function()
                            f:close()
                            return nil, "I/O error"
                        end
                    end
                    return function(_, ...)
                        return f[k](f, ...)
                    end
                end,
            })
        end
        expect(pcall(books.build, books, base, meta, "book.epub", "epub.json")):to_be(false)
        books.fs.open = open_
        expect(tmp.read(base .. "/book.epub")):to_be(before)
    end)

    it("a whole book whose file is broken is built again on opening", function()
        local books, clock = make(service())
        whole(books, clock)
        local file = books:file(BOOK.ref)
        tmp.write(file, "not a zip at all")
        expect(books:ready(BOOK)):to_be(false)
        local got = whole(books, clock)
        expect(got.seq[#got.seq]):to_be("done")
        local z = unzip(got.file)
        expect(z["OEBPS/Text/ch5.xhtml"] ~= nil):to_be(true)
    end)

    it("the service asks to wait (429): the rest stops, goes on a minute later, the wait goes on", function()
        local opts = { fail = { ["OEBPS/Text/ch3.xhtml"] = Err.new("rate_limit", "HTTP 429") } }
        local p = service(opts)
        local books, clock = make(p)
        local got = whole(books, clock)
        expect(got.seq):to_equal({ "partial" }) -- no failure: still waiting
        local asked = #p.calls
        expect(p.calls[asked]):to_be("OEBPS/Text/ch3.xhtml") -- nothing after it this run
        opts.fail = nil
        clock:advance(30)
        expect(#p.calls):to_be(asked)
        clock:advance(31)
        expect(books:whole(BOOK.ref)):to_be(true)
        expect(got.seq):to_equal({ "partial", "done" })
    end)

    it("a chapter the service does not have: the failure says so, not «no network»", function()
        local p = service({ fail = { ["OEBPS/Text/ch4.xhtml"] = Err.new("not_found", "HTTP 404") } })
        local books, clock = make(p)
        local got = whole(books, clock)
        expect(got.seq[#got.seq]):to_be("failed")
        expect(got.err.kind):to_be("not_found")
    end)

    it("a description that cannot be saved: no book.json, the next opening starts over", function()
        local p = service()
        local books, clock = make(p)
        local write = books.fs.write
        books.fs.write = function(self, path, data)
            if path:find("content.opf.tmp", 1, true) then
                return nil, "disk full"
            end
            return write(self, path, data)
        end
        local got = whole(books, clock)
        expect(got.seq):to_equal({ "failed" })
        expect(got.err.kind):to_be("io")
        expect(tmp.read(books:base(BOOK.ref) .. "/book.json")):to_be_nil()
        books.fs.write = write
        local again = whole(books, clock)
        expect(again.seq[#again.seq]):to_be("done")
    end)

    it("two writes of one JSON file never share a temporary name", function()
        local books = make(service())
        local names = {}
        local write = books.fs.write
        books.fs.write = function(self, path, data)
            names[#names + 1] = path
            return write(self, path, data)
        end
        books:write_json(books:base(BOOK.ref) .. "/crc.json", { a = 1 })
        books:write_json(books:base(BOOK.ref) .. "/crc.json", { a = 2 })
        expect(#names):to_be(2)
        expect(names[1] ~= names[2]):to_be(true)
    end)

    it("a whole book with stubs left in its build, or a broken file, is not ready", function()
        local books, clock = make(service())
        whole(books, clock)
        expect(books:ready(BOOK)):to_be(true)
        local base = books:base(BOOK.ref)
        tmp.write(base .. "/epub.json", '{"stubs":[[3,"OEBPS/Text/ch2.xhtml"]]}')
        expect(books:ready(BOOK)):to_be(false)
        tmp.write(base .. "/epub.json", '{"stubs":[]}')
        expect(books:ready(BOOK)):to_be(true)
        tmp.write(books:file(BOOK.ref), "broken")
        expect(books:ready(BOOK)):to_be(false)
    end)
end)

describe("Books EPUB edges", function()
    it("a chapter's hrefs are entity-decoded", function()
        local html = '<link rel="stylesheet" href="../Styles/a&amp;b.css"/><img src="../Images/x&#38;y.png"/>'
        local got =
            Books.needs(html, "OEBPS/Text/ch.xhtml", { "OEBPS/Styles/a&b.css", "OEBPS/Images/x&y.png" })
        expect(got):to_equal({ "OEBPS/Styles/a&b.css", "OEBPS/Images/x&y.png" })
    end)

    it("the first chapters counted are documents, not the pictures between them", function()
        local function opf(x)
            x = x:gsub(
                "</manifest>",
                '<item id="blank" href="Text/blank.xhtml" media-type="application/xhtml+xml"/></manifest>'
            )
            -- cover, three pictures, a page with no text, then chapter 1
            return (
                x:gsub(
                    '<itemref idref="ch1"%s*/>',
                    string.rep('<itemref idref="map"/>', 3)
                        .. '<itemref idref="blank"/><itemref idref="ch1"/>',
                    1
                )
            )
        end
        local p = service({
            opf = opf,
            extra = { ["OEBPS/Text/blank.xhtml"] = "<html><body><p> </p></body></html>" },
        })
        local books, clock = make(p)
        open(books, clock)
        local meta = books:meta(BOOK.ref)
        expect(meta.spine[meta.target]):to_be("OEBPS/Text/ch 1.xhtml")
    end)

    it("a picture the service has not got is not asked for again on opening", function()
        local p = service()
        local books, clock = make(p)
        local base = books:base(BOOK.ref)
        os.execute("mkdir -p '" .. base .. "'")
        tmp.write(base .. "/missing.json", '{"OEBPS/Styles/style.css": true}')
        open(books, clock)
        for _, c in ipairs(p.calls) do
            expect(c ~= "OEBPS/Styles/style.css"):to_be(true)
        end
    end)
end)

describe("Books real paths", function()
    -- KOReader's history keeps the real path: a book opened from it is still ours.
    it("a book is known by its real path when the data dir is a link", function()
        local real = tmp.dir()
        local link = tmp.dir() .. "/link"
        os.execute("ln -s '" .. real .. "' '" .. link .. "'")
        local function realpath(path)
            local p = io.popen("readlink -f '" .. path .. "'")
            local out = p:read("*l")
            p:close()
            return out
        end
        local _, clock, app = make(service())
        local books =
            Books.new({ app = app, dir = link, fs = tmp.fs(), json = Json.new(codec), realpath = realpath })
        whole(books, clock)
        local file = books:file(BOOK.ref)
        expect(books:ref_of(file)):to_be(BOOK.ref)
        expect(books:ref_of(realpath(file))):to_be(BOOK.ref)
        expect(books:ref_of("/somewhere/else/book.epub")):to_be_nil()
    end)
end)

describe("Books FB3 index", function()
    it("an index of an older version is built again from the book", function()
        local Path = require("lacet.core.fb3.path")
        local books, clock = make_file(file_service())
        open(books, clock, file_book())
        local path = books:base("litres:9001") .. "/fb3index.json"
        tmp.write(path, '{"v":1,"t":"fb3-body","k":[]}')
        local index = assert(books:index("litres:9001"))
        expect(index.v):to_be(Path.VERSION)
        expect(Path.to_xpointer(index, "/1/5/3/41/1.0")):to_be(
            "/FictionBook/body[1]/section[4]/section[2]/p[38]/text().0"
        )
        expect(codec.decode(tmp.read(path)).v):to_be(Path.VERSION)
    end)
end)
