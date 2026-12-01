-- Opening a book from any screen. A book that is here opens at once; a first opening waits on
-- the waiting screen (ui/screens/waiting.lua) until the book is here whole, with «Читать сейчас»
-- (the first chapters, with stubs) and «Отмена» meanwhile; or a word on why not. The app window
-- stays until the reader is up (an empty window stack would bring the library back over it),
-- then main.lua closes it.
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")

local Access = require("lacet.ui.kit.access")
local Waiting = require("lacet.ui.screens.waiting")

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

-- Errors that are not about the download: the waiting screen goes and says why, as before.
local NOT_A_DOWNLOAD = { denied = true, auth = true, invalid = true }

-- The waiting screen shown now, if any (the UI scenarios read it).
Reading.waiting = nil

local function show_reader(book, file)
    require("apps/reader/readerui"):showReader(file)
    -- Out of the subscription, but here: it reads; once per opening, say where its place stays.
    local note = Access.note(book)
    if note then
        Reading.say(note)
    end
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
    local wait, handle, partial
    local function close()
        Reading.opening = false
        if wait then
            UIManager:close(wait)
        end
        wait, Reading.waiting = nil, nil
    end
    local function start()
        handle = app.books:open_whole(book, {
            progress = function(done, total)
                if wait then
                    wait:set_progress(done, total)
                end
            end,
            partial = function(file)
                partial = file
                if wait then
                    wait:set_partial()
                end
            end,
            done = function(file)
                close()
                show_reader(book, file)
            end,
            failed = function(err, file)
                partial = file or partial
                local kind = err and err.kind
                if not wait or (not partial and NOT_A_DOWNLOAD[kind]) then
                    close()
                    if kind == "denied" and book.access == "unavailable" then
                        return Reading.say(Access.why_not(book))
                    end
                    return Reading.say(WHY[kind] or "Не удалось открыть книгу")
                end
                wait:set_failed(WHY[kind] or "Не удалось скачать книгу", partial ~= nil)
            end,
        })
    end
    if not app.books:ready(book) then
        wait = Waiting:new({
            book = book,
            app = app,
            on_read_now = function()
                handle.stop()
                close()
                show_reader(book, partial)
            end,
            on_retry = function()
                handle.stop()
                wait:set_loading()
                start()
            end,
            on_cancel = function()
                handle.stop()
                close()
            end,
        })
        Reading.waiting = wait
        UIManager:show(wait)
    end
    start()
    return true
end

-- What the waiting screen's buttons do (the UI scenarios press them so).
function Reading.read_now()
    if Reading.waiting and Reading.waiting.can_read_now then
        Reading.waiting.on_read_now()
    end
end

function Reading.retry()
    if Reading.waiting and Reading.waiting.failed then
        Reading.waiting.on_retry()
    end
end

function Reading.cancel()
    if Reading.waiting then
        Reading.waiting.on_cancel()
    end
end

-- A tap on a book in a list: open it.
function Reading.tap(app)
    return function(book)
        Reading.open(app, book)
    end
end

return Reading
