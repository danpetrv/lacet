local TlsNames = require("pereplet.infra.tls_names")

describe("TlsNames.matches", function()
    it("matches an exact name, ignoring case", function()
        expect(TlsNames.matches({ "github.com", "www.github.com" }, "GitHub.com")):to_be(true)
    end)

    it("a wildcard covers exactly one label", function()
        expect(TlsNames.matches({ "*.githubusercontent.com" }, "objects.githubusercontent.com")):to_be(true)
        expect(TlsNames.matches({ "*.githubusercontent.com" }, "githubusercontent.com")):to_be(false)
        expect(TlsNames.matches({ "*.githubusercontent.com" }, "a.b.githubusercontent.com")):to_be(false)
    end)

    it("a wildcard only as the whole first label", function()
        expect(TlsNames.matches({ "f*.example.com" }, "foo.example.com")):to_be(false)
        expect(TlsNames.matches({ "*" }, "localhost")):to_be(false)
        expect(TlsNames.matches({ "*.com" }, "example.com")):to_be(false)
    end)

    it("does not match another host or a suffix trick", function()
        expect(TlsNames.matches({ "github.com" }, "evilgithub.com")):to_be(false)
        expect(TlsNames.matches({ "github.com" }, "github.com.evil.net")):to_be(false)
        expect(TlsNames.matches({}, "github.com")):to_be(false)
        expect(TlsNames.matches(nil, "github.com")):to_be(false)
    end)
end)

describe("TlsNames.of_certificate", function()
    it("takes DNS names from subjectAltName", function()
        local cert = {
            extensions = function()
                return { ["2.5.29.17"] = { dNSName = { "github.com", "www.github.com" } } }
            end,
            subject = function()
                return { { name = "commonName", value = "ignored.example" } }
            end,
        }
        expect(TlsNames.of_certificate(cert)):to_equal({ "github.com", "www.github.com" })
    end)

    it("falls back to the common name only without subjectAltName", function()
        local cert = {
            extensions = function()
                return {}
            end,
            subject = function()
                return { { name = "commonName", value = "old.example" } }
            end,
        }
        expect(TlsNames.of_certificate(cert)):to_equal({ "old.example" })
    end)
end)
