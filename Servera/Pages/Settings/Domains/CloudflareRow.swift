import SwiftUI

/// Cloudflare as one line of Domains: with an API token, Servera sets up the DNS of services' own
/// domains there (ADR 0023). The dialog connects it, or lists what it is used for.
struct CloudflareRow: View {
    /// The domains publishing found with the token: others, and it was replaced there.
    var under: [Publishing.Zone]?
    @Environment(Session.self) private var session
    @State private var found: SetCloudflare?
    @State private var failure: String?
    @State private var open = false

    var body: some View {
        let error = failure ?? found?.error
        Row("Cloudflare", note: error, tone: .danger, value: error == nil ? value : nil) {
            if found == nil { Task { await load() } } else { open = true }
        }
        .task(id: under) { await load() }
        .dialog(isPresented: $open, size: found?.connected == true ? .large : .medium) {
            if let found { CloudflareDialog(found: found) { self.found = $0 } }
        }
    }

    private var value: String? {
        guard let found else { return nil }
        if !found.connected { return "Not connected" }
        return switch found.zones.count {
        case 0: "Connected"
        case 1: found.zones[0]
        default: "\(found.zones[0]) and \(found.zones.count - 1) more"
        }
    }

    private func load() async {
        do {
            found = try await session.client.get("/settings/cloudflare")
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { failure = Unread.why(error) }
    }
}

private struct CloudflareDialog: View {
    let found: SetCloudflare
    let changed: (SetCloudflare) -> Void
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss
    @State private var step: Step
    @State private var all = false
    @State private var token = ""
    @State private var failure: String?

    private enum Step { case connect, zones, disconnect }
    private static let first = 6
    /// Visitors come, or will come, through the account at Cloudflare: the token has to carry that too.
    private var publishes: Bool { session.isPrivate || session.door == "cloudflare" }

    init(found: SetCloudflare, changed: @escaping (SetCloudflare) -> Void) {
        self.found = found
        self.changed = changed
        _step = State(initialValue: found.connected ? .zones : .connect)
    }

    var body: some View {
        Group {
            switch step {
            case .connect: form
            case .zones: zones
            case .disconnect:
                QuestionFrame("Disconnect Cloudflare?",
                              text: "Servera forgets the token. The records it set up stay in Cloudflare and keep working; moving a domain back needs the token again.",
                              action: "Disconnect") {
                    try await session.client.delete("/settings/cloudflare")
                    changed(SetCloudflare(connected: false, zones: [], domains: nil, error: nil))
                    dismiss()
                }
            }
        }
        .takesOnePress(step)
        .transition(.opacity)
        .animation(.surface, value: step)
    }

    // MARK: The token

    /// Cloudflare's form for a token with these two permissions chosen.
    private static let newToken = "https://dash.cloudflare.com/profile/api-tokens?permissionGroupKeys=%5B%7B%22key%22%3A%22zone%22%2C%22type%22%3A%22read%22%7D%2C%7B%22key%22%3A%22dns%22%2C%22type%22%3A%22edit%22%7D%5D&accountId=*&zoneId=all&name=Servera"

    private var form: some View {
        DialogFrame(found.connected ? "Replace Token" : "Connect Cloudflare",
                    text: found.connected ? nil : "Servera then sets up the DNS of your services’ domains there, each after you confirm it.") {
            VStack(alignment: .leading, spacing: 20) {
                FormField("API token", hint: publishes
                    ? "[Create one in Cloudflare](\(Publishing.newToken)): what it needs is chosen there."
                    : "[Create one in Cloudflare](\(Self.newToken)) with Zone Read and DNS Edit, for the domains you use here.", error: failure,
                          wants: token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Paste the token" : nil) {
                    Field("API token", text: $token, secure: true, wrong: failure != nil, focusesFirst: true)
                }
            }
        } footer: {
            Button("Cancel") { if found.connected { step = .zones } else { dismiss() } }.dialogButton(leaves: !found.connected)
            WorkButton(found.connected ? "Replace" : "Connect", .primary) { await save() }
                .keyboardShortcut(.defaultAction)
        }
        .onChange(of: token) { failure = nil }
    }

    private func save() async {
        do {
            let st: SetCloudflare = try await session.client.call("PUT", "/settings/cloudflare", body: ["token": token.trimmingCharacters(in: .whitespacesAndNewlines)])
            changed(st)
            token = ""
            step = .zones
        } catch { failure = error.said }
    }

    // MARK: What it is used for

    private var zones: some View {
        // One that does not arrive here comes first.
        let domains = (found.domains ?? []).filter { !$0.live } + (found.domains ?? []).filter(\.live)
        let shown = all || domains.count <= Self.first + 1 ? domains : Array(domains.prefix(Self.first))
        let free = found.zones.filter { zone in !domains.contains { $0.zone == zone } }
        return DialogFrame("Cloudflare", text: found.error) {
            VStack(alignment: .leading, spacing: 20) {
                if !domains.isEmpty {
                    DialogList { VStack(spacing: 0) {
                        ForEach(shown) { d in
                            HostRow(title: d.hostname, address: place(d), note: note(d)) {
                                dismiss()
                                route.go { $0.leaveProject(); $0.home = .projects; $0.project = d.projectId; $0.environment = d.environmentId
                                    $0.projectPlace = .services; $0.service = d.serviceId; $0.servicePlace = .settings }
                            }
                        }
                        if shown.count < domains.count { ActionRow("Show \(domains.count - shown.count) More", icon: .chevronDown) { withAnimation(.panel) { all = true } } }
                    } }
                    .padding(.horizontal, -20)
                }
                if !free.isEmpty {
                    (Text(domains.isEmpty ? "Ready for services: " : "Also ready for services: ").foregroundStyle(.fgMuted)
                        + Text(free.prefix(12).joined(separator: ", ")).foregroundStyle(.fg)
                        + Text(free.count > 12 ? " and \(free.count - 12) more" : "").foregroundStyle(.fgMuted))
                        .type(.body).fixedSize(horizontal: false, vertical: true)
                }
                if found.zones.isEmpty, found.error == nil {
                    Text(publishes ? "It reaches no domains, and the free name needs none." : "The token reaches no domains. Add them to it in Cloudflare, or replace it.").type(.body).foregroundStyle(.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } footer: {
            Button("Disconnect…") { step = .disconnect }.modifier(RemoveAside())
            // A token that Cloudflare does not take is what there is to do here.
            if found.error == nil { Button("Replace Token…") { step = .connect }.dialogButton() } else {
                Button("Replace Token…") { step = .connect }.modifier(MainDialogButton())
            }
        }
    }

    private func place(_ d: SetCloudflareDomain) -> String {
        "\(d.projectName) / \(d.serviceName)\(d.environmentName == "production" ? "" : " · \(d.environmentName)")"
    }

    private func note(_ d: SetCloudflareDomain) -> (text: String, tone: Tone)? {
        guard !d.live else { return nil }
        let states = ["elsewhere": "Points elsewhere", "proxied": "Not seen through Cloudflare", "missing": "No DNS record yet", "error": "Could not be checked"]
        return (d.setUpByServera && d.dnsState != "proxied" ? "Set up by Servera, waiting for DNS" : states[d.dnsState] ?? "Not checked yet", .warning)
    }
}
