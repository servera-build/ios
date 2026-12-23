import SwiftUI
import Testing
@testable import Servera

/// Where a long address may go on in the next line: a zero-width space stands there.
struct HostNameTests {
    private func parts(_ name: String) -> [String] { name.breaking.components(separatedBy: "\u{200B}") }

    @Test func breaksBeforeWhatJoinsItsPartsAndAfterAHyphen() {
        #expect(parts("my-shop.up.acme.example") == ["my-", "shop", ".up", ".acme", ".example"])
        #expect(parts("api.servera.internal:3000") == ["api", ".servera", ".internal", ":3000"])
        #expect(parts("STRIPE_KEY is empty") == ["STRIPE_", "KEY is empty"])
    }

    @Test func leavesAloneWhatIsNoPlaceToBreak() {
        #expect(parts("https://acme.example") == ["https://acme", ".example"])
        #expect(parts("*.acme.example") == ["*", ".acme", ".example"])
        #expect(parts("The last one failed. Try again.") == ["The last one failed. Try again."])
        #expect(parts("") == [""])
    }

    @Test func inASentenceOnlyALongNameBreaks() {
        #expect("fra-1 runs version v0.1.0-rc.43".breaking(at: .large) == "fra-1 runs version v0.1.0-rc.43")
        #expect("Get acme.servera.example.com first".breaking(at: .large) == "Get \("acme.servera.example.com".breaking) first")
        #expect("runs v0.1.0-rc.43".breaking(at: .accessibility1) == "runs v0.1.0-rc.43".breaking)
        #expect("db.example.com".breaking(at: .large) == "db.example.com".breaking)
    }
}
