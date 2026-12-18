import SwiftUI

/// The project's outgoing webhooks (WebhooksSection.tsx): what each sends, where, and how its last
/// delivery went.
struct ProjWebhooksSection: View {
    let context: ProjectContext
    let environments: [ProjEnvironment]
    @State private var hooks: Loadable<ProjWebhooks> = .loading
    @State private var sheet: Sheet?
    @State private var secret: String?
    @State private var deleting: ProjWebhook?
    @State private var fresh: UUID?
    @State private var toast: Toast?

    enum Sheet: Identifiable {
        case new
        case edit(ProjWebhook)
        var id: String { if case .edit(let w) = self { w.id.uuidString } else { "new" } }
    }

    private static let formatLabel = ["slack": "Slack", "discord": "Discord", "servera": "JSON"]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ProjSectionHeader(title: "Webhooks",
                              info: "Send this project's events to a URL. Slack and Discord URLs get messages in their own format; any other URL gets JSON, signed with X-Servera-Signature using the webhook's secret.") {
                ProjNewButton(title: "New Webhook") { sheet = .new }
                    .disabled(hooks.value == nil)
            }
            if let secret {
                SecretOnceView(title: "Signing secret, shown once", secret: secret)
            }
            LoadableView(state: hooks, skeletonRows: 2, retry: load) { data in
                CardList {
                    if data.webhooks.isEmpty {
                        ProjEmpty(text: "No webhooks yet", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    ForEach(data.webhooks) { w in row(w, catalog: data.catalog) }
                }
            }
        }
        .task { await load() }
        .toast($toast)
        .sheet(item: $sheet) { s in
            if let data = hooks.value {
                ProjWebhookSheet(context: context, environments: environments, catalog: data.catalog, webhook: {
                    if case .edit(let w) = s { w } else { nil }
                }()) { webhook, newSecret in
                    sheet = nil
                    if let newSecret, webhook.format == "servera" { secret = newSecret }
                    fresh = webhook.id
                    Task { await load() }
                }
            }
        }
        .confirmationDialog("Delete this webhook?", isPresented: Binding(present: $deleting), titleVisibility: .visible, presenting: deleting) { w in
            Button("Delete Webhook", role: .destructive) { Task { await delete(w) } }
        } message: { w in
            Text("\(w.name.isEmpty ? w.url : w.name) stops receiving events.")
        }
    }

    private func summary(_ w: ProjWebhook, catalog: [ProjEventInfo]) -> String {
        let n = w.events.count
        let events = n == catalog.count ? "Every event" : projPlural(n, "event")
        let envs = w.environmentIds.isEmpty ? "all environments"
            : environments.filter { w.environmentIds.contains($0.id) }.map(\.name).joined(separator: ", ")
        return "\(events) · \(envs)"
    }

    private func row(_ w: ProjWebhook, catalog: [ProjEventInfo]) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(w.name.isEmpty ? w.url : w.name).font(.ui.body.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                    ProjTag(text: Self.formatLabel[w.format] ?? "JSON")
                }
                Text("\(w.name.isEmpty ? "" : "\(w.url) · ")\(summary(w, catalog: catalog))")
                    .font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
                HStack(spacing: 6) {
                    if let at = w.lastDeliveryAt {
                        Circle().fill(w.lastError.isEmpty ? Theme.success : Theme.danger).frame(width: 7, height: 7)
                        Text("\(w.lastError.isEmpty ? "Delivered" : "Failed") \(projRelative(at))")
                    } else {
                        Text("Nothing sent yet")
                    }
                }
                .font(.ui.caption)
                .foregroundStyle(Theme.fgMuted)
                .accessibilityHint(w.lastError)
            }
            Spacer(minLength: 8)
            Toggle(w.enabled ? "Pause webhook" : "Resume webhook", isOn: Binding(get: { w.enabled }, set: { on in Task { await setEnabled(w, on) } }))
                .labelsHidden()
                .tint(Theme.success)
            Menu {
                menu(w)
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.fgMuted).frame(width: 30, height: 30).contentShape(.rect)
            }
            .accessibilityLabel("\(w.name.isEmpty ? w.url : w.name) options")
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, 12)
        .frame(minHeight: 72)
        .background(fresh == w.id ? Theme.success.opacity(0.08) : .clear)
        .animation(.easeOut(duration: 1.2), value: fresh)
        .contextMenu { menu(w) }
        .task(id: fresh) {
            guard fresh == w.id else { return }
            try? await Task.sleep(for: .seconds(2))
            fresh = nil
        }
    }

    @ViewBuilder
    private func menu(_ w: ProjWebhook) -> some View {
        Button("Edit…", systemImage: "pencil") { sheet = .edit(w) }
        Button("Send Test", systemImage: "paperplane") { Task { await test(w) } }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { deleting = w }
    }

    private func load() async {
        do {
            hooks = .loaded(try await context.client.get("/projects/\(context.project.id.uuidString)/webhooks"))
        } catch {
            if hooks.value == nil { hooks = .failed(error.localizedDescription) }
        }
    }

    private func setEnabled(_ w: ProjWebhook, _ on: Bool) async {
        struct Payload: Encodable, Sendable { let enabled: Bool }
        do {
            try await context.client.patch("/webhooks/\(w.id.uuidString)", body: Payload(enabled: on))
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func test(_ w: ProjWebhook) async {
        toast = await ProjWebhookSheet.test(context.client, w.id)
        await load()
    }

    private func delete(_ w: ProjWebhook) async {
        do {
            try await context.client.delete("/webhooks/\(w.id.uuidString)")
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// Create or edit a webhook (WebhookSheet.tsx): where it goes, which environments and events, with
/// which headers; an existing one's recent deliveries, and a test.
struct ProjWebhookSheet: View {
    let context: ProjectContext
    let environments: [ProjEnvironment]
    let catalog: [ProjEventInfo]
    let webhook: ProjWebhook?
    let saved: (ProjWebhook, String?) -> Void
    @State private var name = ""
    @State private var url = ""
    @State private var events: [String] = []
    @State private var envs: [UUID] = []
    @State private var headers: [Header] = []
    @State private var deliveries: [ProjDelivery] = []
    @State private var busy = false
    @State private var testing = false
    @State private var failure: String?
    @State private var toast: Toast?

    struct Header: Identifiable {
        let id = UUID()
        var name: String
        var value: String
        var existing: Bool
        var removed = false
    }

    private var problems: [String] { catalog.filter { $0.severity != "info" }.map(\.type) }
    private var groups: [String] { catalog.map(\.group).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }

    /// What the receiver gets, from its URL: Slack and Discord their own messages, anything else signed JSON.
    static func format(_ url: String) -> (id: String, label: String) {
        if let u = URL(string: url), let host = u.host()?.lowercased() {
            if host == "hooks.slack.com" { return ("slack", "Slack message") }
            if host == "discord.com" || host == "discordapp.com" || host.hasSuffix(".discord.com"), u.path().hasPrefix("/api/webhooks/") {
                return ("discord", "Discord message")
            }
        }
        return ("servera", "Signed JSON")
    }

    var body: some View {
        ProjFormSheet(title: webhook == nil ? "New Webhook" : "Edit Webhook", action: webhook == nil ? "Create Webhook" : "Save Webhook",
                      enabled: webhook != nil || !url.trimmingCharacters(in: .whitespaces).isEmpty, busy: busy, failure: failure, run: save) {
            #if os(macOS)
            // Name and URL side by side, what the receiver gets inside the URL's field (WebhookSheet.tsx).
            HStack(alignment: .top, spacing: 12) {
                ProjField(label: "Name", text: $name, placeholder: "Ops channel").frame(width: 200)
                VStack(alignment: .leading, spacing: 8) {
                    Text("URL").ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
                    // The same field as the name's, with what the receiver gets inside its right edge.
                    DSTextField(webhook.map { "\($0.url) (unchanged)" } ?? "https://example.com/webhook", text: $url,
                                trailing: !url.isEmpty || webhook == nil ? AnyView(
                                    Text(Self.format(url).label)
                                        .ds(DS.Text.caption, .medium, leading: .none)
                                        .foregroundStyle(DS.fgMuted)
                                        .padding(.horizontal, 8)
                                        .frame(height: 24)
                                        .background(DS.surface3, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
                                ) : nil)
                }
            }
            #else
            ProjField(label: "Name", text: $name, placeholder: "Ops channel")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("URL").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                    Spacer()
                    if !url.isEmpty || webhook == nil { ProjTag(text: Self.format(url).label) }
                }
                ProjInput(text: $url, placeholder: webhook.map { "\($0.url) (unchanged)" } ?? "https://example.com/webhook", keyboard: .URL)
            }
            #endif
            eventsSection
            PaneSection("Environments") {
                ProjChips {
                    ProjChip(title: "All environments", on: envs.isEmpty) { envs = [] }
                    ForEach(environments) { e in
                        ProjChip(title: e.name, on: envs.contains(e.id)) {
                            if let i = envs.firstIndex(of: e.id) { envs.remove(at: i) } else { envs.append(e.id) }
                        }
                    }
                }
            }
            headersSection
            if webhook != nil, !deliveries.isEmpty {
                PaneSection("Recent deliveries") {
                    CardList {
                        ForEach(deliveries.prefix(6)) { d in
                            HStack(spacing: 10) {
                                if d.error.isEmpty {
                                    Circle().fill(Theme.success).frame(width: 7, height: 7)
                                } else {
                                    Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.danger)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.event).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg)
                                    Text(d.error.isEmpty ? "\(d.statusCode) · \(d.durationMs) ms" : d.error)
                                        .foregroundStyle(d.error.isEmpty ? Theme.fgMuted : Theme.danger).lineLimit(2)
                                }
                                Spacer(minLength: 8)
                                Text(projRelative(d.createdAt)).foregroundStyle(Theme.fgSubtle)
                            }
                            .font(.ui.caption)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                        }
                    }
                }
            }
            if let webhook {
                Button {
                    Task {
                        testing = true
                        toast = await Self.test(context.client, webhook.id)
                        testing = false
                        await loadDeliveries()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if testing { ProgressView() } else { Image(systemName: "paperplane") }
                        Text("Send Test")
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(testing)
            }
        }
        .toast($toast)
        .onAppear {
            name = webhook?.name ?? ""
            events = webhook?.events ?? problems
            envs = webhook?.environmentIds ?? []
            headers = (webhook?.headerNames ?? []).map { Header(name: $0, value: "", existing: true) }
        }
        .task { await loadDeliveries() }
    }

    @ViewBuilder
    private var eventsSection: some View {
        #if os(macOS)
        macEventsSection
        #else
        iosEventsSection
        #endif
    }

    private var preset: String {
        events.count == catalog.count ? "all"
            : events.count == problems.count && problems.allSatisfy(events.contains) ? "problems" : "custom"
    }

    #if os(macOS)
    /// WebhookSheet.tsx's events: the count beside the title and the presets at its right, then the
    /// groups in one bordered list, each with a box that takes them all, its events under it with
    /// their severity.
    private var macEventsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text("\(Text("Events").fontWeight(.semibold).foregroundStyle(DS.fg))  \(Text("\(events.count) of \(catalog.count)").foregroundStyle(DS.fgMuted))")
                    .ds(DS.Text.lead)
                    .monospacedDigit()
                Spacer(minLength: 8)
                DSSegmented(selection: Binding(get: { preset }, set: { p in
                    if p == "problems" { events = problems } else if p == "all" { events = catalog.map(\.type) }
                }), options: [(value: "problems", title: "Problems"), (value: "all", title: "Everything"), (value: "custom", title: "Custom")])
                .fixedSize()
            }
            VStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element) { index, g in
                    let items = catalog.filter { $0.group == g }
                    let on = items.filter { events.contains($0.type) }.count
                    Button {
                        if on == items.count {
                            events.removeAll { e in items.contains { $0.type == e } }
                        } else {
                            for i in items where !events.contains(i.type) { events.append(i.type) }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            DSCheckboxMark(checked: on == items.count, mixed: on > 0)
                            Text(g).ds(DS.Text.body, .semibold).foregroundStyle(DS.fg)
                            Spacer(minLength: 8)
                            Text("\(on) of \(items.count)").ds(DS.Text.caption).monospacedDigit().foregroundStyle(DS.fgSubtle)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        .background(DS.surface2.opacity(0.6))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("All \(g.lowercased()) events")
                    .overlay(alignment: .top) { if index > 0 { DS.border.frame(height: 1) } }
                    ForEach(items, id: \.type) { e in
                        macEventRow(e).overlay(alignment: .top) { DS.border.frame(height: 1) }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
        }
    }

    private func macEventRow(_ e: ProjEventInfo) -> some View {
        let checked = events.contains(e.type)
        return Button {
            if let i = events.firstIndex(of: e.type) { events.remove(at: i) } else { events.append(e.type) }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                DSCheckboxMark(checked: checked)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.label).ds(DS.Text.body, .medium).foregroundStyle(checked ? DS.fg : DS.fgMuted)
                    Text(e.description).ds(DS.Text.caption).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                macSeverity(e.severity)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    private func macSeverity(_ s: String) -> some View {
        let (label, icon, tone): (String, DSIcons, Color?) = switch s {
        case "critical": ("Critical", .circleExclamationPoint, DS.danger)
        case "warning": ("Warning", .triangleExclamationPoint, DS.warning)
        default: ("Info", .info, nil)
        }
        return HStack(spacing: 5) {
            DSIcon(icon, size: 13)
            Text(label).ds(DS.Text.caption, .medium, leading: .none)
        }
        .foregroundStyle(tone ?? DS.fgMuted)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background((tone ?? DS.fg).opacity(tone == nil ? 0.08 : 0.14), in: .capsule)
        .fixedSize()
    }
    #endif

    private var iosEventsSection: some View {
        let preset = self.preset
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Events").font(.ui.headline).foregroundStyle(Theme.fg)
                Text("\(events.count) of \(catalog.count)").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                Spacer()
            }
            Picker("Event presets", selection: Binding(get: { preset }, set: { p in
                if p == "problems" { events = problems } else if p == "all" { events = catalog.map(\.type) }
            })) {
                Text("Problems").tag("problems")
                Text("Everything").tag("all")
                Text("Custom").tag("custom")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            CardList {
                ForEach(groups, id: \.self) { g in
                    let items = catalog.filter { $0.group == g }
                    let on = items.filter { events.contains($0.type) }.count
                    VStack(spacing: 0) {
                        Button {
                            if on == items.count {
                                events.removeAll { e in items.contains { $0.type == e } }
                            } else {
                                for i in items where !events.contains(i.type) { events.append(i.type) }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                ProjCheck(on: on == items.count, mixed: on > 0)
                                Text(g).font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg)
                                Spacer()
                                Text("\(on) of \(items.count)").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 44)
                            .background(Theme.fg.opacity(0.03))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("All \(g.lowercased()) events")
                        ForEach(items, id: \.type) { e in
                            Rectangle().fill(Theme.border).frame(height: 1)
                            eventRow(e)
                        }
                    }
                }
            }
        }
    }

    private func eventRow(_ e: ProjEventInfo) -> some View {
        let checked = events.contains(e.type)
        return Button {
            if let i = events.firstIndex(of: e.type) { events.remove(at: i) } else { events.append(e.type) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ProjCheck(on: checked)
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.label).font(.ui.subheadline.weight(.medium)).foregroundStyle(checked ? Theme.fg : Theme.fgMuted)
                    Text(e.description).font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                severity(e.severity)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    private func severity(_ s: String) -> some View {
        let (label, icon, tone): (String, String, ProjTone?) = switch s {
        case "critical": ("Critical", "exclamationmark.octagon", .danger)
        case "warning": ("Warning", "exclamationmark.triangle", .warning)
        default: ("Info", "info.circle", nil)
        }
        return Label(label, systemImage: icon)
            .font(.ui.caption2.weight(.medium))
            .foregroundStyle(tone?.color ?? Theme.fgMuted)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background((tone?.color ?? Theme.fg).opacity(tone == nil ? 0.08 : 0.14), in: .capsule)
    }

    private var headersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Headers").font(.ui.headline).foregroundStyle(Theme.fg)
                Spacer()
                Button {
                    headers.append(Header(name: "", value: "", existing: false))
                } label: { Label("Add Header", systemImage: "plus") }
                    .font(.ui.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fg)
            }
            if headers.allSatisfy(\.removed) {
                Text("None. Values are stored encrypted and never shown again.").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
            } else {
                ForEach($headers) { $h in
                    if !h.removed {
                        HStack(spacing: 8) {
                            ProjInput(text: $h.name, placeholder: "Authorization", mono: true)
                                .disabled(h.existing)
                                .frame(maxWidth: 150)
                            ProjInput(text: $h.value, placeholder: h.existing ? "•••••••• (unchanged)" : "Value", mono: true, secure: true)
                            Button {
                                h.removed = true
                                if !h.existing { h.name = "" }
                            } label: { Image(systemName: "xmark").foregroundStyle(Theme.fgMuted).frame(width: 32, height: 44) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(h.name.isEmpty ? "header" : h.name)")
                        }
                    }
                }
            }
        }
    }

    // A header set to null is removed; an existing one left empty keeps its value.
    private struct Input: Encodable, Sendable {
        let name: String
        let url: String?
        let events: [String]
        let environmentIds: [UUID]
        let headers: [String: String?]

        func encode(to encoder: Encoder) throws {
            enum K: String, CodingKey { case name, url, events, environmentIds, headers }
            var c = encoder.container(keyedBy: K.self)
            try c.encode(name, forKey: .name)
            try c.encodeIfPresent(url, forKey: .url)
            try c.encode(events, forKey: .events)
            try c.encode(environmentIds, forKey: .environmentIds)
            var h = c.nestedContainer(keyedBy: AnyKey.self, forKey: .headers)
            for (k, v) in headers {
                if let v { try h.encode(v, forKey: AnyKey(k)) } else { try h.encodeNil(forKey: AnyKey(k)) }
            }
        }

        struct AnyKey: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(_ s: String) { stringValue = s }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
    }

    private struct Created: Decodable, Sendable {
        let webhook: ProjWebhook
        let secret: String
    }

    private func save() {
        guard !events.isEmpty else { failure = "Choose at least one event"; return }
        var h: [String: String?] = [:]
        for row in headers {
            let n = row.name.trimmingCharacters(in: .whitespaces)
            guard !n.isEmpty else { continue }
            if row.removed { h[n] = .some(nil) } else if !row.existing || !row.value.isEmpty { h[n] = .some(row.value) }
        }
        let trimmedURL = url.trimmingCharacters(in: .whitespaces)
        let input = Input(name: String(name.trimmingCharacters(in: .whitespaces).prefix(80)), url: trimmedURL.isEmpty ? nil : trimmedURL,
                          events: events, environmentIds: envs, headers: h)
        Task {
            busy = true
            defer { busy = false }
            do {
                if let webhook {
                    let updated: ProjWebhook = try await context.client.call("PATCH", "/webhooks/\(webhook.id.uuidString)", body: input)
                    saved(updated, nil)
                } else {
                    let created: Created = try await context.client.call("POST", "/projects/\(context.project.id.uuidString)/webhooks", body: input)
                    saved(created.webhook, created.secret)
                }
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func loadDeliveries() async {
        guard let webhook else { return }
        deliveries = (try? await context.client.get("/webhooks/\(webhook.id.uuidString)/deliveries")) ?? []
    }

    /// Sends a test event and says how it went.
    static func test(_ client: APIClient, _ id: UUID) async -> Toast {
        do {
            let d: ProjDelivery = try await client.call("POST", "/webhooks/\(id.uuidString)/test", body: Empty())
            return d.error.isEmpty ? Toast(text: "Delivered (\(d.statusCode))") : Toast(text: "Test failed: \(d.error)", failed: true)
        } catch {
            return Toast(text: error.localizedDescription, failed: true)
        }
    }
}
