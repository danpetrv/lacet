local Accounts = require("pereplet.app.accounts")
local Library = require("pereplet.app.library")
local App = require("pereplet.app.app")
local Providers = require("pereplet.app.providers")
local Book = require("pereplet.core.book")
local Err = require("pereplet.core.err")
local Jobs = require("pereplet.infra.jobs")
local JobsSync = require("pereplet.infra.jobs_sync")
local Store = require("pereplet.infra.store")
local Json = require("pereplet.core.json")
local Clock = require("support.clock")
local tmp = require("support.tmp")
local codec = require("support.json")

-- A service that signs in with the code "abc123".
local function service()
    local p = {
        id = "yandex",
        title = "Яндекс Книги",
        badge = "Я",
        capabilities = {},
        state = "signed_out",
        library_calls = 0,
    }
    local account = {}
    function account.state()
        return p.state
    end
    function account.signin_url()
        return "https://oauth.test/authorize?x"
    end
    function account.finish_signin(_, code)
        if code ~= "abc123" then
            return nil, Err.new("auth", "bad code")
        end
        p.state = "signed_in"
        return true
    end
    function account.sign_in(_, email, password)
        if email ~= "reader@example.com" or password ~= "secret" then
            return nil, Err.new("auth", "wrong email or password")
        end
        p.state = "signed_in"
        return true
    end
    function account.sign_out()
        p.state = "signed_out"
        return true
    end
    function p.account()
        return account
    end
    function p.library()
        p.library_calls = p.library_calls + 1
        return { items = { assert(Book.new({ provider = "yandex", id = "1", title = "Книга" })) } }
    end
    for _, f in ipairs({ "search", "book", "open", "pull_position", "push_position" }) do
        p[f] = function()
            return nil, Err.new("invalid", "no")
        end
    end
    return p
end

local function make()
    local clock = Clock.new()
    local providers = Providers.new()
    local p = service()
    providers:register(p)
    local app = App.new({
        scheduler = clock,
        clock = clock,
        jobs = Jobs.new({ runner = JobsSync.new(), scheduler = clock, clock = clock }),
        store = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = Json.new(codec) }),
        providers = providers,
    })
    app.library = Library.new({ app = app })
    local changed = {}
    app.events:on("account_changed", function(id)
        changed[#changed + 1] = id
    end)
    return Accounts.new({ app = app }), app, clock, p, changed
end

describe("Accounts", function()
    it("the sign-in link comes from the service", function()
        local accounts = make()
        expect(accounts:signin_url("yandex")):to_be("https://oauth.test/authorize?x")
    end)

    it("a good code: signed in, announced, the library comes", function()
        local accounts, app, clock, p, changed = make()
        local got
        accounts:finish("yandex", "abc123", function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.ok):to_be(true)
        expect(p.state):to_be("signed_in")
        expect(changed):to_equal({ "yandex" })
        expect(p.library_calls):to_be(1)
        expect(#app.library:books()):to_be(1)
    end)

    it("a wrong code: an auth error back, nothing changes", function()
        local accounts, _, clock, p, changed = make()
        local got
        accounts:finish("yandex", "nope", function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.ok):to_be_nil()
        expect(got.err.kind):to_be("auth")
        expect(p.state):to_be("signed_out")
        expect(changed):to_equal({})
    end)

    it("sign out: announced, the books go", function()
        local accounts, app, clock, p, changed = make()
        accounts:finish("yandex", "abc123", function() end)
        clock:advance(1)
        accounts:sign_out("yandex")
        expect(p.state):to_be("signed_out")
        expect(changed):to_equal({ "yandex", "yandex" })
        expect(app.library:books()):to_equal({})
    end)

    it("an unknown service is an error, not a crash", function()
        local accounts, _, clock = make()
        local got
        accounts:finish("nope", "abc123", function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.err.kind):to_be("invalid")
        local url, err = accounts:signin_url("nope")
        expect(url):to_be_nil()
        expect(err.kind):to_be("invalid")
    end)

    it("by email and password: in a job, then the library at once", function()
        local accounts, _, clock, p, changed = make()
        local got
        accounts:sign_in("yandex", "reader@example.com", "wrong", function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.ok):to_be_nil()
        expect(got.err.kind):to_be("auth")
        expect(#changed):to_be(0)
        accounts:sign_in("yandex", "reader@example.com", "secret", function(ok, err)
            got = { ok = ok, err = err }
        end)
        clock:advance(1)
        expect(got.ok):to_be(true)
        expect(changed):to_equal({ "yandex" })
        expect(p.library_calls):to_be(1)
    end)
end)
