import Foundation

// How Servera says things, the same in the dashboard, both apps, the command line and the server's
// own sentences: Shared/words.json is a copy of the server's internal/words/words.json
// (scripts/sync-words.sh there), and a test fails when what is written here differs from it.

/// How something is, in a colour.
enum Tone: String, Decodable, Sendable {
    case success, warning, danger, neutral, change
}

/// A state in one word, with its colour, and whether work is under way.
struct Word: Decodable, Sendable, Hashable {
    let label: String
    let tone: Tone
    var busy = false

    init(_ label: String, _ tone: Tone, busy: Bool = false) {
        self.label = label
        self.tone = tone
        self.busy = busy
    }

    private enum CodingKeys: CodingKey { case label, tone, busy }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        tone = try c.decode(Tone.self, forKey: .tone)
        busy = try c.decodeIfPresent(Bool.self, forKey: .busy) ?? false
    }
}

enum Words {
    private struct File: Decodable, Sendable {
        let service: [String: Word]
        let lastFailed, lastHeld: Word
        let deployment: [String: Word]
        let needs: [String: Word]
        let rank: [String: Word]
    }

    private static let file: File = {
        guard let url = Bundle.main.url(forResource: "words", withExtension: "json"),
              let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data)
        else { fatalError("words.json is not in the app") }
        return file
    }()

    /// A service in one word: "Online", "Down", "Asleep".
    static func service(_ state: String) -> Word { file.service[state] ?? Word(state, .neutral) }
    /// A deployment in one word: "Building", "Live", "Failed".
    static func deployment(_ status: String) -> Word { file.deployment[status] ?? Word(status, .neutral) }
    /// Beside the word when the newest deployment failed and an older one still serves.
    static var lastFailed: Word { file.lastFailed }
    /// The same, when it did not fail but was held back.
    static var lastHeld: Word { file.lastHeld }

    /// What a deployment was held back for (ADR 0105), from the sentence it ended with: "/checkout answers
    /// 500 on the new version". None for one that ended in any other way.
    static func held(_ detail: String?) -> String? {
        (detail ?? "").wholeMatch(of: #/Not switched: ([\s\S]+?)\.?(?: Visitors still have the version before\.)?/#).map { String($0.1) }
    }
    /// The heading of a group in the list of what needs a person.
    static func rank(_ rank: String) -> Word { file.rank[rank] ?? Word(rank, .neutral) }

    /// Why, where there is room for one line: up to the first stop.
    static func brief(_ detail: String) -> String {
        String(detail.prefix(upTo: detail.firstRange(of: #/[.:;](\s|$)/#)?.lowerBound ?? detail.endIndex))
    }

    /// The state of the one list: "All fine", "2 need you", "Cannot check".
    static func needs(_ state: String, count: Int, broken: Bool) -> Word {
        guard state == "needs" else { return file.needs[state] ?? Word("Cannot check", .neutral) }
        let word = file.needs[count == 1 ? "one" : "many"]!
        return Word(word.label.replacing("{n}", with: String(count)), broken ? .danger : .warning)
    }
}
