import SwiftUI

/// Where the dashboard is, the domain new services get their addresses under, and Cloudflare. A row
/// says more than its address only while something is on its way or wrong; everything there is to do
/// is in the dialog it opens.
struct DomainsPane: View {
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var app
    @State private var found: InstallationDomains?
    @State private var failure: String?
    @State private var asking: Ask?
    /// Where publishing stands; nil where it was not done from here.
    @State private var publishing: Publishing?
    /// An installation from before addresses could be changed here.
    @State private var fromBefore = false

    enum Ask: Equatable, Identifiable {
        case panel, base
        /// The addresses from before a move; `again` because they are in the way of a new one.
        case old, again
        case publish(Publishing), stop
        var id: String {
            switch self {
            case .panel: "panel"
            case .base: "base"
            case .old: "old"
            case .again: "again"
            case .publish: "publish"
            case .stop: "stop"
            }
        }
        /// It changes or lists addresses, side by side.
        var isChange: Bool { id != "publish" && id != "stop" }
    }

    var body: some View {
        Loaded(found, failure: failure, rows: 3, retry: load) { d in
            Pane {
                PublishRow(names: true) { asking = .publish($0) }
                // Its names lead nowhere until it is published.
                if !session.isPrivate {
                    HostRow(title: "Dashboard", address: d.panel, note: panelNote(d), action: opens(d, .panel))
                    HostRow(title: "New services", address: "*.\(d.base)", note: d.moveNote(base: true), action: opens(d, .base))
                }
                if let old = d.previous {
                    let left = (d.todo ?? []).count { $0.state == "pending" }
                    HostRow(title: "Old addresses", address: old.panel != d.panel ? old.panel : "*.\(old.base)",
                            note: left == 0 ? nil : ("\(Format.plural(left, "thing still uses", "things still use")) them", .warning)) { asking = .old }
                }
                CloudflareRow(under: publishing?.zones)
                if publishing?.canStop == true { ActionRow("Stop Publishing…") { asking = .stop } }
            }
        }
        .animation(.surface, value: found)
        .dialog(item: $asking, size: asking?.isChange == true ? .large : .medium) { ask in
            if let d = found {
                switch ask {
                case .panel, .base: AddressDialog(domains: d, base: ask == .base, changed: changed)
                case .publish(let publishing): PublishDialog(publishing) { await load() }
                case .stop:
                    QuestionFrame("Stop Publishing?", text: "Your apps and the dashboard open on this computer only again. What Servera made at Cloudflare is removed.",
                                  action: "Stop Publishing") {
                        try await session.client.post("/settings/publish/stop")
                        await session.load()
                        await load()
                        asking = nil
                    }
                case .old, .again: OldAddressesDialog(domains: d, again: ask == .again, changed: changed, follow: follow)
                }
            }
        }
        // While its dialog is open the new names are looked for now, not when the server's own round comes.
        .task(id: Watch(moving: found?.move != nil, old: found?.previous != nil, looking: asking != nil, opening: isOpening)) {
            if found == nil || asking != nil { await load() }
            while !Task.isCancelled, isOpening {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { await loadPublishing() }
            }
            while !Task.isCancelled, found?.move != nil || found?.previous != nil {
                try? await Task.sleep(for: .seconds(found?.move != nil ? 5 : 15))
                if !Task.isCancelled { await load() }
            }
        }
        .readsAgain(load)
    }

    private struct Watch: Equatable { let moving, old, looking, opening: Bool }

    /// Published from here, and not answering yet; its dialog looks itself while it is open.
    private var isOpening: Bool { publishing.map { $0.canStop && !$0.open } == true && asking?.id != "publish" }

    private func opens(_ d: InstallationDomains, _ ask: Ask) -> (() -> Void)? {
        // Published at its free name, the names are what they are: a domain of one's own is published instead.
        d.fixed || fromBefore || d.free && d.tunnel ? nil : { asking = d.previous == nil ? ask : .again }
    }

    /// What the dashboard's address says besides itself.
    private func panelNote(_ d: InstallationDomains) -> (text: String, tone: Tone)? {
        if let move = d.moveNote(base: false) { return move }
        if let publishing, publishing.canStop, !publishing.open { return publishing.problem.map { ($0.asSentence, .warning) } ?? ("Opening…", .neutral) }
        if d.fixed { return ("Set by SERVERA_PUBLIC_URL on the server", .neutral) }
        if let why = d.freeNameError { return ("This free name could not be renewed: \(why). It stays for 30 days, and Servera tries again by itself.", .danger) }
        return nil
    }

    // MARK: Reading

    private func load() async {
        do {
            var d: InstallationDomains = try await session.client.get("/settings/domains")
            if asking == .panel || asking == .base, d.move?.proven == false {
                d = (try? await session.client.call("POST", "/settings/domains/move/check")) ?? d
            }
            guard !Task.isCancelled else { return }
            await loadPublishing()
            found = d
            failure = nil
            try? await follow()
        } catch let error as APIError where error.status == 404 {
            fromBefore = true
            let host = session.installation.server.host() ?? ""
            found = InstallationDomains(panel: host, base: session.baseDomain ?? host, panelUrl: session.installation.server.absoluteString)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { if found == nil { failure = Unread.why(error) } }
    }

    private func loadPublishing() async {
        guard session.isPrivate || session.door == "cloudflare" else { return publishing = nil }
        if let now: Publishing = try? await session.client.get("/settings/publish") { withAnimation(.surface) { publishing = now } }
    }

    private func changed(_ d: InstallationDomains?) async {
        guard let d else { return await load() }
        found = d
        try? await follow()
    }

    /// The installation moved: this app goes on at its new address, once that answers here too.
    private func follow() async throws {
        let here = session.installation
        guard let d = found, let old = d.previous, here.server.host() == old.panel, let url = URL(string: d.panelUrl), url.host() != old.panel else { return }
        let _: Empty = try await APIClient(server: url, token: here.client().token).get("/me")
        app.follow(here.id, to: url)
        app.open(Place(home: .settings, pane: .domains), on: here.id)
    }
}

/// One address: at the end of its row, or under its name where there is no room for both.
struct HostRow: View {
    let title: String
    let address: String
    var note: (text: String, tone: Tone)?
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { line.contentShape(.rect) }.buttonStyle(RowPressStyle())
        } else { line }
    }

    private var line: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                NameLine(title) { Text(address.breaking) }
                if let note {
                    Text(note.text.breaking).type(.caption).foregroundStyle(note.tone.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            // Where the others have a chevron, so that every address ends at one line.
            Chevron().opacity(action == nil ? 0 : 1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .combine)
    }
}
