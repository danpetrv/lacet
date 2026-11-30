local Arts = require("pereplet.providers.litres.arts")

-- A list item as LitRes gives it (users/me/arts/…), trimmed to what the app reads.
local function art(extra)
    local a = {
        id = 9001,
        title = "Проверочная книга",
        art_type = 0,
        persons = {
            { full_name = "Анна Тестова", role = "author" },
            { full_name = "Пётр Переводов", role = "translator" },
            { full_name = "Борис Вторый", role = "author" },
        },
        cover_url = "/pub/c/cover/9001.jpg",
        read_percent = 17,
        is_available_with_subscription = true,
        art_subscription_status_for_user = "active_subscription",
        my_art_status = 0,
        read_at = "2026-11-29T09:16:49",
        release_file_id = 90011,
        is_finished = false,
    }
    for k, v in pairs(extra or {}) do
        a[k] = v
    end
    return a
end

local ACTIVE = { active = true, shelf = "reading" }

describe("LitRes arts", function()
    it("test_subscription", function()
        local b = assert(Arts.to_book(art(), ACTIVE))
        expect(b.provider):to_be("litres")
        expect(b.id):to_be("9001")
        expect(b.ref):to_be("litres:9001")
        expect(b.title):to_be("Проверочная книга")
        expect(b.authors):to_equal({
            { name = "Анна Тестова" },
            { name = "Борис Вторый" },
        })
        expect(b.access):to_be("subscription")
        expect(b.shelf_state):to_be("reading")
        expect(b.progress):to_equal({ percent = 17 })
        expect(b.in_library):to_be(true)
        expect(b.extra):to_equal({ release_file_id = 90011 })
    end)

    it("test_owned", function()
        local b = assert(
            Arts.to_book(
                art({ my_art_status = 1, art_subscription_status_for_user = "no_subscription" }),
                { active = false }
            )
        )
        expect(b.access):to_be("owned")
        expect(b.extra):to_equal({ release_file_id = 90011, owned = true })
        expect(b.shelf_state):to_be_nil()
    end)

    it("test_unavailable_reason", function()
        local gone = art({
            art_subscription_status_for_user = "no_subscription",
            is_available_with_subscription = false,
        })
        -- the subscription is on, the book left it
        local b = assert(Arts.to_book(gone, ACTIVE))
        expect(b.access):to_be("unavailable")
        expect(b.extra.reason):to_be("left_subscription")
        -- the subscription ended: whatever the book says, it is not to be had
        b = assert(
            Arts.to_book(art({ art_subscription_status_for_user = "no_subscription" }), { active = false })
        )
        expect(b.access):to_be("unavailable")
        expect(b.extra.reason):to_be("subscription_ended")
        -- a status LitRes has not shown us, with the book in the subscription that is on: readable
        b = assert(Arts.to_book(art({ art_subscription_status_for_user = "something_new" }), ACTIVE))
        expect(b.access):to_be("subscription")
    end)

    it("test_skips_audio_and_pdf", function()
        expect(Arts.to_book(art({ art_type = 1 }), ACTIVE)):to_be_nil()
        expect(Arts.to_book(art({ art_type = 4 }), ACTIVE)):to_be_nil()
        local none = art()
        none.art_type = nil
        expect(Arts.to_book(none, ACTIVE)):to_be_nil()
    end)

    it("test_read_at_is_moscow_time", function()
        -- 09:16:49 in Moscow is 06:16:49 UTC
        expect(Arts.to_book(art(), ACTIVE).read_at):to_be(1795933009)
        expect(Arts.moscow("1970-01-01T03:00:00")):to_be(0)
        expect(Arts.moscow("2024-02-29T23:59:59")):to_be(1709240399)
        expect(Arts.moscow("rubbish")):to_be_nil()
        local never = art()
        never.read_at = nil
        expect(Arts.to_book(never, ACTIVE).read_at):to_be_nil()
    end)

    it("test_covers", function()
        local b = Arts.to_book(art(), ACTIVE)
        expect(b.cover):to_equal({
            url = "https://cdn.litres.ru/pub/c/cover_415/9001.jpg",
            full = { "https://cdn.litres.ru/pub/c/cover/9001.jpg" },
        })
        b = Arts.to_book(art(), { active = true, cdn = "http://127.0.0.1:9/litres/cdn" })
        expect(b.cover.url):to_be("http://127.0.0.1:9/litres/cdn/pub/c/cover_415/9001.jpg")
    end)

    it("finished: by its list, or by the book saying so", function()
        expect(Arts.to_book(art(), { active = true, shelf = "finished" }).shelf_state):to_be("finished")
        expect(Arts.to_book(art({ is_finished = true }), { active = true }).shelf_state):to_be("finished")
    end)

    it("not a book: an error value", function()
        local b, err = Arts.to_book({ art_type = 0, title = "no id" }, ACTIVE)
        expect(b):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)
end)
