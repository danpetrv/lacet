local Session = require("lacet.reader.session")
local Events = require("lacet.core.events")

local META = {
    target = 2,
    spine = {
        "OEBPS/Text/cover.xhtml",
        "OEBPS/Text/ch 1.xhtml",
        "OEBPS/Text/ch2.xhtml",
        "OEBPS/Images/map.png",
        "OEBPS/Text/ch3.xhtml",
    },
    docs = {
        ["OEBPS/Text/cover.xhtml"] = true,
        ["OEBPS/Text/ch 1.xhtml"] = true,
        ["OEBPS/Text/ch2.xhtml"] = true,
        ["OEBPS/Text/ch3.xhtml"] = true,
    },
}

-- A reader stand-in: where it is, what it was told.
local function fake_ui(xp, saved, exists)
    local ui = { went = {}, reloads = 0 }
    ui.document = {
        file = "/data/books/yandex/b/book.epub",
        getXPointer = function()
            return ui.xp
        end,
        isXPointerInDocument = function(_, x)
            return exists ~= false and x ~= nil
        end,
    }
    ui.xp = xp
    ui.doc_settings = {
        readSetting = function(_, key)
            return key == "last_xpointer" and saved or nil
        end,
    }
    ui.rolling = {
        onGotoXPointer = function(_, x)
            ui.went[#ui.went + 1] = x
            ui.xp = x
        end,
    }
    function ui:reloadDocument(after_close)
        self.reloads = self.reloads + 1
        self.closed_first = true
        if after_close then
            after_close(self.document.file)
        end
    end
    return ui
end

local function fake_app(opts)
    local app = { events = Events.new(), rest_started = 0, swapped = 0, rebuilt = 0, ticks = {} }
    -- What waits for the next tick runs at once, unless a test holds it.
    app.scheduler = {
        next_tick = function(_, fn)
            if app.hold then
                app.ticks[#app.ticks + 1] = fn
            else
                fn()
            end
        end,
    }
    app.books = {
        ref_of = function()
            return "yandex:b"
        end,
        meta = function()
            return META
        end,
        stubs = function()
            return opts.stubs or {}
        end,
        whole = function()
            return opts.whole == true
        end,
        arrived = function(_, _, path)
            return (opts.arrived or {})[path] == true
        end,
        rest = function()
            app.rest_started = app.rest_started + 1
        end,
        rebuild = function(_, _, cb)
            app.rebuilt = app.rebuilt + 1
            cb({})
        end,
        -- What the newer build would bring, without putting it in.
        next_stubs = function()
            if app.rebuilt == 0 and not opts.whole then
                return opts.stubs or {}, false
            end
            return {}, true
        end,
        -- A newer build is there once one was made (or the book is whole: the rest made one).
        swap = function()
            app.swapped_while_open = app.swapped_while_open or (app.ui_ref and not app.ui_ref.closed_first)
            if app.rebuilt == 0 and not opts.whole then
                return opts.stubs or {}, false
            end
            app.swapped = app.swapped + 1
            return {}, true
        end,
    }
    return app
end

describe("Reader session", function()
    -- Seen in KOReader v2026.07.1: a picture in the spine is a DocFragment of its own.
    it("DocFragments count every itemref of the spine, pictures too", function()
        -- The fragment of a spine item is its place in the spine: no map in between.
        expect(Session.fragments):to_be_nil()
        local s = Session.attach(fake_ui("/body/DocFragment[2]", "/body/DocFragment[2]"), fake_app({}))
        expect(s:fragment_of("OEBPS/Text/ch3.xhtml")):to_be(5)
        expect(s:fragment_of("OEBPS/Images/map.png")):to_be(4)
    end)

    it("a book new on this Kindle opens at its first chapter with text", function()
        local ui = fake_ui("/body/DocFragment[1]/body/div", nil)
        local s = Session.attach(ui, fake_app({ whole = true }))
        expect(ui.went):to_equal({ "/body/DocFragment[2]" })
        expect(s:fragment_of("OEBPS/Text/ch3.xhtml")):to_be(5)
    end)

    it("a place that is gone after a reload: the start of the same chapter", function()
        local ui = fake_ui("/body/DocFragment[1]", "/body/DocFragment[3]/body/p[7]/text().12", false)
        Session.attach(ui, fake_app({ whole = true }))
        expect(ui.went):to_equal({ "/body/DocFragment[3]" })
        local kept = fake_ui("/body/DocFragment[3]/body/p[2]", "/body/DocFragment[3]/body/p[2]", true)
        Session.attach(kept, fake_app({ whole = true }))
        expect(kept.went):to_equal({})
    end)

    it("not whole: the rest is fetched while reading", function()
        local app = fake_app({ stubs = { [3] = "OEBPS/Text/ch2.xhtml" } })
        Session.attach(fake_ui("/body/DocFragment[2]", "/body/DocFragment[2]"), app)
        expect(app.rest_started):to_be(1)
    end)

    it("on a stub (or just before one) whose chapter has come: rebuilt and reloaded, once", function()
        local stubs = { [3] = "OEBPS/Text/ch2.xhtml", [5] = "OEBPS/Text/ch3.xhtml" }
        local app = fake_app({ stubs = stubs, arrived = { ["OEBPS/Text/ch2.xhtml"] = true } })
        local ui = fake_ui("/body/DocFragment[2]/body/p[1]", "/body/DocFragment[2]")
        local s = Session.attach(ui, app)
        s:check()
        expect(app.rebuilt):to_be(1)
        expect(app.swapped):to_be(1)
        expect(ui.reloads):to_be(1)
        s:check()
        expect(ui.reloads):to_be(1)
    end)

    it("the newer build goes in only once the reader has closed the document", function()
        local stubs = { [3] = "OEBPS/Text/ch2.xhtml" }
        local app = fake_app({ stubs = stubs, arrived = { ["OEBPS/Text/ch2.xhtml"] = true } })
        local ui = fake_ui("/body/DocFragment[2]/body/p[1]", "/body/DocFragment[2]")
        app.ui_ref = ui
        Session.attach(ui, app):check()
        expect(ui.reloads):to_be(1)
        expect(app.swapped):to_be(1)
        expect(app.swapped_while_open):to_be(false)
    end)

    it("a stub whose chapter has not come: nothing happens yet; it comes: reload", function()
        local arrived = {}
        local app = fake_app({ stubs = { [5] = "OEBPS/Text/ch3.xhtml" }, arrived = arrived })
        local ui = fake_ui("/body/DocFragment[4]/body/p[1]", "/body/DocFragment[4]")
        local s = Session.attach(ui, app)
        s:check()
        expect(ui.reloads):to_be(0)
        arrived["OEBPS/Text/ch3.xhtml"] = true
        app.events:emit("book_parts", "yandex:b")
        expect(ui.reloads):to_be(1)
        expect(s.closed):to_be(true)
    end)

    it("a whole book: swapped without a rebuild", function()
        local app = fake_app({
            stubs = { [5] = "OEBPS/Text/ch3.xhtml" },
            whole = true,
            arrived = { ["OEBPS/Text/ch3.xhtml"] = true },
        })
        local ui = fake_ui("/body/DocFragment[4]", "/body/DocFragment[4]")
        Session.attach(ui, app)
        app.events:emit("book_whole", "yandex:b")
        expect(app.rebuilt):to_be(0)
        expect(app.swapped):to_be(1)
        expect(ui.reloads):to_be(1)
    end)

    it("a file that is not one of the app's books: no session", function()
        local app = fake_app({})
        app.books.ref_of = function() end
        expect(Session.attach(fake_ui("/body/DocFragment[1]"), app)):to_be_nil()
    end)

    it("closed: events no longer reach it", function()
        local app = fake_app({
            stubs = { [5] = "OEBPS/Text/ch3.xhtml" },
            arrived = { ["OEBPS/Text/ch3.xhtml"] = true },
        })
        local ui = fake_ui("/body/DocFragment[4]", "/body/DocFragment[4]")
        local s = Session.attach(ui, app)
        s:close()
        app.events:emit("book_parts", "yandex:b")
        expect(ui.reloads):to_be(0)
    end)

    it("a stub that is still a stub after the swap: no reload, and no endless retries", function()
        local app = fake_app({
            stubs = { [5] = "OEBPS/Text/ch3.xhtml" },
            whole = true,
            arrived = { ["OEBPS/Text/ch3.xhtml"] = true },
        })
        -- The newer build has the chapter still a stub.
        app.books.next_stubs = function()
            return { [5] = "OEBPS/Text/ch3.xhtml" }, true
        end
        local ui = fake_ui("/body/DocFragment[5]", "/body/DocFragment[5]")
        local s = Session.attach(ui, app)
        s:check()
        s:check()
        expect(ui.reloads):to_be(0)
        expect(app.rebuilt):to_be(1)
    end)

    it("the network back or the Kindle awake: the rest goes on (not for a whole book)", function()
        local app = fake_app({ stubs = { [5] = "OEBPS/Text/ch3.xhtml" } })
        local s = Session.attach(fake_ui("/body/DocFragment[2]", "/body/DocFragment[2]"), app)
        expect(app.rest_started):to_be(1)
        app.events:emit("network")
        app.events:emit("resume")
        expect(app.rest_started):to_be(3)
        s:close()
        app.events:emit("network")
        expect(app.rest_started):to_be(3)
        local whole = fake_app({ whole = true })
        Session.attach(fake_ui("/body/DocFragment[2]", "/body/DocFragment[2]"), whole)
        whole.events:emit("network")
        expect(whole.rest_started):to_be(0)
    end)

    it(
        "the reload waits for the next tick: what asked for it finishes with the document still there",
        function()
            local app = fake_app({
                stubs = { [3] = "OEBPS/Text/ch2.xhtml" },
                arrived = { ["OEBPS/Text/ch2.xhtml"] = true },
            })
            app.hold = true
            local ui = fake_ui("/body/DocFragment[2]", "/body/DocFragment[2]")
            local s = Session.attach(ui, app)
            s:check()
            expect(ui.reloads):to_be(0)
            for _, fn in ipairs(app.ticks) do
                fn()
            end
            expect(ui.reloads):to_be(1)
        end
    )

    it("a book of one file: no stubs, nothing to fetch, nothing to swap", function()
        local ui = fake_ui("/FictionBook/body/section/p/text().0", "/FictionBook/body/section/p/text().0")
        ui.document.file = "/data/books/litres/9001/book.fb3"
        local app = fake_app({})
        app.books.meta = function()
            return { format = "file", provider = "litres", id = "9001", version = 90011, ext = "fb3" }
        end
        local s = Session.attach(ui, app)
        expect(s.ref):to_be("yandex:b")
        expect(s.kind):to_be("file")
        expect(s.stubs):to_equal({})
        s:check()
        expect(app.rest_started):to_be(0)
        expect(app.rebuilt):to_be(0)
        expect(ui.went):to_equal({})
        app.events:emit("network")
        expect(app.rest_started):to_be(0)
        s:close()
    end)
end)
