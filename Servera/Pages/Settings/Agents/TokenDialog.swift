import SwiftUI

/// Making a token: its name, what it may do and until when; then the token itself, once. It is for one
/// project, or without `project` for those that are chosen.
struct TokenDialog: View {
    var project: ProjectModel?
    /// The token is there, which is shown only once: nothing but its own button ends the dialog.
    @Binding var locked: Bool
    let made: (UUID) -> Void
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var picked: String?
    @State private var days = 90
    /// Nil: every project, later ones too.
    @State private var only: Set<UUID>?
    @State private var token: Made?
    @State private var way = TokenRules.Way.token
    @State private var failure: Error?

    private struct Made: Decodable, Sendable { let id: UUID; let token: String; let expiresAt: Date? }
    private struct Wanted: Encodable, Sendable { let name: String; let role: String; let projects: [String]; let expiresInDays: Int }

    private var typed: String { name.trimmingCharacters(in: .whitespaces) }
    private var access: [TokenRules.Access] {
        TokenRules.access(for: project.map { [session.role(in: $0)].compactMap(\.self) } ?? session.workspaces.compactMap(\.role), inProject: project != nil)
    }
    private var chosen: TokenRules.Access { access.first { $0.role == picked } ?? access[0] }

    var body: some View {
        if let token {
            DialogFrame("Copy Your Token", text: "It is not shown again.", closes: false) {
                VStack(alignment: .leading, spacing: 12) {
                    Segmented("How it is used", selection: $way, options: [(.token, "Token"), (.terminal, "Terminal"), (.agent, "Agent")])
                    CodeBlock(TokenRules.use(token.token, at: session.installation.origin, way), way == .terminal ? .shell : way == .agent ? .json : .text)
                    if let end = token.expiresAt { Text("Works until \(Format.shortDate(end))").type(.caption).foregroundStyle(.fgMuted) }
                }
            } footer: {
                Button("Done") { dismiss(); made(token.id) }.modifier(MainDialogButton(leaves: true))
            }
            .dialogStep()
        } else {
            form.dialogStep()
        }
    }

    private var form: some View {
        DialogFrame("Create Token") {
            VStack(alignment: .leading, spacing: 20) {
                FormField("Name", wants: typed.isEmpty ? "Enter a name" : nil) { Field("Name", text: $name, prompt: "GitHub Actions", focusesFirst: true).autocorrectionDisabled() }
                VStack(alignment: .leading, spacing: 8) {
                    FieldRow {
                        if access.count > 1 {
                            FormField("Access") {
                                PickerButton("Access", selection: Binding(get: { chosen.role }, set: { picked = $0 }), options: access.map { ($0.role, $0.label) }, asField: true)
                            }
                        }
                        FormField("Expires") {
                            PickerButton("Expires", selection: $days, options: [(30, "In 30 days"), (90, "In 90 days"), (365, "In a year"), (0, "Never")], asField: true)
                        }
                    }
                    if access.count > 1 { Text(chosen.hint).type(.caption).foregroundStyle(.fgSubtle).fixedSize(horizontal: false, vertical: true) }
                }
                if project == nil { ProjectChoice(projects: model.projects ?? [], only: $only) }
                if let failure { Problem(failure, pane: "agents") }
            }
            .onChange(of: name) { failure = nil }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Create", .primary) { await create() }.keyboardShortcut(.defaultAction)
        }
    }

    private func create() async {
        failure = nil
        let wanted = Wanted(name: String(typed.prefix(100)), role: chosen.role, projects: TokenRules.named(project.map { [$0.id] } ?? Array(only ?? [])), expiresInDays: days)
        do {
            let answer: Made = try await session.client.post("/tokens", body: wanted)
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
        FormField("Projects", wants: only?.isEmpty == true ? "Choose a project" : nil) {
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
