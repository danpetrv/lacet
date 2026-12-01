-- A book of the app open in KOReader's reader: it opens a new book at its first chapter with
-- text, keeps fetching the rest while one reads, and when the reader is on (or right before) a
-- stub whose chapter has come, puts the newer build in place and reloads. After a reload a place
-- that is gone (it was inside a stub) becomes the start of the same chapter.
-- KOReader numbers the spine's items as /body/DocFragment[n], every itemref (a picture too).
-- A book that is one file (FB3) is whole from the start: its session has nothing to fetch or swap.
local Session = {}
Session.__index = Session

-- { of_spine = { [spine_index] = fragment }, spine_of = { [fragment] = spine_index } }
function Session.fragments(meta)
    local of_spine, spine_of = {}, {}
    for i in ipairs(meta.spine or {}) do
        of_spine[i], spine_of[i] = i, i
    end
    return { of_spine = of_spine, spine_of = spine_of }
end

local function fragment_of_xp(xp)
    return tonumber((xp or ""):match("DocFragment%[(%d+)%]"))
end

-- ui: the ReaderUI with its document; app: books, events. Nil if the file is not ours.
function Session.attach(ui, app)
    local file = ui.document and ui.document.file
    local ref = app.books:ref_of(file)
    local meta = ref and app.books:meta(ref)
    if not meta then
        return nil
    end
    if meta.format == "file" then
        return setmetatable(
            { ui = ui, app = app, ref = ref, meta = meta, kind = "file", stubs = {}, tokens = {} },
            Session
        )
    end
    local self =
        setmetatable({ ui = ui, app = app, ref = ref, meta = meta, tokens = {}, stuck = {} }, Session)
    self.map = Session.fragments(meta)
    self.stubs = app.books:stubs(ref)
    self:place()
    local check = function(r)
        if r == ref then
            self:check()
        end
    end
    self.tokens[1] = app.events:on("book_parts", check)
    self.tokens[2] = app.events:on("book_whole", check)
    -- After a sleep or a lost Wi-Fi the rest may have stopped: it goes on when they are back.
    local go_on = function()
        if not app.books:whole(ref) then
            app.books:rest(ref)
        end
    end
    self.tokens[3] = app.events:on("network", go_on)
    self.tokens[4] = app.events:on("resume", go_on)
    go_on()
    return self
end

function Session:goto_fragment(n)
    self.ui.rolling:onGotoXPointer("/body/DocFragment[" .. n .. "]")
end

function Session:place()
    local saved = self.ui.doc_settings:readSetting("last_xpointer")
    if not saved then
        local n = self.map.of_spine[self.meta.target or 1]
        if n and n > 1 then
            self:goto_fragment(n)
        end
    elseif not self.ui.document:isXPointerInDocument(saved) then
        local n = fragment_of_xp(saved)
        if n then
            self:goto_fragment(n)
        end
    end
end

function Session:fragment_of(path)
    for i, p in ipairs(self.meta.spine) do
        if p == path then
            return self.map.of_spine[i]
        end
    end
    return nil
end

-- The reader moved, or a file came: a stub here or just ahead whose chapter is in?
function Session:check()
    if self.closed or self.busy or self.kind == "file" then
        return
    end
    local n = fragment_of_xp(self.ui.document:getXPointer())
    if not n then
        return
    end
    for _, f in ipairs({ n, n + 1 }) do
        local path = self.stubs[self.map.spine_of[f]]
        if path and not self.stuck[path] and self.app.books:arrived(self.ref, path) then
            return self:refresh(path)
        end
    end
end

-- Puts in the newer build and reloads, if in it `path` is no longer a stub. A build that does not
-- help is not tried again for that chapter in this session (no reload loop).
function Session:refresh(path)
    self.busy = true
    local function swapped_in()
        if self.closed then
            return true
        end
        local stubs, ready = self.app.books:next_stubs(self.ref)
        local still = false
        for _, p in pairs(stubs) do
            still = still or p == path
        end
        if ready and not still then
            self:close()
            local books, ref = self.app.books, self.ref
            -- On the next tick: whatever asked (a page turn, the slider) ends with its document.
            -- The file is swapped once the reader has closed it, before it opens it again.
            self.app.scheduler:next_tick(function()
                self.ui:reloadDocument(function()
                    books:swap(ref)
                end)
            end)
            return true
        end
        return false
    end
    if swapped_in() then
        return
    end
    self.app.books:rebuild(self.ref, function()
        if not swapped_in() then
            self.busy = false
            self.stuck[path] = true
        end
    end)
end

function Session:close()
    self.closed = true
    for _, token in ipairs(self.tokens) do
        self.app.events:off(token)
    end
    self.tokens = {}
end

return Session
