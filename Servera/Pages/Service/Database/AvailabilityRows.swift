import SwiftUI

/// The database's server is lost, and its standby can become the database: said first, and alone.
struct PrimaryLost: View {
    let settings: DatabaseSettings
    @State private var asking = false
    @Environment(Session.self) private var session

    var body: some View {
        if let s = settings.standby {
            let lost = s.primaryNode ?? "Its server", standby = s.node ?? "another server", name = settings.service.name
            let alone = s.takeover?.automatic == true && s.takeover?.fresh == true && s.takeover?.mode == "sync"
            Pane {
                Row("\(lost) is lost", note: alone ? "The standby on \(standby) takes over by itself once most servers agree." : "The standby on \(standby) can take over.", tone: .danger) {
                    if session.isAdmin { Button("Take Over…") { asking = true }.buttonStyle(.pill(.danger, .small)) }
                }
            }
            .confirm("Is \(lost) Really Off?", isPresented: $asking,
                     text: "The standby on \(standby) becomes \(name), with its name, address and variables. If \(lost) still runs somewhere, cut off, what it writes there is lost.",
                     action: "Take Over", typing: name) {
                try await owner("Make the standby \(name)")
                try await settings.promote()
            }
        }
    }
}

/// A copy of a Postgres on another server that follows it (ADR 0032), and whether it takes over by
/// itself.
struct AvailabilityRows: View {
    let settings: DatabaseSettings
    @Environment(Route.self) private var route

    var body: some View {
        if let id = settings.service.standbyOf {
            if let of = settings.project.item(id)?.service {
                Row("Standby of", value: of.name, action: { route.settle { $0.service = id } })
            } else { Row("Standby of", value: "another database") }
        } else if let s = settings.standby {
            if s.state == "none" { NoStandby(settings: settings, status: s) } else { StandbyRow(settings: settings, status: s) }
            if let t = s.takeover, s.state != "none" || t.automatic { TakeoverRow(settings: settings, status: s, takeover: t) }
            ForEach(s.previous, id: \.docker) { LeftBehind(data: $0) }
        } else if let failure = settings.standbyFailure {
            Row("Standby", note: failure, tone: .danger) { WorkButton("Try Again", .secondary, .small) { await settings.loadStandby() } }
        } else {
            Row("Standby") { Skeleton(width: 96) }
        }
    }
}

private struct NoStandby: View {
    let settings: DatabaseSettings
    let status: DBStandby
    @State private var open = false
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route

    var body: some View {
        let reason = status.reason ?? ""
        if !session.isAdmin { Row("Standby", value: "None") }
        // The one thing it takes: another server.
        else if !status.canAdd, reason.contains("second server") { Row("Standby", value: "Needs a second server", action: { route.go { $0.leaveProject(); $0.home = .servers } }) }
        else if !status.canAdd, reason.contains("must be running") { Row("Standby", value: "Needs a running database") }
        else {
            Row("Standby", note: status.canAdd || reason.isEmpty ? nil : "\(reason.sentence).", value: status.canAdd ? nil : "None") {
                if status.canAdd { Button("Add…") { open = true }.buttonStyle(.pill(.secondary, .small)) }
            }
            .dialog(isPresented: $open) { AddStandby(settings: settings) }
        }
    }
}

private struct AddStandby: View {
    let settings: DatabaseSettings
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DialogFrame("Add Standby") {
            VStack(alignment: .leading, spacing: 24) {
                NumberedSteps(steps: ["\(settings.service.name) is copied to another server while it runs, and takes the same memory and disk there.",
                                      "The copy follows it: each write waits until both have it.", "If this server is lost, the copy takes over with nothing lost."])
                if let failure { Trouble(failure) }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Add Standby", .primary) {
                failure = nil
                do { try await settings.addStandby(); dismiss() } catch { failure = error.localizedDescription }
            }
            .dialogButton()
        }
    }
}

private struct StandbyRow: View {
    let settings: DatabaseSettings
    let status: DBStandby
    @State private var asking = false
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        // A phone has no room for a server's name beside another: there it stands under the title.
        let says = status.says, under = !wide && says.problem == nil
        Row("Standby", note: under ? says.value : says.problem, tone: under ? nil : .danger, value: says.busy || under ? nil : says.value) {
            if says.busy { if wide { BusyWords(says.value) } else { Spinner(size: 16) } }
            if status.standby?.id != nil || session.isAdmin {
                RowMenu("More about the standby") {
                    if let id = status.standby?.id { Button("Open Standby") { route.settle { $0.service = id } } }
                    if session.isAdmin {
                        Divider()
                        Button("Remove Standby…", role: .destructive) { asking = true }
                    }
                }
            }
        }
        .confirm("Remove the Standby of \(settings.service.name)?", isPresented: $asking, text: "Its copy is deleted. A new one copies the database again.", action: "Remove") {
            try await owner("Remove the standby of \(settings.service.name)")
            try await settings.removeStandby()
        }
    }
}

extension DBStandby {
    /// Beside its name in grey, and under it when something is wrong.
    var says: (value: String, busy: Bool, problem: String?) {
        let on = node ?? "another server"
        // Nothing is left to follow; what to do about that is said first on the page.
        if primaryLost { return ("On \(on)", false, nil) }
        switch state {
        case "none": return ("None", false, nil)
        case "copying": return ("Copying to \(on)", true, nil)
        case "disconnected": return ("On \(on)", false, "It is not connected, so it no longer follows the database.")
        case "needs-copy": return ("On \(on)", false, "It fell too far behind. Remove it and add it again: it is copied anew.")
        case "streaming" where sync == "sync": return ("In sync on \(on)", false, nil)
        default: return ("Catching up on \(on)\(lagBytes > 0 ? " · \(Format.bytes(Double(lagBytes))) behind" : "")", true, nil)
        }
    }
}

/// Automatic takeover: a majority of the servers decides, and nothing acknowledged is lost.
private struct TakeoverRow: View {
    let settings: DatabaseSettings
    let status: DBStandby
    let takeover: DBStandby.Takeover
    @State private var asking = false
    @State private var turningOn = false
    @State private var failure: String?
    @Environment(Session.self) private var session

    var body: some View {
        let says = takeover.says, title = "Take over automatically"
        Row(title, note: failure ?? (turningOn ? "Asking the servers to vote, which takes up to a minute." : says?.text),
            tone: failure != nil ? .danger : !turningOn && says?.warning == true ? .warning : nil, value: session.isAdmin ? nil : takeover.automatic ? "On" : "Off") {
            if session.isAdmin {
                if turningOn { Spinner(size: 14) }
                Toggle(isOn: Binding { takeover.automatic || turningOn } set: { if $0 { Task { await turnOn() } } else { asking = true } }) { EmptyView() }
                    .toggleStyle(.design).accessibilityLabel(title).disabled(turningOn || (!takeover.automatic && !takeover.available))
            }
        }
        .help(takeover.decides ?? "")
        .confirm("Turn Off Automatic Takeover?", isPresented: $asking,
                 text: "If \(status.primaryNode ?? "its server") is lost, \(settings.service.name) stays down until someone confirms the takeover.", action: "Turn Off", danger: false) {
            failure = nil
            try await settings.setTakeover(false)
        }
    }

    private func turnOn() async {
        failure = nil
        turningOn = true
        defer { turningOn = false }
        do { try await settings.setTakeover(true) } catch { failure = error.localizedDescription }
    }
}

extension DBStandby.Takeover {
    private static func and(_ names: [String]) -> String { names.count < 2 ? names.joined() : "\(names.dropLast().joined(separator: ", ")) and \(names.last ?? "")" }

    /// Who decides together that the database's server is lost.
    var decides: String? { automatic && !voters.isEmpty ? "\(Self.and(voters.map(\.name))) decide together that the server is lost." : nil }

    /// What keeps it from taking over by itself, or from being turned on. Nothing when it is ready.
    var says: (text: String, warning: Bool)? {
        if !automatic { return !available ? reason.flatMap { $0.isEmpty ? nil : ("\($0.sentence).", false) } : nil }
        if !fresh {
            let last = readAt.map { " for \(Format.ago($0).replacingOccurrences(of: " ago", with: ""))" } ?? ""
            return ("Most of the servers that decide cannot be reached from here\(last). They still decide among themselves.", true)
        }
        if mode != "sync" { return ("Not ready: the standby has to catch up first.", true) }
        let away = voters.filter { !$0.voting }.map(\.name)
        if !away.isEmpty { return ("\(Self.and(away)) cannot vote.", true) }
        if let fenced, !fenced.isEmpty { return ("\(Self.and(fenced)) stopped its copy after it was cut off or replaced.", false) }
        return nil
    }
}

/// The data on a server the database left. Only a hand on that server can delete it.
private struct LeftBehind: View {
    let data: DBStandby.Previous
    @State private var open = false

    var body: some View {
        let on = data.node.isEmpty ? "a lost server" : data.node
        Row("Old data on \(on)", value: data.name, action: { open = true })
            .dialog(isPresented: $open) {
                DialogFrame("Old Data on \(on)", text: "A takeover left it there, in case something is missing. When nothing is, delete it on that server:") {
                    CodeBlock("docker volume rm \(data.docker)", title: "Terminal")
                }
            }
    }
}
