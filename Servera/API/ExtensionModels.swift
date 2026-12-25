import Foundation

// Extensions as the server tells of them (ADR 0129, docs/architecture/extensions.md there). What an
// extension puts on its page was written by somebody else and may come from a newer server: it is read
// block by block and row by row, and what this version does not know never costs the rest of the page.

/// An extension that is installed, ready to be drawn.
struct InstalledExtension: Decodable, Sendable, Identifiable, Equatable {
    /// Whether Servera read its code, and where it comes from: "github.com/someone/night-lamp".
    struct Standing: Decodable, Sendable, Equatable {
        let reviewed: Bool
        let from: String
    }
    struct Update: Decodable, Sendable, Equatable { let version: String? }

    let id: UUID
    let name: String
    let about: String
    let version: String
    let standing: Standing
    let tone: Tone
    let busy: Bool
    /// How it is, in a word or two: "Running", "Starting", "Leaving".
    let label: String
    let heardAt: Date?
    /// Off when it has not been heard from: its pages stay, its buttons do nothing.
    let answers: Bool
    /// Being removed: it takes back what it made, and nothing can be pressed on it any more.
    let isLeaving: Bool
    let update: Update?

    private enum Keys: CodingKey { case id, name, about, version, standing, tone, busy, label, heardAt, answers, state, update }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        about = c.maybe(.about) ?? ""
        version = c.maybe(.version) ?? ""
        // What does not say that it was reviewed was not.
        standing = c.maybe(.standing) ?? Standing(reviewed: false, from: "")
        tone = c.maybe(.tone) ?? .neutral
        busy = c.maybe(.busy) ?? false
        label = c.maybe(.label) ?? ""
        heardAt = c.maybe(.heardAt)
        answers = c.maybe(.answers) ?? false
        isLeaving = c.maybe(.state) == "leaving"
        update = c.maybe(.update)
    }
}

/// What became of a button of an extension.
struct ExtensionPress: Decodable, Sendable, Equatable {
    let id: String
    /// waiting, taken, done, failed, not-taken or unknown.
    let state: String
    var say: String?
    /// The page to go to.
    var open: String?
    /// What is wrong with an answer, by its field.
    var fields: [String: String]?

    var isOver: Bool { state != "waiting" && state != "taken" }
}

/// A page of an extension: `extui.View`.
enum ExtUI {
    struct Page: Decodable, Sendable, Equatable {
        let page: String
        let title: String
        /// The page it lies under; none for the first.
        let under: String?
        let state: State?
        let main: Button?
        let second: Button?
        let menu: [Button]
        let blocks: [Block]

        private enum Keys: CodingKey { case page, title, under, state, main, second, menu, blocks }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            page = try c.decode(String.self, forKey: .page)
            title = c.maybe(.title) ?? ""
            under = c.maybe(.under)
            state = c.maybe(.state)
            main = c.maybe(.main)
            second = c.maybe(.second)
            menu = c.each(.menu)
            blocks = c.each(.blocks)
        }

        /// The same button as it is now, for one that was opened before the page changed.
        func button(like old: Button) -> Button? {
            let ofPage = [main, second].compactMap { $0 } + menu
            let ofBlocks = blocks.flatMap { block in [block.add].compactMap { $0 } + block.rows.flatMap { [$0.press].compactMap { $0 } + $0.menu } }
            return (ofPage + ofBlocks).first { $0.id == old.id }
        }

        /// What a button is about, where it stands on a row.
        func row(of button: Button) -> String? { button.row.flatMap { id in blocks.first { $0.id == button.block }?.rows.first { $0.id == id }?.title } }
    }

    struct State: Decodable, Sendable, Equatable {
        /// As it came: a tone of a newer server is drawn as neutral.
        let tone: String
        let busy: Bool
        let text: String?
        let note: String?

        private enum Keys: CodingKey { case tone, busy, text, note }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            tone = c.maybe(.tone) ?? "neutral"
            busy = c.maybe(.busy) ?? false
            text = c.maybe(.text)
            note = c.maybe(.note)
        }

        var color: Tone { Tone(rawValue: tone) ?? .neutral }
    }

    struct Block: Decodable, Sendable, Equatable, Identifiable {
        let id: String
        let kind: String
        let title: String?
        let rows: [Row]
        let add: Button?
        let empty: String?
        let items: [Figure]
        let unit: String?
        let from: Date?
        let step: Double?
        let series: [Series]
        let lines: [String]

        private enum Keys: CodingKey { case id, kind, title, rows, add, empty, items, unit, from, step, series, lines }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            id = try c.decode(String.self, forKey: .id)
            kind = try c.decode(String.self, forKey: .kind)
            title = c.maybe(.title)
            rows = c.each(.rows)
            add = c.maybe(.add)
            empty = c.maybe(.empty)
            items = c.each(.items)
            unit = c.maybe(.unit)
            from = c.maybe(.from)
            step = c.maybe(.step)
            series = c.each(.series)
            lines = c.each(.lines)
        }

        /// What is drawn, and what the test writes its outline from.
        enum Part: Equatable {
            /// Rows, what stands there without any, and the button that ends them.
            case rows([Row], empty: String, add: Button?)
            case figures([Figure])
            case chart([Series])
            case log([String])
            /// Of a newer server than this app knows.
            case unknown
        }

        var part: Part {
            switch kind {
            case "rows": .rows(rows, empty: empty ?? "Nothing here", add: add)
            case "figures": .figures(items)
            case "chart": .chart(series)
            case "log": .log(lines)
            default: .unknown
            }
        }
    }

    struct Row: Decodable, Sendable, Equatable, Identifiable {
        let id: String
        let title: String
        let state: State?
        let note: String?
        let value: Value?
        let open: Open?
        let press: Button?
        let menu: [Button]

        private enum Keys: CodingKey { case id, title, state, note, value, open, press, menu }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            id = try c.decode(String.self, forKey: .id)
            title = try c.decode(String.self, forKey: .title)
            state = c.maybe(.state)
            note = c.maybe(.note)
            value = c.maybe(.value)
            open = c.maybe(.open)
            press = c.maybe(.press)
            menu = c.each(.menu)
        }
    }

    /// Words, or a time that is said as how long ago it was.
    struct Value: Decodable, Sendable, Equatable {
        let text: String
        let at: Date?

        private enum Keys: CodingKey { case text, at }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            text = try c.decode(String.self, forKey: .text)
            at = c.maybe(.at)
        }

        func says(now: Date = .now) -> String { at.map { Format.ago($0, now: now) } ?? text }
    }

    struct Figure: Decodable, Sendable, Equatable {
        let label: String
        let value: Value
    }

    struct Series: Decodable, Sendable, Equatable {
        let name: String
        /// Nothing where nothing was measured.
        let values: [Double?]
    }

    /// Where a row leads.
    struct Open: Decodable, Sendable, Equatable {
        let page: String?
        let projectId: UUID?
        let environmentId: UUID?
        let serviceId: UUID?
        let deploymentId: UUID?
        let url: String?

        private enum Keys: CodingKey { case page, projectId, environmentId, serviceId, deploymentId, url }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            page = c.maybe(.page)
            projectId = c.maybe(.projectId)
            environmentId = c.maybe(.environmentId)
            serviceId = c.maybe(.serviceId)
            deploymentId = c.maybe(.deploymentId)
            url = c.maybe(.url)
        }

        enum Way: Equatable {
            /// Another page of the extension.
            case page(String)
            /// Outside Servera, in the browser.
            case link(URL)
            case place(Place)
        }

        var way: Way? {
            if let page { return .page(page) }
            if let url { return URL(string: url).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? .link($0) : nil } }
            guard let projectId else { return nil }
            var place = Place()
            (place.project, place.environment, place.service, place.deployment) = (projectId, environmentId, serviceId, serviceId == nil ? nil : deploymentId)
            if place.deployment != nil { place.servicePlace = .deployments }
            return .place(place)
        }
    }

    /// Something to press. Action, block, row and seen go back as they came.
    struct Button: Decodable, Sendable, Equatable, Identifiable {
        let action: String
        let block: String?
        let row: String?
        let label: String
        let danger: Bool
        /// Stands for what the button said and asked: a press is refused when it is no longer that.
        let seen: String
        let confirm: String?
        /// The button of its dialog.
        let submit: String?
        let fields: [Field]

        private enum Keys: CodingKey { case action, block, row, label, danger, seen, confirm, submit, fields }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            action = try c.decode(String.self, forKey: .action)
            block = c.maybe(.block)
            row = c.maybe(.row)
            label = try c.decode(String.self, forKey: .label)
            danger = c.maybe(.danger) ?? false
            seen = try c.decode(String.self, forKey: .seen)
            confirm = c.maybe(.confirm)
            submit = c.maybe(.submit)
            // Without one of its fields it would ask for less than it needs: then there is no button.
            fields = try c.decodeIfPresent([Field].self, forKey: .fields) ?? []
        }

        var id: String { "\(spot)/\(action)" }
        /// Where it stands: a row, a block, or the page itself. What came of it is said there.
        var spot: String { "\(block ?? "")/\(row ?? "")" }
        var asks: Bool { confirm?.isEmpty == false || !fields.isEmpty }
        /// "Assign…" as the title of its dialog.
        var name: String { label.hasSuffix("…") ? String(label.dropLast()) : label }
    }

    struct Field: Decodable, Sendable, Equatable, Identifiable {
        struct Option: Decodable, Sendable, Equatable { let value: String; let label: String }

        let id: String
        /// text, lines, number, switch or choice.
        let kind: String
        let label: String
        let required: Bool
        let value: JSONValue
        /// The letters it may have.
        let max: Int?
        let least: Double?
        let most: Double?
        let options: [Option]

        private enum Keys: CodingKey { case id, kind, label, required, value, max, least, most, options }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            id = try c.decode(String.self, forKey: .id)
            kind = try c.decode(String.self, forKey: .kind)
            label = try c.decode(String.self, forKey: .label)
            required = c.maybe(.required) ?? false
            value = c.maybe(.value) ?? .null
            max = c.maybe(.max)
            least = c.maybe(.least)
            most = c.maybe(.most)
            options = c.each(.options)
        }
    }
}

// MARK: - A form's answers

extension ExtUI.Field {
    static let kinds = ["text", "lines", "number", "switch", "choice"]
    var isKnown: Bool { Self.kinds.contains(kind) }

    /// What it holds when the form opens, as it is typed.
    var typed: String {
        switch kind {
        case "number": value.double.map(Self.plain) ?? ""
        case "switch": value.bool == true ? "true" : ""
        // One that is no longer there is not chosen.
        case "choice": options.contains { $0.value == value.string } ? value.string ?? "" : ""
        default: value.string ?? ""
        }
    }

    private static func plain(_ n: Double) -> String { n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n) }

    /// A number however its decimals are typed.
    private static func number(_ text: String) -> Double? { Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0.isFinite ? $0 : nil } }

    /// What is sent for what was typed; null where nothing was.
    func answer(_ typed: String) -> JSONValue {
        switch kind {
        case "switch": .bool(typed == "true")
        case "number": .number(Self.number(typed))
        default: typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .null : .string(typed)
        }
    }

    /// What is wrong with it, in the server's words for it.
    func wants(_ typed: String) -> String? {
        guard isKnown else { return required ? "This needs a newer version of the app" : nil }
        if kind == "switch" { return nil }
        if typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return required ? "Required" : nil }
        switch kind {
        case "number":
            guard let n = Self.number(typed) else { return "This is not a number" }
            if let least, n < least { return "At least \(Self.plain(least))" }
            if let most, n > most { return "At most \(Self.plain(most))" }
        case "choice": break
        default:
            let most = max ?? (kind == "lines" ? 10_000 : 200)
            if typed.unicodeScalars.count > most { return "At most \(most) letters" }
        }
        return nil
    }
}
