-- The reading position of an app's book in KOReader's reader. Every page turn goes to the
-- outbox (app/sync.lua) as the service's point (a CFI, an FB3 path: app/positions.lua) of the
-- page's first character and of the next page's. On opening and on waking up the service's
-- position is read: a book with no place here goes there silently; if someone moved it
-- elsewhere, far from here, the reader is asked «Перейти туда?». Either answer makes that
-- position the agreed one. A book the service no longer gives is never asked about (app/sync).
--
-- A new edition of a one-file book (app/books: previous): the place here was in the old file.
-- The reader goes to its percent. With a position of ours still waiting to go, it moves there too
-- and the usual rules decide (the service's is asked about only if it is news); with none, the
-- service's position is taken silently, as for a book new here.
local ConfirmBox = require("ui/widget/confirmbox")
local UIManager = require("ui/uimanager")

local Fb3Positions = require("pereplet.app.fb3_positions")
local Positions = require("pereplet.app.positions")

local SyncView = {}
SyncView.__index = SyncView

-- ui: the ReaderUI; opts: app (sync, books, events), session (reader/session.lua), view
-- (reader/view.lua, for the percent). Nil if the app has no sync.
function SyncView.attach(ui, opts)
    local app = opts.app
    if not (app.sync and opts.session) then
        return nil
    end
    local self = setmetatable({
        ui = ui,
        app = app,
        view = opts.view,
        ref = opts.session.ref,
        -- KOReader keeps the place of a book it has open before: none means it is new here,
        -- until the reader leaves the page it opened at.
        has_local = ui.doc_settings:readSetting("last_xpointer") ~= nil,
        opened_at = ui.document:getCurrentPage(),
        positions = Positions.for_book(app.books, opts.session.ref),
        tokens = {},
    }, SyncView)
    app.sync:begin(self.ref)
    if app.books.previous and app.books:previous(self.ref) then
        self:new_edition()
    end
    -- On waking up; Wi-Fi often comes back only seconds later, so when it does, too.
    local check = function()
        self:check()
    end
    self.tokens[1] = app.events:on("resume", check)
    self.tokens[2] = app.events:on("network", check)
    self:check()
    return self
end

-- The place here was taken in the previous edition: the same percent in this one.
function SyncView:new_edition()
    local doc = self.ui.document
    local entry = self.app.sync:pending(self.ref)
    local pct = entry and entry.percent
    if not pct then
        local finished = self.ui.doc_settings:readSetting("percent_finished")
        pct = type(finished) == "number" and finished * 100 or nil
    end
    if pct then
        local xp = Fb3Positions.at_percent(doc, pct)
        local page = doc:getPageFromXPointer(xp) or 1
        local next_xp = page < doc:getPageCount() and doc:getPageXPointer(page + 1) or nil
        local point = self.positions.to_point(xp, next_xp)
        if point then
            self.app.sync:rebase(self.ref, point)
        end
        self:go(xp)
    end
    self.has_local = entry ~= nil
    self.app.books:forget_previous(self.ref)
end

-- Whole percents, as the line under the page shows them (core/progress.lua).
local function percent(x)
    return math.floor((x or 0) + 1e-9)
end

function SyncView:ratio()
    if self.view then
        return self.view:place()
    end
    local doc = self.ui.document
    return doc:getCurrentPage() / math.max(1, doc:getPageCount())
end

-- A page turn: where the page starts and where the next one does.
function SyncView:turned()
    if self.closed then
        return
    end
    local doc = self.ui.document
    local page, pages = doc:getCurrentPage(), doc:getPageCount()
    if page ~= self.opened_at then
        self.has_local = true
    end
    local next_xp = page < pages and doc:getPageXPointer(page + 1) or nil
    local point = self.positions.to_point(doc:getXPointer(), next_xp)
    if point then
        self.app.sync:put(
            self.ref,
            { start = point.start, end_ = point.end_, percent = percent(self:ratio() * 100) }
        )
    end
end

function SyncView:go(xp)
    self.ui.rolling:onGotoXPointer(xp, xp)
end

-- The service's position against this one.
function SyncView:check()
    self.app.sync:pull(self.ref, function(server)
        if self.closed or not (server and server.start) then
            return
        end
        local doc = self.ui.document
        local there = self.positions.there(server, doc)
        if not there then
            -- Nowhere in this copy of the book: nothing to ask about, and ours must still go.
            self.app.sync:agree(self.ref, server.start, "stay")
            return
        end
        local apart = math.abs((doc:getPageFromXPointer(there) or 0) - doc:getCurrentPage())
        local choice = self.app.sync:choice(self.ref, server.start, self.has_local, apart)
        if choice == "go" then
            self:go(there)
            self.app.sync:agree(self.ref, server.start, "go")
        elseif choice == "ask" then
            self:ask(server, there)
        else
            self.app.sync:agree(self.ref, server.start, "stay")
        end
        self.has_local = true
    end)
end

function SyncView:ask(server, there)
    if self.box then
        UIManager:close(self.box)
    end
    local here = percent(self:ratio() * 100)
    local text = "Эту книгу читали на другом устройстве. Там "
        .. percent(server.percent)
        .. "%, здесь "
        .. here
        .. "%. Перейти туда?"
    self.box = ConfirmBox:new({
        text = text,
        ok_text = "Перейти",
        cancel_text = "Остаться",
        ok_callback = function()
            self.box = nil
            self:go(there)
            self.app.sync:agree(self.ref, server.start, "go")
        end,
        cancel_callback = function()
            self.box = nil
            self.app.sync:agree(self.ref, server.start, "stay")
        end,
    })
    -- Back or a tap beside it is no answer: the question comes again on the next waking.
    self.box.onClose = function(box)
        self.box = nil
        UIManager:close(box)
        return true
    end
    UIManager:show(self.box)
end

-- The book closes: what was read goes now.
function SyncView:close()
    if self.closed then
        return
    end
    self.closed = true
    for _, token in ipairs(self.tokens) do
        self.app.events:off(token)
    end
    self.tokens = {}
    if self.box then
        UIManager:close(self.box)
        self.box = nil
    end
    self.app.sync:send(self.ref)
end

return SyncView
