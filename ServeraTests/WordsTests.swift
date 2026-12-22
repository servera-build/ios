import Foundation
import Testing
@testable import Servera

/// Every case of Shared/words.json, which the dashboard, the command line and the server read too:
/// what this app writes may not differ from it in a letter.
struct WordsTests {
    private struct File: Decodable {
        struct Format: Decodable {
            struct Ago: Decodable { let seconds: Double; let text: String }
            struct Milliseconds: Decodable { let ms: Double; let text: String }
            struct Bytes: Decodable { let bytes: Double; let text: String }
            struct Value: Decodable { let value: Double; let text: String }
            struct Count: Decodable { let value: Int; let text: String; let short: String }
            let ago: [Ago]
            let duration, latency: [Milliseconds]
            let bytes: [Bytes]
            let percent: [Value]
            let count: [Count]
        }
        let service, deployment, needs, rank: [String: Word]
        let lastFailed: Word
        let never: [String: String]
        let format: Format
    }

    private let file: File

    init() throws {
        let url = try #require(Bundle.main.url(forResource: "words", withExtension: "json"))
        file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    }

    @Test func states() {
        #expect(!file.service.isEmpty && !file.deployment.isEmpty && !file.rank.isEmpty)
        for (name, word) in file.service { #expect(Words.service(name) == word, "service \(name)") }
        for (name, word) in file.deployment { #expect(Words.deployment(name) == word, "deployment \(name)") }
        for (name, word) in file.rank { #expect(Words.rank(name) == word, "rank \(name)") }
        #expect(Words.lastFailed == file.lastFailed)
    }

    @Test func needs() {
        #expect(Words.needs("fine", count: 0, broken: false) == file.needs["fine"])
        #expect(Words.needs("unknown", count: 0, broken: false) == file.needs["unknown"])
        #expect(Words.needs("needs", count: 1, broken: true).label == file.needs["one"]?.label)
        #expect(Words.needs("needs", count: 3, broken: true).label == file.needs["many"]?.label.replacing("{n}", with: "3"))
        #expect(Words.needs("needs", count: 3, broken: true).tone == .danger)
        #expect(Words.needs("needs", count: 3, broken: false).tone == .warning, "what only waits is not red")
        #expect(Words.needs("something new", count: 2, broken: true).label == file.needs["unknown"]?.label)
    }

    @Test func brief() {
        #expect(Words.brief("It ran out of memory: it used 512 MB, the most it may.") == "It ran out of memory")
        #expect(Words.brief("4.1 GB of 80 GB is free. Builds stop when it is full.") == "4.1 GB of 80 GB is free")
        #expect(Words.brief("No answer from pay.example.com") == "No answer from pay.example.com")
    }

    /// Every status the app knows has a word, and none is one no screen shows.
    @Test func deployments() {
        for status in ["waiting", "moving", "queued", "building", "deploying", "active", "failed", "crashed", "removed", "cancelled", "skipped"] {
            #expect(file.deployment[status] != nil, "\(status) has no word")
            #expect(DeploymentStatus(rawValue: status) != nil, "\(status) is unknown to the app")
            #expect(DeploymentTone.label(DeploymentStatus(rawValue: status) ?? .unknown) == file.deployment[status]?.label)
        }
        let shown = [file.service, file.deployment, file.needs, file.rank].flatMap { $0.values.map(\.label) }
        for word in file.never.keys { #expect(!shown.contains(word), "\(word) is a word no screen shows") }
    }

    @Test func ago() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        #expect(!file.format.ago.isEmpty)
        for c in file.format.ago { #expect(Format.ago(now.addingTimeInterval(-c.seconds), now: now) == c.text, "\(c.seconds) s") }
        #expect(Format.ago(nil) == "—")
    }

    @Test func lengthsAndSizes() {
        let format = file.format
        #expect(!format.duration.isEmpty && !format.latency.isEmpty && !format.bytes.isEmpty && !format.percent.isEmpty && !format.count.isEmpty)
        for c in format.duration { #expect(Format.duration(c.ms / 1000) == c.text, "\(c.ms) ms") }
        for c in format.latency { #expect(Format.latency(c.ms) == c.text, "\(c.ms) ms") }
        for c in format.bytes { #expect(Format.bytes(c.bytes) == c.text, "\(c.bytes) bytes") }
        for c in format.percent { #expect(Format.percent(c.value) == c.text, "\(c.value)") }
        for c in format.count {
            #expect(Format.count(c.value) == c.text, "\(c.value)")
            #expect(Format.short(Double(c.value)) == c.short, "\(c.value), short")
        }
    }
}
