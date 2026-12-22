import SwiftUI

/// Adding or changing a webhook: where it goes and what it gets, tried out on the way in as a channel
/// of the installation is; for a receiver of one's own, then its secret.
struct WebhookDialog: View {
    let project: ProjectModel
    let catalog: [Webhooks.Event]
    /// The one to change; none adds one.
    let webhook: Webhook?
    /// The project's others, which its name must tell it apart from.
    let others: [Webhook]
    let saved: (UUID) async -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide
    @State private var address = ""
    @State private var name: String
    @State private var which: WebhookEvents
    @State private var events: Set<String>
    /// Nothing: all of them, later ones too.
    @State private var only: Set<UUID>?
    @State private var headers: [Header]
    @State private var tried = Tried()
    @State private var made: Made?

    private struct Made { let secret: String; let arrived: Bool }

    private struct Header: Identifiable {
        let id = UUID()
        var name = ""
        var value = ""
        /// The installation has it already; it never tells the value.
        var stored = false

        var wants: String? {
            let named = !name.trimmingCharacters(in: .whitespaces).isEmpty
            return !value.isEmpty && !named ? "Enter its name" : !stored && named && value.isEmpty ? "Enter its value" : nil
        }
    }

    init(project: ProjectModel, catalog: [Webhooks.Event], webhook: Webhook?, others: [Webhook], saved: @escaping (UUID) async -> Void) {
        self.project = project
        self.catalog = catalog
        self.webhook = webhook
        self.others = others
        self.saved = saved
        _name = State(initialValue: webhook?.name ?? "")
        _which = State(initialValue: webhook.map { WebhookEvents($0.events, of: catalog) } ?? .problems)
        _events = State(initialValue: Set(webhook?.events ?? catalog.problems))
        _only = State(initialValue: webhook.flatMap { $0.environmentIds.isEmpty ? nil : Set($0.environmentIds) })
        _headers = State(initialValue: (webhook?.headerNames ?? []).map { Header(name: $0, stored: true) })
    }

    private var trimmed: String { address.trimmingCharacters(in: .whitespaces) }
    private var receiver: String { trimmed.isEmpty ? webhook?.format ?? "servera" : Webhook.receiver(of: trimmed) }
    private var taken: [String] { others.map(\.title) }
    /// What it is called without a name of its own.
    private var title: String { Webhook.title("", receiver, trimmed.isEmpty ? webhook?.url ?? "" : trimmed) }
    /// Its address names it: a second one of the same name has to be told apart.
    private var twin: Bool { taken.contains(title) }
    /// Only what reaches somewhere is worth a test: a new name saves at once.
    private var reaches: Bool { webhook == nil || !trimmed.isEmpty || !changedHeaders.isEmpty }
    /// What the server says is wrong with the address, to be read under its field.
    private var wrong: String? {
        guard let said = tried.problem?.summary, let named = said.firstMatch(of: /(?i)^url (destination )?/) else { return nil }
        return "The URL " + said[named.range.upperBound...]
    }

    var body: some View {
        Group {
            if let made {
                DialogFrame("Copy the Signing Secret",
                            text: "\(made.arrived ? "The test arrived. " : "")Each request’s X-Servera-Signature is made with this secret, which is not shown again.", closes: false) {
                    CopyField(made.secret, secret: false)
                } footer: {
                    Button("Done") { dismiss() }.modifier(MainDialogButton(leaves: true))
                }
                .interactiveDismissDisabled()
            } else {
                form
            }
        }
        .transition(.opacity)
        .takesOnePress(made != nil)
    }

    private var form: some View {
        DialogFrame(webhook.map { "Edit \($0.title)" } ?? "Add Webhook") {
            VStack(alignment: .leading, spacing: 20) {
                if webhook != nil { nameField }
                destination
                if webhook == nil, twin { nameField }
                eventChoice
                environmentChoice
                headerFields
                if wrong == nil { tried.note }
            }
            .scrollsInDialog()
        } footer: {
            if wide, receiver == "servera" { Button("Add Header", action: addHeader).buttonStyle(.pill(.ghost)).modifier(AsideButton()) }
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            if tried.problem != nil, !tried.answer.isEmpty { WorkButton(webhook == nil ? "Add Anyway" : "Save Anyway") { try await run(test: false) } }
            WorkButton(webhook == nil ? "Test and Add" : reaches ? "Test and Save" : "Save", .primary, done: reaches ? "Delivered" : nil) { try await run(test: reaches) }
                .keyboardShortcut(.defaultAction)
        }
        .onChange(of: address) { tried.clear() }
    }

    // MARK: The form

    private var nameField: some View {
        FormField("Name") { Field("Name", text: $name, prompt: title.counted(taken)) }
    }

    private var destination: some View {
        FormField("URL", hint: webhook == nil ? nil : "Leave it empty to keep this one.", error: wrong, wants: webhook == nil && trimmed.isEmpty ? "Paste the URL" : nil) {
            Field("URL", text: $address, prompt: webhook?.url ?? "https://example.com/alerts", wrong: wrong != nil, focusesFirst: webhook == nil)
                .addressWords()
                .overlay(alignment: .trailing) {
                    if receiver != "servera" { BrandLogo(receiver, size: 16).padding(.trailing, 14).allowsHitTesting(false).transition(.opacity) }
                }
                .animation(.press, value: receiver)
        }
    }

    private var eventChoice: some View {
        FormField("What it gets", wants: which == .some && events.isEmpty ? "Choose an event" : nil) {
            Segmented("What it gets", selection: Binding { which } set: { next in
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
            FormField("Environments", wants: only?.isEmpty == true ? "Choose an environment" : nil) {
                Segmented("Environments", selection: Binding { only != nil } set: { only = $0 ? only ?? [] : nil }, options: [(false, "All"), (true, "Only Some")])
                if let only {
                    columns {
                        ForEach(own) { environment in
                            Tick(environment.name, on: only.contains(environment.id)) { self.only?.formSymmetricDifference([environment.id]) }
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
                        WantsLine("Header \(header.id)", header.wants) {
                            HStack(spacing: 8) {
                                Field("Header name", text: $header.name, prompt: "Name", mono: true, focusesFirst: !header.stored).asIdentifier().disabled(header.stored).frame(maxWidth: 200)
                                    .transformEnvironment(\.asked) { if !header.name.isEmpty { $0 = 0 } }
                                Field("Value of \(header.name.isEmpty ? "the header" : header.name)", text: $header.value, prompt: header.stored ? "Leave empty to keep it" : "Value", mono: true, secure: true)
                                    .transformEnvironment(\.asked) { if !header.value.isEmpty { $0 = 0 } }
                                IconButton(.x, "Remove \(header.name.isEmpty ? "header" : header.name)") { withAnimation(.surface) { headers.removeAll { $0.id == header.id } } }
                                    .padding(.trailing, -8)
                            }
                        }
                    }
                }
            }
        }
        // On a phone the foot is for the two buttons under the thumb.
        if !wide, receiver == "servera" { Button("Add Header", action: addHeader).buttonStyle(.pill(.secondary, .small)) }
    }

    private func addHeader() { withAnimation(.surface) { headers.append(Header()) } }

    // MARK: Saving

    private struct Wanted: Encodable, Sendable {
        let name: String
        let url: String?
        let events: [String]
        let environmentIds: [UUID]
        /// A value sets a header, null removes it.
        let headers: [String: String?]
        /// These settings just passed a test.
        let checked: Bool?
    }

    private struct Check: Encodable, Sendable {
        let url: String?
        let headers: [String: String?]
        let webhookId: UUID?
    }

    private struct Answer: Decodable, Sendable {
        let webhook: Webhook
        let secret: String?
    }

    /// Only what is new: one that is stored and left empty stays as it is.
    private var changedHeaders: [String: String?] {
        var changed: [String: String?] = [:]
        let left = Set(headers.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() })
        for name in webhook?.headerNames ?? [] where !left.contains(name.lowercased()) { changed.updateValue(nil, forKey: name) }
        for header in headers where !header.stored || !header.value.isEmpty {
            let name = header.name.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { changed.updateValue(header.value, forKey: name) }
        }
        return changed
    }

    private func run(test: Bool) async throws {
        let client = project.client, url = trimmed.isEmpty ? nil : trimmed, headers = changedHeaders
        let typed = String(name.trimmingCharacters(in: .whitespaces).prefix(80))
        let wanted = Wanted(name: typed.isEmpty && twin ? title.counted(taken) : typed, url: url,
                            events: which == .all ? ["*"] : which == .problems ? catalog.problems : catalog.map(\.type).filter(events.contains),
                            environmentIds: Array(only ?? []), headers: headers, checked: test ? true : nil)
        var arrived = test
        try await tried.run(test ? {
            do {
                return try await client.call("POST", "/projects/\(project.id.uuidString)/webhooks/check", body: Check(url: url, headers: headers, webhookId: webhook?.id))
            } catch let error as APIError where error.status == 404 || error.status == 405 {
                // An installation that cannot try it first keeps it as it is.
                arrived = false
                return SetCheckResult(error: "", problem: nil)
            }
        } : nil) {
            let id: UUID
            if let webhook {
                try await client.patch("/webhooks/\(webhook.id.uuidString)", body: wanted)
                id = webhook.id
            } else {
                let answer: Answer = try await client.post("/projects/\(project.id.uuidString)/webhooks", body: wanted)
                id = answer.webhook.id
                if answer.webhook.format == "servera", let secret = answer.secret, !secret.isEmpty {
                    withAnimation(.panel) { made = Made(secret: secret, arrived: arrived) }
                    await saved(id)
                    return
                }
            }
            await saved(id)
            guard arrived else { return dismiss() }
            // A moment to see that it arrived.
            Task {
                try? await Task.sleep(for: Tried.seen)
                dismiss()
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
