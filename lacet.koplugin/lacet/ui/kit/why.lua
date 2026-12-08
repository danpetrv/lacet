-- Why a book did not open, in words for the person: what each kind of failure (core/err.lua)
-- means; anything else, the plain words given (or «Не удалось скачать книгу»). No widgets here.
local Why = {}

local TEXTS = {
    denied = "Эта книга недоступна по вашей подписке",
    network = "Нет связи. Проверьте Wi-Fi",
    auth = "Сессия истекла. Войдите снова в Настройках",
    rate_limit = "Сервис просит подождать. Попробуйте позже",
    too_large = "Файл книги слишком большой для Kindle",
}

function Why.text(err, otherwise)
    return TEXTS[err and err.kind] or otherwise or "Не удалось скачать книгу"
end

return Why
