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
