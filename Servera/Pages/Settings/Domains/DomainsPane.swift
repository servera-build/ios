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
    /// It opens on this Mac only: there is no address to change yet.
    @State private var privately = false
    /// An installation from before addresses could be changed here.
    @State private var fromBefore = false

    enum Ask: String, Identifiable {
        case panel, base
        /// The addresses from before a move; `again` because they are in the way of a new one.
        case old, again
        var id: Self { self }
    }

    var body: some View {
        Loaded(found, failure: failure, rows: 3, retry: load) { d in
            Pane {
                AddressRow(title: "Dashboard", address: d.panel, note: panelNote(d), action: opens(d, .panel))
                AddressRow(title: "New Services", address: "*.\(d.base)", note: d.moveNote(base: true), action: opens(d, .base))
                if let old = d.previous {
                    let left = (d.todo ?? []).count { $0.state == "pending" }
                    AddressRow(title: "Old Addresses", address: old.panel != d.panel ? old.panel : "*.\(old.base)",
                               note: left == 0 ? nil : ("\(Format.plural(left, "thing still uses", "things still use")) them", .warning)) { asking = .old }
                }
                CloudflareRow()
            }
        }
        .animation(.surface, value: found)
        .dialog(item: $asking, size: .large) { ask in
            if let d = found {
                switch ask {
                case .panel, .base: AddressDialog(domains: d, base: ask == .base, changed: changed)
                case .old, .again: OldAddressesDialog(domains: d, again: ask == .again, changed: changed, follow: follow)
                }
            }
        }
        // While its dialog is open the new names are looked for now, not when the server's own round comes.
        .task(id: Watch(moving: found?.move != nil, old: found?.previous != nil, looking: asking != nil)) {
            if found == nil || asking != nil { await load() }
            while !Task.isCancelled, found?.move != nil || found?.previous != nil {
                try? await Task.sleep(for: .seconds(found?.move != nil ? 5 : 15))
                if !Task.isCancelled { await load() }
            }
        }
        .refreshable { await load() }
    }

    private struct Watch: Equatable { let moving, old, looking: Bool }

    private func opens(_ d: InstallationDomains, _ ask: Ask) -> (() -> Void)? {
        privately || d.fixed || fromBefore ? nil : { asking = d.previous == nil ? ask : .again }
    }

    /// What the dashboard's address says besides itself.
    private func panelNote(_ d: InstallationDomains) -> (text: String, tone: Tone)? {
        if let move = d.moveNote(base: false) { return move }
        if privately { return ("Opens on this Mac only, until it is published", .neutral) }
        if d.fixed { return ("Set by SERVERA_PUBLIC_URL on the server", .neutral) }
        if let why = d.freeNameError { return ("This free name could not be renewed: \(why). It stays for 30 days, and Servera tries again by itself.", .danger) }
        return nil
    }

    // MARK: Reading

    private struct Door: Decodable, Sendable { let door: String? }

    private func load() async {
        if session.installation.isPrivate, found == nil {
            let door: Door? = try? await session.client.get("/me")
            privately = door?.door ?? "none" == "none"
        }
        do {
            var d: InstallationDomains = try await session.client.get("/settings/domains")
            if asking == .panel || asking == .base, d.move?.proven == false {
                d = (try? await session.client.call("POST", "/settings/domains/move/check")) ?? d
            }
            guard !Task.isCancelled else { return }
            found = d
            failure = nil
            try? await follow()
        } catch let error as APIError where error.status == 404 {
            fromBefore = true
            let host = session.installation.server.host() ?? ""
            found = InstallationDomains(panel: host, base: session.baseDomain ?? host, panelUrl: session.installation.server.absoluteString)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { if found == nil { failure = error.localizedDescription } }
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
private struct AddressRow: View {
    let title: String
    let address: String
    var note: (text: String, tone: Tone)?
    var action: (() -> Void)?
    @Environment(\.isWide) private var wide

    var body: some View {
        if let action {
            Button(action: action) { line.contentShape(.rect) }.buttonStyle(RowPressStyle())
        } else { line }
    }

    private var line: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(.body, .medium).foregroundStyle(.fg)
                if !wide { value.lineLimit(3) }
                if let note {
                    Text(note.text).type(.caption).foregroundStyle(note.tone.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .layoutPriority(note == nil ? 1 : 0)
            Spacer(minLength: 0)
            if wide { value.lineLimit(1).truncationMode(.middle) }
            // Where the others have a chevron, so that every address ends at one line.
            Chevron().opacity(action == nil ? 0 : 1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .combine)
    }

    private var value: some View { Text(address).type(.body).foregroundStyle(.fgMuted) }
}
