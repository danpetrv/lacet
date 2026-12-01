local Parts = require("lacet.providers.yandex.parts")
local Client = require("lacet.providers.yandex.client")
local Credentials = require("lacet.infra.credentials")
local Store = require("lacet.infra.store")
local Json = require("lacet.core.json")
local Base64 = require("lacet.core.base64")
local FakeHttp = require("support.fake_http")
local fixtures = require("support.fixtures")
local aes = require("support.aes")
local tmp = require("support.tmp")
local codec = require("support.json")

local API = "https://api.bookmate.yandex.net/api/v5"
local SECRET = string.rep("s", 32)
local META = API .. "/books/book-01/metadata/v4"

local function byte_array(s)
    local out = {}
    for i = 1, #s do
        out[i] = tostring(s:byte(i))
    end
    return "[" .. table.concat(out, ",") .. "]"
end

local function encrypted(plain, key)
    local iv = "IV-IV-IV-IV-IV-1"
    return byte_array(iv .. aes.cbc_encrypt(key or SECRET, iv, plain))
end

local function metadata(key)
    return '{"document_uuid":"doc-01","opf":'
        .. encrypted(fixtures.read("yandex/book-01/OEBPS/content.opf"), key)
        .. ',"container":'
        .. encrypted(fixtures.read("yandex/book-01/META-INF/container.xml"), key)
        .. ',"ncx":'
        .. encrypted(fixtures.read("yandex/book-01/OEBPS/toc.ncx"), key)
        .. "}"
end

local function make(routes)
    local root = tmp.dir()
    local store = Store.new({ root = root, fs = tmp.fs(), json = Json.new(codec) })
    local credentials = Credentials.new({ store = store })
    credentials:set("yandex", { access = "a1", refresh = "r1" })
    local http = FakeHttp.new(routes)
    local client = Client.new({ http = http, json = Json.new(codec), credentials = credentials, oauth = {} })
    local cache = Store.new({ root = root .. "/cache", fs = tmp.fs(), json = Json.new(codec) })
    return Parts.new({ client = client, ecb_decrypt = aes.ecb_decrypt, cache = cache }), http, cache
end

describe("Yandex parts", function()
    it("test_describe_decrypts", function()
        local parts = make({
            [META] = { 200, metadata() },
            [API .. "/metadata_secret"] = { 200, '{"secret":"' .. Base64.encode(SECRET) .. '"}' },
        })
        local d = assert(parts:source("book-01").describe())
        expect(d.opf):to_be(fixtures.read("yandex/book-01/OEBPS/content.opf"))
        expect(d.container):to_be(fixtures.read("yandex/book-01/META-INF/container.xml"))
        expect(d.ncx):to_be(fixtures.read("yandex/book-01/OEBPS/toc.ncx"))
        expect(d.state):to_equal({ document = "doc-01" })
    end)

    it("test_secret_found_anywhere", function()
        local other = Base64.encode(string.rep("x", 16))
        local parts = make({
            [META] = { 200, metadata() },
            [API .. "/metadata_secret"] = {
                200,
                '{"x":"' .. other .. '","data":{"k":"' .. Base64.encode(SECRET) .. '"}}',
            },
        })
        expect(parts:source("book-01").describe() ~= nil):to_be(true)
    end)

    it("test_secret_cached_and_renewed", function()
        local parts, http, cache = make({
            [META] = { 200, metadata() },
            [API .. "/metadata_secret"] = { 200, '{"secret":"' .. Base64.encode(SECRET) .. '"}' },
        })
        assert(parts:source("book-01").describe())
        assert(parts:source("book-01").describe())
        local asked = 0
        for _, c in ipairs(http.calls) do
            if c.url:find("metadata_secret", 1, true) then
                asked = asked + 1
            end
        end
        expect(asked):to_be(1)
        -- The key changed at Yandex: the cached one gives bad padding, a new one is asked for once.
        cache:write("yandex/secret.json", { secret = Base64.encode(string.rep("o", 32)) })
        assert(parts:source("book-01").describe())
        expect(cache:read("yandex/secret.json").secret):to_be(Base64.encode(SECRET))
    end)

    -- With a changed key about one decryption in 256 passes the padding and gives garbage.
    it("a description that decrypts but is no OPF: the key is renewed once, no more", function()
        local old = string.rep("o", 32)
        local garbage = '{"document_uuid":"doc-01","opf":'
            .. encrypted("no package here, just bytes", old)
            .. "}"
        local parts, http, cache = make({
            [META] = { 200, garbage },
            [API .. "/metadata_secret"] = { 200, '{"secret":"' .. Base64.encode(SECRET) .. '"}' },
        })
        cache:write("yandex/secret.json", { secret = Base64.encode(old) })
        local d, err = parts:source("book-01").describe()
        expect(d):to_be_nil()
        expect(err.kind):to_be("invalid")
        local asked = 0
        for _, c in ipairs(http.calls) do
            if c.url:find("metadata_secret", 1, true) then
                asked = asked + 1
            end
        end
        expect(asked):to_be(1)
        expect(cache:read("yandex/secret.json").secret):to_be(Base64.encode(SECRET))
    end)

    it("test_manifest_without_opf", function()
        local secret = { 200, '{"secret":"' .. Base64.encode(SECRET) .. '"}' }
        for _, body in ipairs({
            '{"document_uuid":"doc-01"}',
            '{"opf":' .. encrypted("<package/>") .. "}",
            '{"document_uuid":"doc-01","opf":[1,2,300]}',
            '{"document_uuid":"doc-01","opf":"nope"}',
        }) do
            local parts = make({ [META] = { 200, body }, [API .. "/metadata_secret"] = secret })
            local d, err = parts:source("book-01").describe()
            expect(d):to_be_nil()
            expect(err.kind):to_be("invalid")
        end
    end)

    it("test_fetch_raw_path", function()
        local body = "<html>\0binary\255</html>"
        local parts, http = make({
            [API .. "/documents/doc-01/content?path=OEBPS%2FText%2Fch%201.xhtml"] = { 200, body },
        })
        local src = parts:source("book-01", { document = "doc-01" })
        expect(src.fetch("OEBPS/Text/ch 1.xhtml")):to_be(body)
        expect(http:last().headers["auth-token"]):to_be("a1")
        local _, err = src.fetch("OEBPS/missing.xhtml")
        expect(err.kind):to_be("network") -- no route in the fake
        local nodoc = parts:source("book-01")
        expect(select(2, nodoc.fetch("x")).kind):to_be("invalid")
    end)

    it("test_denied_book", function()
        local parts = make({ [META] = { 403, "" } })
        local d, err = parts:source("book-01").describe()
        expect(d):to_be_nil()
        expect(err.kind):to_be("denied")
    end)
end)
