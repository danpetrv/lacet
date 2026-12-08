local Why = require("lacet.ui.kit.why")
local Err = require("lacet.core.err")

describe("Why a book did not open", function()
    it("says what each kind of failure means", function()
        expect(Why.text(Err.new("network", "timeout"))):to_be("Нет связи. Проверьте Wi-Fi")
        expect(Why.text(Err.new("too_large", "too large"))):to_be(
            "Файл книги слишком большой для Kindle"
        )
        expect(Why.text(Err.new("rate_limit", "429"))):to_be(
            "Сервис просит подождать. Попробуйте позже"
        )
    end)

    it("anything else: the plain words, for a download or an opening", function()
        expect(Why.text(Err.new("server", "HTTP 500"))):to_be("Не удалось скачать книгу")
        expect(Why.text(nil, "Не удалось открыть книгу")):to_be(
            "Не удалось открыть книгу"
        )
    end)
end)
