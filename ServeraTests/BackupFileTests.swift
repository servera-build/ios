import Foundation
import Testing
@testable import Servera

/// A backup's file is only kept when it is the one that was made.
@Suite(.serialized)
struct BackupFileTests {
    /// Answers for a host of its own.
    private final class Storage: URLProtocol, @unchecked Sendable {
        static let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "backups.test" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let kind = request.url!.lastPathComponent
            let answer = HTTPURLResponse(url: request.url!, statusCode: kind == "refused" ? 409 : 200, httpVersion: nil,
                                         headerFields: kind == "old" ? [:] : ["X-Content-SHA256": kind == "broken" ? "0123" : Self.abc])!
            client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data((kind == "refused" ? #"{"error":"its server does not answer"}"# : "abc").utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func download(_ kind: String) async throws -> String {
        URLProtocol.registerClass(Storage.self)
        defer { URLProtocol.unregisterClass(Storage.self) }
        let file = try await APIClient(server: URL(string: "http://backups.test")!, token: nil).download("/\(kind)") { _ in }
        defer { try? FileManager.default.removeItem(at: file) }
        return try String(contentsOf: file, encoding: .utf8)
    }

    @Test func keepsTheOneThatWasMade() async throws {
        #expect(try await download("good") == "abc")
        // An older installation does not say what it should be.
        #expect(try await download("old") == "abc")
    }

    @Test func refusesAnotherOne() async {
        await #expect { _ = try await download("broken") } throws: { $0.localizedDescription.contains("its checksum differs") }
        await #expect { _ = try await download("refused") } throws: { $0.localizedDescription == "Its server does not answer" }
    }
}
