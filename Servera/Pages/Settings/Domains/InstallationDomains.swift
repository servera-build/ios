import Foundation

/// Where the installation is, and where it is on its way to (GET /settings/domains, ADR 0095).
struct InstallationDomains: Decodable, Sendable, Equatable {
    struct Record: Decodable, Sendable, Equatable { let type: String; let name: String; let value: String }
    struct Check: Decodable, Sendable, Equatable { let host: String; let ok: Bool; let detail: String }
    struct Move: Decodable, Sendable, Equatable {
        let panel: String
        let base: String
        let records: [Record]?
        let checks: [Check]?
        let proven: Bool
        let renames: Int
        let error: String?
        let origin: String
    }
    struct Previous: Decodable, Sendable, Equatable { let panel: String; let base: String }
    struct Todo: Decodable, Sendable, Equatable, Identifiable {
        struct Value: Decodable, Sendable, Equatable { let label: String; let value: String }
        let id: String
        let state: String
        let title: String
        let detail: String
        let items: [String]?
        let values: [Value]?
    }

    let panel: String
    let base: String
    let panelUrl: String
    var free = false
    var fixed = false
    var tunnel = false
    var freeNameError: String?
    var signInProviders = 0
    /// How many people’s passkeys stop working when the dashboard moves (ADR 0111).
    var passkeys: Int?
    var move: Move?
    var previous: Previous?
    var todo: [Todo]?
}

/// What the server says about two names someone chose.
struct DomainNamesCheck: Decodable, Sendable {
    struct Problem: Decodable, Sendable { let field: String; let message: String }
    let valid: Bool
    let problems: [Problem]?
    let renames: [Empty]?
    let certificateWarning: Bool
}

struct DomainNames: Encodable, Sendable, Equatable {
    var panel: String
    var base: String

    /// The names under a domain a person types: the dashboard at servera.<it>, services under apps.<it>.
    init(under domain: String) {
        var d = Self.name(domain)
        if d.hasPrefix(".") { d.removeFirst() }
        if d.hasSuffix(".") { d.removeLast() }
        panel = d.isEmpty ? "" : "servera.\(d)"
        base = d.isEmpty ? "" : "apps.\(d)"
    }

    init(panel: String, base: String) {
        self.panel = Self.name(panel)
        self.base = Self.name(base)
    }

    /// A name as it is typed or pasted: "https://Servera.Acme.dev/" and "*.apps.acme.dev" are names too.
    private static func name(_ typed: String) -> String {
        typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacing(/^https?:\/\//, with: "").replacing(/[\/:?#].*$/, with: "").replacing(/^\*\./, with: "")
    }

    /// The domain that names are managed under: "acme.dev" for servera.acme.dev and *.apps.acme.dev.
    static func shared(_ names: [String]) -> String? {
        let parts = names.map { Array($0.replacing(/^\*\./, with: "").split(separator: ".").reversed()) }
        guard let first = parts.first else { return nil }
        var n = 0
        while n < first.count, parts.dropFirst().allSatisfy({ $0.count > n && $0[n] == first[n] }) { n += 1 }
        // One name alone is managed one step up: its own record is made there.
        if parts.count == 1 { n = max(2, first.count - 1) }
        return n >= 2 ? first.prefix(n).reversed().joined(separator: ".") : nil
    }
}

/// How one new name stands, from what the server found when it asked it.
struct NameStanding: Equatable {
    enum Is { case ready, waiting, wrong }
    let `is`: Is
    /// In a few words, beside the name.
    let says: String
    /// The same in the middle of a sentence.
    var why: String?
    /// What to do about it.
    var fix: String?

    init(_ check: InstallationDomains.Check?) {
        guard check?.ok != true else { (self.is, says) = (.ready, "Ready"); return }
        let found = (check?.detail.replacing(check?.host ?? "", with: "") ?? "").trimmingCharacters(in: .whitespaces)
        switch true {
        case found.isEmpty || found == "Checking…": (self.is, says) = (.waiting, "Looking…")
        case found.hasPrefix("does not resolve"): (self.is, says, why) = (.waiting, "No record yet", "no DNS record yet")
        case found.hasPrefix("points here"): (self.is, says, why) = (.waiting, "Waiting for certificate", "waiting for its certificate")
        case found.hasPrefix("does not answer"):
            (self.is, says, why) = (.wrong, "Does not answer", "it does not answer")
            fix = "Compare the record, and check that a firewall leaves ports 80 and 443 open."
        case found.hasPrefix("answers"):
            (self.is, says, why) = (.wrong, "Points elsewhere", "it points elsewhere")
            fix = "Another server answers there. Change the record to the value above."
        default:
            (self.is, says, why) = (.wrong, "Could not be checked", "it could not be checked")
            fix = found.replacing(/^:\s*/, with: "").asSentence
        }
    }
}

extension InstallationDomains {
    /// A name a move brings, with the records it needs and how it stands.
    struct NewName: Identifiable, Equatable {
        let name: String
        let records: [Record]
        let standing: NameStanding
        var id: String { name }
    }

    /// A name that stays has its records already; it is listed only when it stopped answering,
    /// because the move waits for it.
    var newNames: [NewName] {
        guard let m = move else { return [] }
        func records(_ name: String) -> [Record] { (m.records ?? []).filter { $0.name == name } }
        let checks = m.checks ?? []
        let panelCheck = checks.first { $0.host == m.panel }
        let baseCheck = checks.first { $0.host != m.panel && $0.host.hasSuffix(".\(m.base)") }
        var out: [NewName] = []
        if m.panel != panel {
            out.append(NewName(name: m.panel, records: records(m.panel), standing: NameStanding(panelCheck)))
        } else if let panelCheck, NameStanding(panelCheck).is == .wrong {
            out.append(NewName(name: m.panel, records: [], standing: NameStanding(panelCheck)))
        }
        if m.base != base { out.append(NewName(name: "*.\(m.base)", records: records("*.\(m.base)"), standing: NameStanding(baseCheck))) }
        return out
    }

    /// The installer asked for the move: it goes by itself once the names are ready, unless sign-in
    /// providers must learn the new address first.
    var movesByItself: Bool { move?.origin == "env" && (move?.panel == panel || signInProviders == 0) }

    /// What the row of an address that is about to change says under it.
    func moveNote(base which: Bool) -> (text: String, tone: Tone)? {
        guard let m = move, which ? m.base != base : m.panel != panel else { return nil }
        let name = which ? "*.\(m.base)" : m.panel
        // One reason for both: it stands under the first of them.
        if movesByItself, let error = m.error { return ("Could not move to \(name)\(which && m.panel != panel ? "" : ": \(error)")", .danger) }
        if m.proven, !movesByItself { return ("Ready to move to \(name)", .warning) }
        let why = newNames.first { $0.name == name }?.standing.why
        return ("Moving to \(name)\(why.map { ": \($0)" } ?? "")", .warning)
    }
}
