local Access = require("pereplet.ui.kit.access")

local function app(downloaded)
    return {
        providers = {
            get = function(_, id)
                return ({
                    yandex = { id = "yandex", title = "Яндекс Книги" },
                    litres = { id = "litres", title = "Литрес" },
                })[id]
            end,
        },
        books = {
            whole = function()
                return downloaded == true
            end,
        },
    }
end

local function litres(extra)
    local b = { ref = "litres:9001", provider = "litres", id = "9001", access = "subscription", extra = {} }
    for k, v in pairs(extra or {}) do
        b[k] = v
    end
    return b
end

describe("How a book is had", function()
    it("test_captions_litres", function()
        expect(Access.caption(litres({ progress = { percent = 17 } }), app())):to_be(
            "17% · по подписке"
        )
        expect(Access.caption(litres(), app())):to_be("по подписке")
        expect(Access.caption(litres({ access = "owned" }), app())):to_be("куплена")
        expect(Access.caption(litres({ access = "owned", progress = { percent = 17 } }), app())):to_be(
            "17% · куплена"
        )
        expect(Access.caption(litres({ access = "owned", shelf_state = "finished" }), app())):to_be(
            "Прочитана · куплена"
        )
        -- out of the subscription: what is here reads on, the rest cannot be had
        local gone = litres({ access = "unavailable", progress = { percent = 60 } })
        expect(Access.caption(gone, app(true))):to_be("60% · вне подписки")
        expect(Access.caption(gone, app(false))):to_be("Недоступно")
    end)

    it("Yandex's caption stays as it was", function()
        local y =
            { ref = "yandex:1", provider = "yandex", access = "subscription", progress = { percent = 5 } }
        expect(Access.caption(y, app(false))):to_be("5% · Яндекс Книги")
        expect(Access.caption(y, app(true))):to_be("5% · скачана · Яндекс Книги")
    end)

    it("test_purchase_only_caption: a book only a purchase gives is said so, and pale", function()
        local b = litres({ access = "purchase_only" })
        expect(Access.caption(b, app())):to_be("только покупка")
        expect(Access.dim(b, app())):to_be(true)
        expect(Access.short(b, app())):to_be("только покупка")
        -- a book of the catalog, not in the library: no service name for Yandex either
        local y = { ref = "yandex:2", provider = "yandex", access = "subscription", in_library = false }
        expect(Access.caption(y, app())):to_be("Яндекс Книги")
    end)

    it("test_dim_only_what_cannot_be_had", function()
        expect(Access.dim(litres({ access = "unavailable" }), app(false))):to_be(true)
        expect(Access.dim(litres({ access = "unavailable" }), app(true))):to_be(false)
        expect(Access.dim(litres(), app(false))):to_be(false)
    end)

    it("test_why_not_and_the_note_on_opening", function()
        local ended = litres({ access = "unavailable", extra = { reason = "subscription_ended" } })
        local left = litres({ access = "unavailable", extra = { reason = "left_subscription" } })
        expect(Access.why_not(ended)):to_be("Подписка Литреса закончилась")
        expect(Access.why_not(left)):to_be(
            "Этой книги больше нет в подписке Литреса"
        )
        expect(Access.why_not(litres({ access = "unavailable" }))):to_be(
            "Подписка Литреса закончилась"
        )
        expect(Access.note(ended)):to_be(
            "Подписка закончилась: читать можно, но место не уходит на телефон"
        )
        expect(Access.note(left)):to_be(
            "Книги больше нет в подписке Литреса: читать можно, но место не уходит на телефон"
        )
        expect(Access.note(litres())):to_be_nil()
        expect(Access.note(litres({ access = "owned" }))):to_be_nil()
    end)

    it("the short line under a cover in «Читаю»: the percent, or why it cannot be read", function()
        local gone = litres({ access = "unavailable", progress = { percent = 60 } })
        expect(Access.short(gone, app(false))):to_be("Недоступно")
        expect(Access.short(gone, app(true))):to_be("60%")
        expect(Access.short(litres({ progress = { percent = 17 } }), app())):to_be("17%")
        expect(Access.short(litres(), app())):to_be("")
        -- a book found on a showcase, never opened: no «0%» under it
        expect(Access.short(litres({ progress = { percent = 0 } }), app())):to_be("")
    end)
end)

describe("What a book's card offers", function()
    local function yandex(extra)
        local b = { ref = "yandex:1", provider = "yandex", id = "1", access = "subscription", extra = {} }
        for k, v in pairs(extra or {}) do
            b[k] = v
        end
        return b
    end
    local function details(book, extra)
        local d = { book = book, readable = true, authors = {} }
        for k, v in pairs(extra or {}) do
            d[k] = v
        end
        return d
    end

    it("a book in the library: «Продолжить · N%»", function()
        local here = yandex({ progress = { percent = 42 } })
        local c = Access.card({
            book = here,
            here = here,
            details = details(yandex()),
            app = app(),
            can_want = true,
        })
        expect(c.continue):to_be("Продолжить · 42%")
        expect(c.read):to_be(false)
        expect(c.want):to_be(false)
    end)

    it(
        "a book of «хочу прочитать» never begun: «Читать», it opens from the library",
        function()
            local here = yandex({ shelf_state = "want", progress = { percent = 0 } })
            local c = Access.card({
                book = here,
                here = here,
                details = details(yandex()),
                app = app(),
                can_want = true,
            })
            expect(c.continue):to_be("Читать")
            expect(c.want):to_be(false)
        end
    )

    it("a deferred book only a purchase gives, in the library: no «Продолжить»", function()
        local here = litres({ access = "purchase_only", shelf_state = "want" })
        local d = details(litres({ access = "purchase_only" }), { readable = false })
        local c = Access.card({ book = here, here = here, details = d, app = app(false), can_want = true })
        expect(c.continue):to_be_nil()
        expect(c.read):to_be(false)
        expect(c.want):to_be(false)
    end)

    it(
        "a book of the library Yandex no longer gives: «Недоступна…», unless it is here whole",
        function()
            local here = yandex()
            local d = details(yandex(), { readable = false })
            local c =
                Access.card({ book = here, here = here, details = d, app = app(false), can_want = true })
            expect(c.continue):to_be_nil()
            expect(c.why):to_be("Недоступна по вашей подписке")
            c = Access.card({ book = here, here = here, details = d, app = app(true), can_want = true })
            expect(c.continue):to_be("Продолжить")
        end
    )

    it(
        "Yandex has a card for it already (the device lags): «Читать», no «Хочу прочитать»",
        function()
            local d = details(yandex({ in_library = true }))
            local c = Access.card({ book = yandex(), details = d, app = app(), can_want = true })
            expect(c.read):to_be(true)
            expect(c.want):to_be(false)
        end
    )

    it(
        "a found book: «Читать» and «Хочу прочитать», unless deferred already or pressed",
        function()
            local c =
                Access.card({ book = yandex(), details = details(yandex()), app = app(), can_want = true })
            expect(c.read):to_be(true)
            expect(c.want):to_be(true)
            c = Access.card({
                book = yandex(),
                details = details(yandex(), { wanted = true }),
                app = app(),
                can_want = true,
            })
            expect(c.want):to_be(false)
            c = Access.card({
                book = yandex(),
                details = details(yandex()),
                app = app(),
                can_want = true,
                wanted = true,
            })
            expect(c.want):to_be(false)
            c = Access.card({ book = yandex(), details = details(yandex()), app = app(), can_want = false })
            expect(c.want):to_be(false)
        end
    )

    it("not to be read: purchase only says nothing more, unreadable says why", function()
        local c = Access.card({
            book = litres(),
            details = details(litres({ access = "purchase_only" }), { readable = false }),
            app = app(),
            can_want = true,
        })
        expect(c.read):to_be(false)
        expect(c.why):to_be_nil()
        c = Access.card({ book = yandex(), details = details(yandex(), { readable = false }), app = app() })
        expect(c.read):to_be(false)
        expect(c.why):to_be("Недоступна по вашей подписке")
    end)

    it("no details yet: nothing to offer, the card says it is loading", function()
        local c = Access.card({ book = yandex(), app = app() })
        expect(c.read):to_be(false)
        expect(c.loading):to_be(true)
    end)
end)
