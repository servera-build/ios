import Foundation
import Testing
@testable import Servera

/// Publishing a private installation: where its dialog begins, and what it says will open (ADR 0113).
@MainActor
struct PublishingTests {
    private func state(connected: Bool = true, private isPrivate: Bool = true, zones: String = "[]", problem: String? = nil, free: String? = nil) throws -> Publishing {
        let base = isPrivate ? "k7f3q.servera.run" : "acme.dev"
        let json = """
        {"door":"\(isPrivate ? "none" : "cloudflare")","canPublish":\(isPrivate),"canStop":\(!isPrivate),"panel":"\(isPrivate ? base : "servera.acme.dev")","base":"\(base)",
         "connected":\(connected),"zones":\(zones),"open":false\(free.map { ",\"free\":\($0)" } ?? "")\(problem.map { ",\"problem\":\"\($0)\"" } ?? ""),
         "addresses":[{"service":"web","project":"Shop","environment":"production","hostname":"web.\(base)","moves":true,"protected":false},
                      {"service":"admin","project":"Shop","environment":"production","hostname":"admin.\(base)","moves":true,"protected":true},
                      {"service":"web","project":"Shop","environment":"production","hostname":"shop.example.com","moves":false,"protected":false}]}
        """
        return try APIClient.jsonDecoder.decode(Publishing.self, from: Data(json.utf8))
    }

    private let useless = "the Cloudflare token cannot make tunnels in this account: it needs Account → Cloudflare Tunnel → Edit"
    private let inactive = "not active at Cloudflare yet: change its nameservers where it was bought"

    @Test func beginsWithTheTokenUntilOneIsOfUse() throws {
        #expect(try state(connected: false).step == .token)
        #expect(try state(connected: false).tokenProblem == nil)
        #expect(try state().step == .token)
        #expect(try state().tokenProblem == "The token reaches no domains.")
        #expect(try state(problem: "Cloudflare did not answer").tokenProblem == "Cloudflare did not answer")
        let without = try state(zones: #"[{"name":"acme.dev","problem":"\#(useless)"}]"#)
        #expect(without.step == .token)
        #expect(without.tokenProblem == useless)
    }

    @Test func thenWithTheDomain() throws {
        let some = try state(zones: #"[{"name":"new.dev","problem":"\#(inactive)"},{"name":"acme.dev"}]"#)
        #expect(some.step == .domain)
        #expect(some.tokenProblem == nil)
        #expect(some.usable.map(\.name) == ["acme.dev"])
        #expect(some.unusable.map(\.name) == ["new.dev"])
        // Another token would not help: the domain says what does.
        let waiting = try state(zones: #"[{"name":"new.dev","problem":"\#(inactive)"}]"#)
        #expect(waiting.step == .domain)
        #expect(waiting.usable.isEmpty)
        #expect(try state(private: false).step == .progress)
    }

    @Test func theFreeNameComesFirst() throws {
        let one = try state(free: #"{"name":"k7f3q.servera.run","accounts":[{"id":"a1","name":"Home"}]}"#)
        #expect(one.step == .domain)
        #expect(one.usable == [.init(name: "k7f3q.servera.run", account: "a1", title: "k7f3q.servera.run (free)")])
        #expect(one.lines(under: "k7f3q.servera.run").prefix(2).map(\.address) == ["k7f3q.servera.run", "web.k7f3q.servera.run"])
        let two = try state(zones: #"[{"name":"acme.dev"}]"#, free: #"{"name":"k7f3q.servera.run","accounts":[{"id":"a1","name":"Home"},{"id":"a2","name":"Work"}]}"#)
        #expect(two.usable.map(\.title) == ["k7f3q.servera.run (Home)", "k7f3q.servera.run (Work)", "acme.dev"])
        // A token made for a domain only: that way is open, and the other says what it takes.
        let lacks = #"{"name":"k7f3q.servera.run","accounts":[],"problem":"the Cloudflare token lacks a permission: Cloudflare Pages"}"#
        #expect(try state(zones: #"[{"name":"acme.dev"}]"#, free: lacks).usable.map(\.name) == ["acme.dev"])
        #expect(try state(free: lacks).step == .token)
        #expect(try state(free: lacks).tokenProblem == "the Cloudflare token lacks a permission: Cloudflare Pages")
    }

    @Test func addressesUnderTheDomain() throws {
        let lines = try state().lines(under: "acme.dev")
        #expect(lines.map(\.name) == ["Dashboard", "web", "admin", "web"])
        #expect(lines.map(\.address) == ["servera.acme.dev", "web.acme.dev", "admin.acme.dev", "shop.example.com"])
        #expect(lines.map(\.teamOnly) == [false, false, true, false])
        #expect(Set(lines.map(\.id)).count == lines.count)
    }

    @Test func addressesOnceItIsOpen() throws {
        let lines = try state(private: false).lines()
        #expect(lines.map(\.address) == ["servera.acme.dev", "web.acme.dev", "admin.acme.dev", "shop.example.com"])
        #expect(lines[1].url == URL(string: "https://web.acme.dev"))
        #expect(Publishing.Line(id: 0, name: "web", address: "*.acme.dev").url == nil)
    }

    @Test func tokenFormHasItsPermissionsChosen() throws {
        let form = try #require(URLComponents(string: Publishing.newToken))
        #expect(form.host == "dash.cloudflare.com")
        #expect(form.queryItems?.first { $0.name == "permissionGroupKeys" }?.value ==
                #"[{"key":"argotunnel","type":"edit"},{"key":"workers_scripts","type":"edit"},{"key":"page","type":"edit"},{"key":"connectivity_directory","type":"admin"},{"key":"account_settings","type":"read"},{"key":"zone","type":"read"},{"key":"dns","type":"edit"}]"#)
    }

    /// The app goes on at this Mac's own address; only what it opens in a browser follows.
    @Test func dashboardOpensWhereItIs() throws {
        let mac = Installation(id: UUID(), server: URL(string: "http://127.0.0.1:4081")!, deviceID: UUID(), userName: "", userEmail: "", version: "",
                               local: .init(publicURL: URL(string: "https://k7f3q.servera.run")!, appsPort: 4080))
        defer { mac.publishedURL = nil }
        #expect(mac.dashboardURL.absoluteString == "http://k7f3q.servera.run.localhost:4080")
        #expect(mac.dashboardURL.place == "k7f3q.servera.run.localhost:4080")
        mac.publishedURL = URL(string: "https://servera.acme.dev")
        #expect(mac.dashboardURL.place == "servera.acme.dev")
        #expect(mac.server.absoluteString == "http://127.0.0.1:4081")
        mac.publishedURL = nil
        #expect(mac.dashboardURL == mac.ownDashboardURL)
    }

    @Test func theFreeNameWaits() {
        #expect(Publishing.waiting("k7f3q.servera.run") == "\("k7f3q.servera.run".breaking) opens when you publish")
        #expect(Publishing.waiting("apps.acme.dev") == nil)
        #expect(Publishing.waiting(nil) == nil)
    }

    @Test func waitingForCloudflare() {
        #expect(ImportWords.dns("ready", "Cloudflare") == "Waiting for Cloudflare")
        #expect(ImportWords.dns("ready", nil) == "Waiting for certificate")
        #expect(ImportWords.dns("local", nil) == "On this computer only")
    }
}
