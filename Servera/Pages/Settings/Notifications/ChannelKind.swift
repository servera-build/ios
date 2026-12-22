import Foundation

/// Where a channel goes, in the order they are offered.
enum ChannelKind: String, CaseIterable, Identifiable {
    case slack, discord, telegram, email, webhook

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    /// What a channel is called when nobody named it: where it goes, or its kind, counted when that is
    /// taken.
    func name(for target: ChannelTarget, taken: [String]) -> String {
        let place: String? = switch self {
        case .slack, .discord: nil
        case .telegram: target.chatName
        case .email: target.email
        case .webhook: target.url.flatMap { URLComponents(string: $0) }.flatMap { c in c.host.map { h in c.port.map { "\(h):\($0)" } ?? h } }
        }
        let name = place.flatMap { $0.isEmpty ? nil : $0 } ?? label
        return name.counted(taken)
    }
}

extension String {
    /// A name nobody has: itself, or with the first number that is free.
    func counted(_ taken: [String]) -> String {
        guard taken.contains(self) else { return self }
        var n = 2
        while taken.contains("\(self) \(n)") { n += 1 }
        return "\(self) \(n)"
    }
}

/// What reaches a channel, as far as it is known; on a change, only what is new.
struct ChannelTarget: Equatable {
    var url: String?
    var botToken: String?
    var chatId: String?
    var chatName: String?
    var email: String?

    /// The same after a change.
    func with(_ new: ChannelTarget) -> ChannelTarget {
        ChannelTarget(url: new.url ?? url, botToken: new.botToken ?? botToken, chatId: new.chatId ?? chatId, chatName: new.chatName ?? chatName, email: new.email ?? email)
    }

    var fields: [String: JSONValue] {
        ["url": url, "botToken": botToken, "chatId": chatId, "chatName": chatName, "email": email].compactMapValues { $0.map(JSONValue.string) }
    }
}

/// What a channel is told: what fails, everything, or only of the servers. `some` is a list made
/// through the API.
enum ChannelScope: Hashable {
    case problems, all, servers, some

    init(_ events: [String], in d: SetNotifications) {
        let these = Set(events)
        self = these == Set(d.events) || these == ["*"] ? .all : these == Set(d.problems) ? .problems : these == Set(d.platformEvents) ? .servers : .some
    }

    func events(in d: SetNotifications) -> [String] {
        switch self {
        case .problems: d.problems
        case .servers: d.platformEvents
        case .all, .some: ["*"]
        }
    }
}

extension SetNotifications {
    /// What fails, and when it works again; a Servera before it named them has the same list here.
    var problems: [String] {
        problemEvents ?? events.filter { !["deployment.started", "deployment.succeeded", "deployment.removed", "database.rebuilt"].contains($0) }
    }
}

extension [SetChannel] {
    /// Why the email server cannot go yet: the channels that would fall silent with it.
    var stillSending: String? {
        let names = filter { $0.kind == "email" }.map(\.name)
        if names.isEmpty { return nil }
        return names.count == 1 ? "\(names[0]) sends its emails through it. Delete that channel first." : "\([String].listed(names)) send their emails through it. Delete those channels first."
    }
}

extension SetProblem {
    /// What went wrong and what to do, in one line.
    var line: String { fix.map { "\(summary). \($0)" } ?? summary }
}
