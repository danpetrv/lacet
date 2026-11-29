local Yandex = require("pereplet.providers.yandex.init")
local Client = require("pereplet.providers.yandex.client")
local Parts = require("pereplet.providers.yandex.parts")
local Credentials = require("pereplet.infra.credentials")
local Store = require("pereplet.infra.store")
local Json = require("pereplet.core.json")
local FakeHttp = require("support.fake_http")
local fixtures = require("support.fixtures")
local contract = require("contract.provider_contract")
local tmp = require("support.tmp")
local codec = require("support.json")

local API = "https://api.bookmate.yandex.net/api/v5"
local TOKEN = "https://oauth.yandex.ru/token"

local function make(opts)
    opts = opts or {}
    local store = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = Json.new(codec) })
    local credentials = Credentials.new({ store = store })
    if opts.signed_in ~= false then
        credentials:set("yandex", { access = "a1", refresh = "r1" })
    end
    local http = FakeHttp.new({
        [API .. "/profile/library_cards?page=1"] = { 200, fixtures.read("yandex/library_cards-1.json") },
        [API .. "/profile/library_cards?page=2"] = { 200, fixtures.read("yandex/library_cards-2.json") },
        [API .. "/profile/library_cards?page=3"] = { 200, fixtures.read("yandex/library_cards-3.json") },
        ["POST " .. TOKEN] = { 200, fixtures.read("yandex/token.json") },
    })
    local oauth = require("pereplet.providers.yandex.oauth").new({
        http = http,
        json = Json.new(codec),
        client_id = "cid",
        pkce = function()
            return { verifier = "v", challenge = "c" }
        end,
    })
    local client =
        Client.new({ http = http, json = Json.new(codec), credentials = credentials, oauth = oauth })
    local parts = Parts.new({
        client = client,
        ecb_decrypt = function() end,
        cache = Store.new({ root = tmp.dir(), fs = tmp.fs(), json = Json.new(codec) }),
    })
    return Yandex.new({ client = client, oauth = oauth, credentials = credentials, parts = parts }),
        credentials,
        http
end

describe("the Yandex provider meets the contract", function()
    -- Positions come with reading, in step 2b.
    contract(function()
        return (make())
    end, { positions = false })
end)

describe("Yandex provider", function()
    it("is Яндекс Книги, badge Я", function()
        local p = make()
        expect(p.id):to_be("yandex")
        expect(p.title):to_be("Яндекс Книги")
        expect(p.badge):to_be("Я")
        expect(p.title_genitive):to_be("Яндекс Книг")
    end)

    it("the whole library at once: 12 books, the serial's episode hidden", function()
        local res = assert(make().library())
        expect(#res.items):to_be(12)
        expect(res.next):to_be_nil()
        for _, b in ipairs(res.items) do
            expect(b.id ~= "book-13"):to_be(true)
        end
    end)

    it("library failure is an error value", function()
        local p = make({ signed_in = false })
        local res, err = p.library()
        expect(res):to_be_nil()
        expect(err.kind):to_be("auth")
    end)

    it("account: signed out, sign in with a code, sign out", function()
        local p, credentials = make({ signed_in = false })
        local acc = p.account()
        expect(acc:state()):to_be("signed_out")
        local url = acc:signin_url()
        expect(url:match("^https://oauth%.yandex%.ru/authorize%?") ~= nil):to_be(true)
        expect(acc:finish_signin("ABC123")):to_be(true)
        expect(acc:state()):to_be("signed_in")
        expect(credentials:get("yandex")):to_equal({ access = "mock-access", refresh = "mock-refresh" })
        acc:sign_out()
        expect(acc:state()):to_be("signed_out")
        expect(credentials:get("yandex")):to_be_nil()
    end)

    it("account: an expired session says so", function()
        local p, credentials = make()
        credentials:set("yandex", { expired = true })
        expect(p.account():state()):to_be("expired")
    end)

    it("what comes in later steps says not yet", function()
        local p = make()
        for _, f in ipairs({ "pull_position", "book" }) do
            local res, err = p[f]("book-1")
            expect(res):to_be_nil()
            expect(err.kind):to_be("invalid")
        end
        expect(select(2, p.push_position("book-1", { percent = 1 })).kind):to_be("invalid")
        expect(select(2, p.search("а")).kind):to_be("invalid")
    end)

    it("library passes the progress of its pages on", function()
        local pages = 0
        assert(make().library(nil, function()
            pages = pages + 1
        end))
        expect(pages):to_be(3)
    end)

    it("open gives a book in parts, which remembers what describe found", function()
        local p = make()
        local src = assert(p.open("book-01", { document = "doc-01" }))
        expect(src.kind):to_be("parts")
        expect(type(src.describe)):to_be("function")
        expect(type(src.fetch)):to_be("function")
    end)
end)
