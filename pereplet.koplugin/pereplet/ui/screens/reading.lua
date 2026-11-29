-- Opening a book from any screen: «Открываем книгу…» while its first chapter comes, then
-- KOReader's reader; or a word on why not. The app window stays until the reader is up (an
-- empty window stack would bring the library back over it), then main.lua closes it.
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")

local Reading = {}

local WHY = {
    denied = "Эта книга недоступна по вашей подписке",
    network = "Нет связи. Проверьте Wi-Fi",
    auth = "Сессия истекла. Войдите снова в Настройках",
    rate_limit = "Сервис просит подождать. Попробуйте позже",
}

-- What was said last (the UI scenarios read it).
Reading.last_message = nil

function Reading.say(text)
    Reading.last_message = text
    UIManager:show(Notification:new({ text = text }))
end

-- Returns false when a book is already being opened (a second tap on slow e-ink).
function Reading.open(app, book)
    if not book or Reading.opening then
        return false
    end
    if book.kind == "serial" then
        Reading.say("Сериалы — в следующих версиях")
        return true
    end
    Reading.opening = true
    local wait = InfoMessage:new({ text = "Открываем книгу…" })
    UIManager:show(wait)
    app.books:open(book, function(file, err)
        Reading.opening = false
        UIManager:close(wait)
        if not file then
            return Reading.say(WHY[err and err.kind] or "Не удалось открыть книгу")
        end
        require("apps/reader/readerui"):showReader(file)
    end)
    return true
end

-- A tap on a book in a list: open it.
function Reading.tap(app)
    return function(book)
        Reading.open(app, book)
    end
end

return Reading
