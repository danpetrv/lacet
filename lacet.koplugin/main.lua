-- «Ляссе» for KOReader. This file only wires things together: it builds the App once
-- (the composition root) and passes KOReader's events to it.
local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local Accounts = require("lacet.app.accounts")
local Books = require("lacet.app.books")
local View = require("lacet.reader.view")
local Session = require("lacet.reader.session")
local SyncView = require("lacet.reader.sync_view")
local App = require("lacet.app.app")
local AppMode = require("lacet.platform.appmode")
local Covers = require("lacet.app.covers")
local Credentials = require("lacet.infra.credentials")
local Library = require("lacet.app.library")
local Catalog = require("lacet.app.catalog")
local Pkce = require("lacet.core.pkce")
local Random = require("lacet.infra.random")
local Aes = require("lacet.infra.aes")
local Litres = require("lacet.providers.litres.init")
local LitresClient = require("lacet.providers.litres.client")
local Yandex = require("lacet.providers.yandex.init")
local YandexParts = require("lacet.providers.yandex.parts")
local YandexClient = require("lacet.providers.yandex.client")
local YandexOauth = require("lacet.providers.yandex.oauth")
local Fs = require("lacet.infra.fs")
local Jobs = require("lacet.infra.jobs")
local Http = require("lacet.infra.http")
local HttpKo = require("lacet.infra.http_ko")
local Launcher = require("lacet.platform.launcher")
local Shortcut = require("lacet.platform.shortcut")
local PlatformSleep = require("lacet.platform.sleep")
local NoOta = require("lacet.platform.no_ota")
local Radio = require("lacet.platform.radio")
local Shade = require("lacet.ui.shade")
local NetworkMgr = require("ui/network/manager")
local Notification = require("ui/widget/notification")
local Updater = require("lacet.platform.updater")
local logger = require("logger")
local JobsFork = require("lacet.infra.jobs_fork")
local Json = require("lacet.core.json")
local Memory = require("lacet.infra.memory")
local Scheduler = require("lacet.infra.scheduler")
local Store = require("lacet.infra.store")
local Sync = require("lacet.app.sync")

local PLUGIN_DIR = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."

local function read_line(path)
    local f = io.open(path, "r")
    if not f then
        return nil
    end
    local s = f:read("*l")
    f:close()
    return s
end

-- Where book covers may come from (seen in the service's answers).
local COVER_HOSTS = {
    "api.bookmate.ru",
    "*.bookmate.ru",
    "*.bookmate.yandex.net",
    "*.mds.yandex.net",
    "yastatic.net",
    "cdn.litres.ru",
}

-- Yandex Books. LACET_YANDEX_URL points everything at a mock server (the UI tests).
local function add_yandex(app, credentials, json, version, cache)
    local mock = os.getenv("LACET_YANDEX_URL")
    local http = Http.new({
        transport = HttpKo.transport,
        user_agent = "Lacet/" .. version,
        allow_local = mock ~= nil,
        hosts = not mock
                and { "api.bookmate.yandex.net", "api-gateway.bookmate.yandex.net", "oauth.yandex.ru" }
            or nil,
    })
    local oauth = YandexOauth.new({
        http = http,
        json = json,
        client_id = read_line(PLUGIN_DIR .. "/lacet/providers/yandex/CLIENT_ID"),
        base = mock and (mock .. "/oauth") or nil,
        pkce = function()
            return Pkce.new({
                sha256 = function(data)
                    return require("ffi/sha2").sha256(data)
                end,
                random = Random.bytes,
            })
        end,
    })
    local client = YandexClient.new({
        http = http,
        json = json,
        base = mock and (mock .. "/api/v5") or nil,
        graphql = mock and (mock .. "/graphql") or nil,
        credentials = credentials,
        oauth = oauth,
    })
    local parts = YandexParts.new({ client = client, ecb_decrypt = Aes.ecb_decrypt, cache = cache })
    app.providers:register(
        Yandex.new({ client = client, oauth = oauth, credentials = credentials, parts = parts })
    )
    return mock ~= nil
end

-- LitRes. LACET_LITRES_URL points everything at a mock server (the UI tests): its /api,
-- /site (downloads) and /cdn (covers).
local function add_litres(app, credentials, json, version)
    local mock = os.getenv("LACET_LITRES_URL")
    local http = Http.new({
        transport = HttpKo.transport,
        user_agent = "Lacet/" .. version,
        allow_local = mock ~= nil,
        hosts = not mock and { "api.litres.ru", "www.litres.ru" } or nil,
    })
    local client = LitresClient.new({
        http = http,
        json = json,
        credentials = credentials,
        base = mock and (mock .. "/api") or nil,
        site = mock and (mock .. "/site") or nil,
    })
    app.providers:register(
        Litres.new({ client = client, credentials = credentials, cdn = mock and (mock .. "/cdn") or nil })
    )
    return mock ~= nil
end

local function build()
    local scheduler = Scheduler.new(UIManager)
    local fs = Fs.new()
    local json = Json.new(require("rapidjson"))
    local root = DataStorage:getDataDir() .. "/lacet"
    local store = Store.new({ root = root, fs = fs, json = json })
    local jobs = Jobs.new({
        runner = JobsFork.new({ store = Store.new({ root = root .. "/tmp", fs = fs, json = json }) }),
        scheduler = scheduler,
        clock = scheduler,
        mem_ok = Memory.checker(),
    })
    local version = read_line(PLUGIN_DIR .. "/lacet/VERSION") or "dev"
    local app = App.new({
        scheduler = scheduler,
        clock = scheduler,
        jobs = jobs,
        store = store,
        version = version,
    })
    app.credentials = Credentials.new({ store = store })
    -- Sign-ins from before 0.10.0 move to a file per service once this version works.
    app.events:on("healthy", function()
        local ok, err = app.credentials:finish_migration()
        if not ok then
            logger.warn("lacet: accounts not moved yet:", tostring(err))
        end
    end)
    local cache = Store.new({ root = root .. "/cache", fs = fs, json = json })
    local mock = add_yandex(app, app.credentials, json, version, cache)
    mock = add_litres(app, app.credentials, json, version) or mock
    app.library = Library.new({ app = app })
    app.catalog = Catalog.new({ app = app })
    app.accounts = Accounts.new({ app = app })
    app.books = Books.new({ app = app, dir = root .. "/books", fs = fs, json = json })
    -- LACET_SYNC_DELAY: the UI tests do not wait a minute for a position to go.
    app.sync = Sync.new({ app = app, store = store, delay = tonumber(os.getenv("LACET_SYNC_DELAY")) })
    app.covers = Covers.new({
        app = app,
        -- No service's credentials ever go with this one.
        http = Http.new({
            transport = HttpKo.transport,
            user_agent = "Lacet/" .. version,
            allow_local = mock,
            hosts = not mock and COVER_HOSTS or nil,
        }),
        dir = root .. "/covers",
        fs = fs,
    })
    -- Updates only in the app: in someone's own KOReader nothing would put them in place.
    local override = os.getenv("LACET_UPDATE_URL")
    local releases = override or read_line(PLUGIN_DIR .. "/lacet/RELEASES")
    if AppMode.enabled() and releases then
        local updater = Updater.new({
            http = Http.new({
                transport = HttpKo.transport,
                user_agent = "Lacet/" .. version,
                allow_local = override ~= nil,
                -- Releases live on GitHub; nothing else may answer for them.
                hosts = not override and { "github.com", "*.githubusercontent.com" } or nil,
            }),
            jobs = jobs,
            json = require("rapidjson"),
            fs = fs,
            version = version,
            koreader = read_line(PLUGIN_DIR .. "/lacet/KOREADER"),
            releases_url = releases,
            dir = root .. "/update",
            sha256 = function(data)
                return require("ffi/sha2").sha256(data)
            end,
        })
        updater:attach(app.events, {
            online = function()
                return NetworkMgr:isConnected()
            end,
            notify = function(text)
                UIManager:show(Notification:new({ text = text }))
            end,
            now = os.time,
        })
        app.updater = updater
    end
    return app
end

-- The sleep screen of the app: only in app mode, in someone's own KOReader it is KOReader's.
local function add_sleep(app)
    local Device = require("device")
    app.sleep = PlatformSleep.install({
        app = app,
        device = Device,
        screensaver = require("ui/screensaver"),
        ui_manager = UIManager,
        settings = G_reader_settings,
        fs = Fs.new(),
        online = function()
            return NetworkMgr:isConnected()
        end,
        -- On a Kindle the folder is seen over USB.
        own_dir = Device:isKindle() and "/mnt/us/lacet-screensaver"
            or DataStorage:getDataDir() .. "/lacet-screensaver",
        log = function(...)
            logger.warn("lacet:", ...)
        end,
    })
end

-- The shade (a swipe down anywhere in the app): «Синхр.» and «Все настройки» do this.
local function add_shade(app)
    Shade.install(app, {
        sync = function()
            app.library:refresh({ force = true })
            app.sync:send_all()
            if app.reading_sync then
                app.reading_sync:check()
            end
        end,
        settings = function()
            local view = app.reading_view
            if view and view.ui and UIManager:isWidgetShown(view.ui) then
                view:show_settings()
            elseif app.shell then
                app.shell:show("settings")
            end
        end,
    }, Radio.new())
end

-- The book a reading session is of: from the library (its cover URLs), else what the book
-- itself knows.
local function book_of(app, session)
    for _, b in ipairs(app.library:books()) do
        if b.ref == session.ref then
            return b
        end
    end
    return { ref = session.ref, provider = session.meta.provider, id = session.meta.id }
end

local Lacet = WidgetContainer:extend({
    name = "lacet",
    is_doc_only = false,
})

function Lacet:init()
    local app = App.instance()
    if not app then
        app = build()
        App.set_instance(app)
        app:start()
        if AppMode.enabled() then
            add_sleep(app)
            add_shade(app)
            NoOta.apply(require("device"), package.loaded)
        end
        local ext = os.getenv("LACET_DIR")
        if AppMode.enabled() and ext then
            local log = function(msg)
                logger.warn("lacet:", msg)
            end
            Launcher.attach(
                app.events,
                { from = PLUGIN_DIR .. "/launcher", to = ext, fs = Fs.new(), log = log }
            )
            -- The shortcut among the books («Ляссе» or «Книги», its cover too), if the user
            -- keeps one.
            app.shortcut = Shortcut.new({
                from = PLUGIN_DIR .. "/launcher",
                documents = ext .. "/../../documents",
                fs = Fs.new(),
                settings = G_reader_settings,
                log = log,
            })
            app.shortcut:attach(app.events)
        end
    end
    self.app = app
    if AppMode.enabled() then
        AppMode.install(self)
    end
end

-- A book of the app opened in the reader: its session; the app window can go now.
function Lacet:onReaderReady()
    local app = self.app
    if app.reading_session then
        app.reading_session:close()
    end
    app.reading_session = Session.attach(self.ui, app)
    if app.sleep and app.reading_session then
        app.sleep:book_opened(book_of(app, app.reading_session))
    end
    if app.reading_view then
        app.reading_view:close()
        app.reading_view = nil
    end
    -- Only the app's books get its reading screen: someone's own books stay KOReader's.
    if app.reading_sync then
        app.reading_sync:close()
        app.reading_sync = nil
    end
    if app.reading_session then
        app.reading_view = View.attach(self.ui, { app = app, session = app.reading_session })
        app.reading_sync =
            SyncView.attach(self.ui, { app = app, session = app.reading_session, view = app.reading_view })
    end
    if app.shell and UIManager:isWidgetShown(app.shell) then
        UIManager:close(app.shell)
    end
end

-- The screen turned (or changed size): the zones are laid out for it again.
function Lacet:onSetDimensions()
    local v = self.app.reading_view
    if v and v.ui == self.ui then
        v:lay_out()
    end
end

function Lacet:onPageUpdate()
    local s = self.app.reading_session
    if s and s.ui == self.ui then
        s:check()
    end
    local sync = self.app.reading_sync
    if sync and sync.ui == self.ui then
        sync:turned()
    end
end

function Lacet:onCloseDocument()
    local s = self.app.reading_session
    if s and s.ui == self.ui then
        s:close()
        self.app.reading_session = nil
    end
    local v = self.app.reading_view
    if v and v.ui == self.ui then
        v:close()
        self.app.reading_view = nil
    end
    local sync = self.app.reading_sync
    if sync and sync.ui == self.ui then
        sync:close()
        self.app.reading_sync = nil
    end
end

function Lacet:onSuspend()
    self.app:on_suspend()
end

function Lacet:onResume()
    self.app:on_resume()
end

function Lacet:onNetworkConnected()
    self.app:on_network()
end

function Lacet:onFlushSettings()
    self.app:on_flush()
end

function Lacet:onExit()
    self.app:on_exit(true)
end

return Lacet
