import Foundation
import Testing
@testable import Servera

/// The token of an installation goes to that installation and to nobody else.
struct TokenTests {
    private let client = APIClient(server: URL(string: "https://panel.example.com")!, token: "secret")

    private func sent(_ address: String) -> String? { client.request(at: address)?.value(forHTTPHeaderField: "Authorization") }

    @Test func goesToTheInstallation() {
        #expect(sent("/api/v1/projects/1/logo") == "Bearer secret")
        #expect(sent("https://panel.example.com/api/v1/avatar") == "Bearer secret")
    }

    @Test func goesNowhereElse() {
        for address in ["https://pictures.example.com/a.png", "//pictures.example.com/a.png", "http://panel.example.com/a.png", "https://panel.example.com:8443/a.png",
                        "https://panel.example.com@pictures.example.com/a.png"] {
            #expect(client.request(at: address) != nil && sent(address) == nil, "\(address)")
        }
    }
}
