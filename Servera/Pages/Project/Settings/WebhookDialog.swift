import SwiftUI

/// Adding or changing a webhook: where it goes and what is sent there; for a receiver of one's own,
/// then its secret.
struct WebhookDialog: View {
    let project: ProjectModel
    let catalog: [Webhooks.Event]
    /// The one to change; none adds one.
    let webhook: Webhook?
    let saved: (UUID) async -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide
    @State private var address = ""
    @State private var name: String
    @State private var presses = 0
    @State private var which: WebhookEvents
    @State private var events: Set<String>
    /// Nothing: all of them, later ones too.
    @State private var only: Set<UUID>?
    @State private var headers: [Header]
    @State private var problem: String?
    /// What went wrong that is not about the address.
    @State private var failure: String?
    /// Said once Add was pressed with nothing chosen.
    @State private var incomplete = false
    @State private var secret: String?

    private struct Header: Identifiable {
        let id = UUID()
        var name = ""
        var value = ""
        /// The installation has it already; it never tells the value.
        var stored = false
    }

    init(project: ProjectModel, catalog: [Webhooks.Event], webhook: Webhook?, saved: @escaping (UUID) async -> Void) {
        self.project = project
        self.catalog = catalog
        self.webhook = webhook
        self.saved = saved
        _name = State(initialValue: webhook?.name ?? "")
        _which = State(initialValue: webhook.map { WebhookEvents($0.events, of: catalog) } ?? .problems)
        _events = State(initialValue: Set(webhook?.events ?? catalog.problems))
        _only = State(initialValue: webhook.flatMap { $0.environmentIds.isEmpty ? nil : Set($0.environmentIds) })
        _headers = State(initialValue: (webhook?.headerNames ?? []).map { Header(name: $0, stored: true) })
    }

    private var receiver: String { trimmed.isEmpty ? webhook?.format ?? "servera" : Webhook.receiver(of: trimmed) }
    private var trimmed: String { address.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        if let secret {
            DialogFrame("Copy the Signing Secret", text: "Each request's X-Servera-Signature is made with it. It is not shown again.") {
                CopyField(secret)
            } footer: {
                WorkButton("Done", .primary) { dismiss() }
            }
            .interactiveDismissDisabled()
        } else {
            DialogFrame(webhook.map { "Edit \($0.title)" } ?? "Add Webhook") {
                VStack(alignment: .leading, spacing: 20) {
                    destination
                    eventChoice
                    environmentChoice
                    headerFields
                    if let failure {
                        Text(failure).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .scrollsInDialog()
            } footer: {
                if wide, takesHeaders {
                    Button("Add Header", action: addHeader).buttonStyle(.pill(.ghost)).padding(.leading, -24)
                        .frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                }
                Button("Cancel") { dismiss() }.dialogButton()
                WorkButton(webhook == nil ? "Add" : "Save", .primary, presses: presses) { await save() }.disabled(webhook == nil && trimmed.isEmpty)
            }
        }
    }

    // MARK: The form

    @ViewBuilder
    private var destination: some View {
        FormField("Address", hint: webhook == nil ? nil : "Leave empty to keep it", error: problem) {
            Field("Address", text: $address, prompt: webhook?.url ?? "https://", wrong: problem != nil, focusesFirst: webhook == nil) { presses += 1 }
                .overlay(alignment: .trailing) {
                    if receiver != "servera" { ChannelMark(kind: receiver, size: 16).padding(.trailing, 14).allowsHitTesting(false).transition(.opacity) }
                }
                .animation(.press, value: receiver)
                #if os(iOS)
                .keyboardType(.URL).textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
        }
        .onChange(of: address) { problem = nil }
        FormField("Name") {
            Field("Name", text: $name, prompt: trimmed.isEmpty && webhook == nil ? "Optional" : Webhook.title("", receiver, trimmed.isEmpty ? webhook?.url ?? "" : trimmed)) { presses += 1 }
        }
    }

    private var eventChoice: some View {
        FormField("Events", hint: which == .problems ? "Crashes, failures and monitors" : which == .all ? "Also every deployment and recovery" : nil,
                  error: incomplete && which == .some && events.isEmpty ? "Choose at least one event" : nil) {
            Segmented("Events", selection: Binding { which } set: { next in
                // The ticks start from what was sent until now.
                if next == .some, which != .some { events = Set(which == .all ? catalog.map(\.type) : catalog.problems) }
                which = next
            }, options: [(.problems, "Problems"), (.all, "Everything"), (.some, "Only Some")])
            if which == .some {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(groups, id: \.self) { group in
                        let items = catalog.filter { $0.group == group }, types = Set(items.map(\.type)), on = events.intersection(types).count
                        VStack(alignment: .leading, spacing: 0) {
                            Tick(group, strong: true, on: on == items.count, mixed: on > 0) { if on == items.count { events.subtract(types) } else { events.formUnion(types) } }
                            columns {
                                ForEach(items) { event in
                                    Tick(event.label, on: events.contains(event.type)) { events.formSymmetricDifference([event.type]) }.help(event.description)
                                }
                            }
                            .padding(.leading, 28)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private var groups: [String] { catalog.reduce(into: []) { if !$0.contains($1.group) { $0.append($1.group) } } }

    @ViewBuilder
    private var environmentChoice: some View {
        let own = project.environments.filter { $0.preview == nil || only?.contains($0.id) == true }
        if own.count > 1 || only != nil {
            FormField("Environments", error: incomplete && only?.isEmpty == true ? "Choose at least one environment" : nil) {
                Segmented("Environments", selection: Binding { only != nil } set: { only = $0 ? only ?? [] : nil }, options: [(false, "All"), (true, "Only Some")])
                if let only {
                    columns {
                        ForEach(own) { environment in
                            Tick(environment.label, on: only.contains(environment.id)) { self.only?.formSymmetricDifference([environment.id]) }
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private func columns(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading), count: wide ? 2 : 1), alignment: .leading, spacing: 0, content: content)
    }

    @ViewBuilder
    private var headerFields: some View {
        if !headers.isEmpty {
            FormField("Headers") {
                VStack(spacing: 8) {
                    ForEach($headers) { $header in
                        HStack(spacing: 8) {
                            Field("Header name", text: $header.name, prompt: "Name", mono: true, focusesFirst: !header.stored).asIdentifier().disabled(header.stored).frame(maxWidth: 200)
                            Field("Value of \(header.name.isEmpty ? "the header" : header.name)", text: $header.value, prompt: header.stored ? wide ? "Leave empty to keep it" : "Unchanged" : "Value", mono: true, secure: true) { presses += 1 }
                            IconButton(.x, "Remove \(header.name.isEmpty ? "header" : header.name)") { withAnimation(.surface) { headers.removeAll { $0.id == header.id } } }
                                .padding(.trailing, -8)
                        }
                    }
                }
            }
        }
        // On a phone the foot is for the two buttons under the thumb.
        if !wide, takesHeaders { Button("Add Header", action: addHeader).buttonStyle(.pill(.secondary, .small)) }
    }

    /// Slack and Discord read none.
    private var takesHeaders: Bool { receiver == "servera" }

    private func addHeader() { withAnimation(.surface) { headers.append(Header()) } }

    // MARK: Saving

    private struct Wanted: Encodable, Sendable {
        let name: String
        let url: String?
        let events: [String]
        let environmentIds: [UUID]
        /// A value sets a header, null removes it.
        let headers: [String: String?]
    }

    private struct Answer: Decodable, Sendable {
        let webhook: Webhook
        let secret: String
    }

    private func save() async {
        failure = nil
        incomplete = (which == .some && events.isEmpty) || only?.isEmpty == true
        guard !incomplete else { return }
        var changed: [String: String?] = [:]
        let left = Set(headers.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() })
        for name in webhook?.headerNames ?? [] where !left.contains(name.lowercased()) { changed.updateValue(nil, forKey: name) }
        // One that is stored and left empty stays as it is.
        for header in headers where !header.stored || !header.value.isEmpty {
            let name = header.name.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { changed.updateValue(header.value, forKey: name) }
        }
        let wanted = Wanted(name: String(name.trimmingCharacters(in: .whitespaces).prefix(80)), url: trimmed.isEmpty ? nil : trimmed,
                            events: which == .all ? ["*"] : which == .problems ? catalog.problems : catalog.map(\.type).filter(events.contains),
                            environmentIds: Array(only ?? []), headers: changed)
        do {
            if let webhook {
                try await project.client.patch("/webhooks/\(webhook.id.uuidString)", body: wanted)
                await saved(webhook.id)
                dismiss()
            } else {
                let answer: Answer = try await project.client.post("/projects/\(project.id.uuidString)/webhooks", body: wanted)
                await saved(answer.webhook.id)
                if answer.webhook.format == "servera" { withAnimation(.panel) { secret = answer.secret } } else { dismiss() }
            }
        } catch {
            let said = error.localizedDescription
            withAnimation(.surface) {
                // The server calls it by its name in the request; it is read under the address here.
                if let named = said.firstMatch(of: /(?i)^url (destination )?/) { problem = "The address " + said[named.range.upperBound...] } else { failure = said }
            }
        }
    }
}

/// One of several things that are chosen together.
private struct Tick: View {
    let title: String
    var strong = false
    let on: Bool
    var mixed = false
    let toggle: () -> Void

    init(_ title: String, strong: Bool = false, on: Bool, mixed: Bool = false, toggle: @escaping () -> Void) {
        self.title = title
        self.strong = strong
        self.on = on
        self.mixed = mixed
        self.toggle = toggle
    }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(on || mixed ? .accent : .field)
                    RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.borderStrong, lineWidth: 1).opacity(on || mixed ? 0 : 1)
                    if on || mixed { Icon(on ? .check : .minus, size: 12).foregroundStyle(.accentFg) }
                }
                .frame(width: 18, height: 18)
                Text(title).type(.body, strong ? .medium : .regular).foregroundStyle(.fg).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: max(Size.target, 34))
            .contentShape(.rect)
            .animation(.press, value: on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isToggle, .isSelected] : .isToggle)
    }
}
