import SwiftUI

/// Making a token: its name, what it may touch and until when; then the token itself, once.
struct CreateTokenDialog: View {
    @Binding var locked: Bool
    let made: (UUID) -> Void
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var role = ""
    @State private var days = 90
    /// Nil: every project.
    @State private var only: Set<UUID>?
    @State private var token: Made?
    @State private var failure: Error?

    private struct Made: Decodable, Sendable { let id: UUID; let token: String; let expiresAt: Date? }
    private struct Wanted: Encodable, Sendable { let name: String; let role: String; let projects: [UUID]; let expiresInDays: Int }

    private var typed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        if let token {
            DialogFrame("Copy Your Token", text: "It is not shown again.", closes: false) {
                VStack(alignment: .leading, spacing: 8) {
                    CopyField(token.token)
                    if let end = token.expiresAt { Text("Works until \(Format.date(end))").type(.caption).foregroundStyle(.fgMuted) }
                }
            } footer: {
                Button("Done") { dismiss(); made(token.id) }.modifier(MainDialogButton())
            }
            .dialogStep()
        } else {
            form.dialogStep()
        }
    }

    private var form: some View {
        DialogFrame("Create Token") {
            VStack(alignment: .leading, spacing: 20) {
                FormField("Name") { Field("Name", text: $name, prompt: "GitHub Actions", focusesFirst: true).autocorrectionDisabled() }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        FormField("Access") { PickerButton("Access", selection: $role, options: AccountKey.access.map { ($0.role, $0.label) }, asField: true) }
                        FormField("Expires") {
                            PickerButton("Expires", selection: $days, options: [(30, "In 30 days"), (90, "In 90 days"), (365, "In a year"), (0, "Never")], asField: true)
                        }
                    }
                    Text(AccountKey.access.first { $0.role == role }?.hint ?? "").type(.caption).foregroundStyle(.fgSubtle).fixedSize(horizontal: false, vertical: true)
                }
                ProjectChoice(projects: model.projects ?? [], only: $only)
                if let failure { Problem(failure, pane: "agents") }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Create", .primary) { await create() }.disabled(typed.isEmpty || only?.isEmpty == true).keyboardShortcut(.defaultAction)
        }
    }

    private func create() async {
        failure = nil
        do {
            let answer: Made = try await session.client.post("/tokens", body: Wanted(name: String(typed.prefix(100)), role: role, projects: Array(only ?? []), expiresInDays: days))
            locked = true
            withAnimation(.panel) { token = answer }
        } catch { failure = error }
    }
}

/// Which projects a token reaches: all of them, later ones too (nil), or only the ones that are ticked.
struct ProjectChoice: View {
    let projects: [ProjectSummary]
    @Binding var only: Set<UUID>?
    @Environment(Session.self) private var session
    @State private var query = ""

    /// Past this many, projects are searched rather than read.
    private static let searchFrom = 8

    private var rows: [ProjectSummary] {
        let typed = query.trimmingCharacters(in: .whitespaces)
        return projects.filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        FormField("Projects") {
            VStack(alignment: .leading, spacing: 8) {
                Segmented("Projects", selection: Binding(get: { only != nil }, set: { only = $0 ? only ?? [] : nil }), options: [(false, "All Projects"), (true, "Only Some")])
                if let ticked = only {
                    if projects.count > Self.searchFrom { Field("Search projects", text: $query, prompt: "Search") }
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { project in
                                TickRow(project.name, on: ticked.contains(project.id)) {
                                    only = ticked.symmetricDifference([project.id])
                                } lead: { ProjectLogo(address: project.logo, installation: session.installation, size: 24) }
                            }
                            if rows.isEmpty { Text("No project by that name").type(.body).foregroundStyle(.fgMuted).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading) }
                        }
                    }
                    .frame(height: min(CGFloat(max(rows.count, 1)) * TickRow<EmptyView>.height, 224))
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .animation(.panel, value: only == nil)
    }
}

/// One of several things that can each be on: a box to tick, and what it is.
struct TickRow<Lead: View>: View {
    static var height: CGFloat { max(40, Size.target) }

    let title: String
    var note: String?
    let on: Bool
    let toggle: () -> Void
    @ViewBuilder var lead: Lead

    init(_ title: String, note: String? = nil, on: Bool, toggle: @escaping () -> Void, @ViewBuilder lead: () -> Lead) {
        self.title = title
        self.note = note
        self.on = on
        self.toggle = toggle
        self.lead = lead()
    }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(on ? .accent : .surface3)
                    .overlay { if on { Icon(.check, size: 13, stroke: 2.5).foregroundStyle(.accentFg) } }
                    .frame(width: 20, height: 20)
                lead
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).type(.body).foregroundStyle(.fg).lineLimit(note == nil ? 1 : 2)
                    if let note { Text(note).type(.caption).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.press, value: on)
        .accessibilityAddTraits(on ? [.isToggle, .isSelected] : .isToggle)
    }
}
