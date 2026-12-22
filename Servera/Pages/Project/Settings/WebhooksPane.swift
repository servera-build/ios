import SwiftUI

/// Where the project's events are sent: Slack, Discord, or an address of one's own.
struct WebhooksPane: View {
    let project: ProjectModel
    @Environment(Session.self) private var session
    @State private var list: Webhooks?
    @State private var failure: String?
    @State private var fresh = FreshRow()
    @State private var adding = false
    @State private var editing: Webhook?
    @State private var looking: Webhook?
    @State private var deleting: Webhook?

    var body: some View {
        let admin = session.administers(project)
        Loaded(list, failure: failure, rows: 3, retry: load) { list in
            let titles = Dictionary(grouping: list.webhooks, by: \.title)
            Pane {
                ForEach(list.webhooks) { webhook in
                    WebhookRow(project: project, webhook: webhook, facts: webhook.sends(list.catalog, project.environments), alike: titles[webhook.title]!.count > 1,
                               admin: admin, reload: load, look: { looking = webhook }, edit: { editing = webhook }, delete: { deleting = webhook })
                        .fresh(fresh.id == webhook.id)
                }
                if list.webhooks.isEmpty {
                    EmptyRow("Nothing is sent anywhere yet") { if admin { Button("Add Webhook") { adding = true }.buttonStyle(.pill(.primary, .small)) } }
                } else if admin {
                    ActionRow("Add Webhook", icon: .plus) { adding = true }
                }
            }
        }
        .task(id: project.id) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .dialog(isPresented: $adding, size: .large) { WebhookDialog(project: project, catalog: list?.catalog ?? [], webhook: nil, saved: saved) }
        .dialog(item: $editing, size: .large) { WebhookDialog(project: project, catalog: list?.catalog ?? [], webhook: $0, saved: saved) }
        .dialog(item: $looking, size: .large) { DeliveriesDialog(project: project, webhook: $0, catalog: list?.catalog ?? []) }
        .dialog(item: $deleting, size: .small) { webhook in
            QuestionFrame("Delete \(webhook.title)?", text: "Nothing is sent there any more.", action: "Delete") {
                try await project.client.delete("/webhooks/\(webhook.id.uuidString)")
                await load()
                deleting = nil
            }
        }
    }

    private func saved(_ id: UUID) async {
        await load()
        fresh.mark(id)
    }

    private func load() async {
        do {
            let read: Webhooks = try await project.client.get("/projects/\(project.id.uuidString)/webhooks")
            withAnimation(list == nil ? nil : .panel) { list = read }
            failure = nil
        } catch is CancellationError {
        } catch { if list == nil { failure = error.localizedDescription } }
    }
}

/// GET /projects/{id}/webhooks: the webhooks, and every event there is.
struct Webhooks: Decodable, Sendable {
    struct Event: Decodable, Sendable, Identifiable {
        let type: String
        let group: String
        let label: String
        let severity: String
        let description: String
        var id: String { type }
    }
    let webhooks: [Webhook]
    let catalog: [Event]
}

struct Webhook: Decodable, Sendable, Identifiable {
    let id: UUID
    let name: String
    /// Without what is secret in it.
    let url: String
    let headerNames: [String]
    let environmentIds: [UUID]
    let events: [String]
    let enabled: Bool
    let lastError: String
    let lastDeliveryAt: Date?
    /// slack, discord or servera.
    let format: String

    struct Delivery: Decodable, Sendable, Identifiable {
        let id: UUID
        let event: String
        let attempts: Int?
        let statusCode: Int
        let error: String
        let durationMs: Int
        let createdAt: Date
    }

    var title: String { Self.title(name, format, url) }

    /// What one is called: its name, else who receives it.
    static func title(_ name: String, _ format: String, _ url: String) -> String {
        if !name.isEmpty { return name }
        if let known = ["slack": "Slack", "discord": "Discord"][format] { return known }
        let address = url.replacing(/^https?:\/\//, with: "")
        return String(address.prefix { $0 != "/" })
    }

    /// What an address gets: Slack and Discord messages of their own, any other signed JSON.
    static func receiver(of address: String) -> String {
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host()?.lowercased() else { return "servera" }
        if host == "hooks.slack.com" { return "slack" }
        let discord = host == "discord.com" || host.hasSuffix(".discord.com") || host == "discordapp.com"
        return discord && url.path().hasPrefix("/api/webhooks/") ? "discord" : "servera"
    }

    /// What it sends and from where, a line each.
    func sends(_ catalog: [Webhooks.Event], _ environments: [ProjEnvironment]) -> [String] {
        let named = catalog.filter { events.contains($0.type) }.map(\.label)
        let what = switch WebhookEvents(events, of: catalog) {
        case .all: "Everything"
        case .problems: "Problems"
        case .some: named.count > 3 ? "\(named.count) events" : named.joined(separator: ", ")
        }
        return [what, environments.filter { environmentIds.contains($0.id) }.map(\.name).joined(separator: ", ")].filter { !$0.isEmpty }
    }
}

/// The three ways the events of a webhook are chosen.
enum WebhookEvents: Hashable {
    case problems, all, some

    init(_ events: [String], of catalog: [Webhooks.Event]) {
        let problems = catalog.problems
        if events == ["*"] || catalog.allSatisfy({ events.contains($0.type) }) { self = .all } else { self = Set(events) == Set(problems) ? .problems : .some }
    }
}

extension [Webhooks.Event] {
    var problems: [String] { filter { $0.severity != "info" }.map(\.type) }
    /// "Crashed" for deployment.crashed; one the catalog does not have keeps its type.
    func label(_ type: String) -> String { type == "test" ? "Test" : first { $0.type == type }?.label ?? type }
}

/// Who receives it, and words only when it is paused or could not be reached.
private struct WebhookRow: View {
    let project: ProjectModel
    let webhook: Webhook
    /// What it sends and from where.
    let facts: [String]
    /// Another one has the same title: what it sends tells them apart.
    let alike: Bool
    let admin: Bool
    let reload: () async -> Void
    let look: () -> Void
    let edit: () -> Void
    let delete: () -> Void
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @State private var testing = false
    @State private var outcome: String?
    /// What was just asked for, until the list has it.
    @State private var wanted: Bool?

    private var enabled: Bool { wanted ?? webhook.enabled }

    var body: some View {
        let failing = (enabled || outcome == "Not delivered") && !webhook.lastError.isEmpty
        Row(webhook.title, lead: ChannelMark(kind: webhook.format).opacity(enabled ? 1 : 0.5),
            note: failing ? setPlainError(webhook.lastError) : alike ? facts.joined(separator: " · ") : nil, tone: failing ? .danger : nil,
            value: testing ? "Sending…" : outcome ?? (enabled ? nil : "Paused")) {
            RowMenu("More for \(webhook.title)") {
                MenuFacts([webhook.url] + facts + [webhook.lastDeliveryAt.map { "Last sent \(Format.ago($0))" } ?? "Nothing sent yet"])
                if session.deploys(in: project) { Button("Send a Test") { Task { await test() } }.disabled(testing) }
                Button("Deliveries…", action: look)
                if admin {
                    Button("Edit…", action: edit)
                    Button(enabled ? "Pause" : "Resume") { Task { await pause() } }
                    Divider()
                    Button("Delete…", role: .destructive, action: delete)
                }
            }
        }
    }

    private func test() async {
        testing = true
        do {
            let delivery: Webhook.Delivery = try await project.client.call("POST", "/webhooks/\(webhook.id.uuidString)/test")
            // The list knows by then why it failed, and the row says it.
            await reload()
            outcome = delivery.error.isEmpty ? "Delivered" : "Not delivered"
            testing = false
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation(.press) { outcome = nil }
        } catch {
            testing = false
            toasts.fail(error)
        }
    }

    private func pause() async {
        guard wanted == nil else { return }
        let next = !webhook.enabled
        withAnimation(.press) { wanted = next }
        defer { wanted = nil }
        do {
            try await project.client.patch("/webhooks/\(webhook.id.uuidString)", body: ["enabled": next])
            await reload()
        } catch { toasts.fail(error) }
    }
}

/// What a webhook was last sent and what came back: looked at when something did not arrive.
private struct DeliveriesDialog: View {
    let project: ProjectModel
    let webhook: Webhook
    let catalog: [Webhooks.Event]
    @State private var deliveries: [Webhook.Delivery]?
    @State private var failure: String?
    @State private var all = false

    var body: some View {
        DialogFrame("Sent to \(webhook.title)") {
            if let deliveries, !deliveries.isEmpty {
                let shown = deliveries.firstOnes(all: all)
                VStack(spacing: 0) {
                    ForEach(shown) { delivery in
                        if delivery.id != shown.first?.id { Hairline() }
                        line(delivery)
                    }
                    if shown.count < deliveries.count {
                        Button("Show \(deliveries.count - shown.count) More") { withAnimation(.panel) { all = true } }.buttonStyle(.pill(.secondary, .small)).padding(.top, 16)
                    }
                }
                .padding(.vertical, -8)
                .scrollsInDialog()
            } else if deliveries != nil || failure != nil {
                Text(failure ?? "Nothing was sent yet").type(.body).foregroundStyle(.fgMuted)
            } else {
                Spinner().foregroundStyle(.fgMuted).frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .task {
            while !Task.isCancelled {
                do {
                    deliveries = try await project.client.get("/webhooks/\(webhook.id.uuidString)/deliveries")
                    failure = nil
                } catch { if deliveries == nil { failure = error.localizedDescription } }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func line(_ delivery: Webhook.Delivery) -> some View {
        let tries = delivery.attempts ?? 1
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(catalog.label(delivery.event)).fontWeight(.medium).foregroundStyle(.fg).lineLimit(1).help(delivery.event)
                Spacer(minLength: 0)
                if delivery.error.isEmpty { Text("\(delivery.statusCode) · \(Format.latency(Double(delivery.durationMs)))").lineLimit(1).layoutPriority(1) }
                Text(Format.ago(delivery.createdAt)).lineLimit(1).frame(minWidth: 84, alignment: .trailing).layoutPriority(1).help(Format.dateTime(delivery.createdAt))
            }
            .type(.body)
            .monospacedDigit()
            .foregroundStyle(.fgMuted)
            if !delivery.error.isEmpty {
                Text(setPlainError(delivery.error) + (tries > 1 ? " (tried \(tries) times)" : "")).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}
