import SwiftUI

/// An environment saved as a template of the workspace: its name, and what becomes of each value.
struct SaveTemplateDialog: View {
    let project: ProjectModel
    let workspace: UUID
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var description = ""
    @State private var environment: UUID?
    @State private var draft: TemplateDraft?
    @State private var chosen: [String: TemplateDraft.Use] = [:]
    /// Why the values could not be read, and why it could not be saved.
    @State private var unread: String?
    @State private var problem: String?

    /// It has a name already: on a phone the keyboard would cover what is to be decided.
    #if os(macOS)
    private static let focuses = true
    #else
    private static let focuses = false
    #endif

    init(project: ProjectModel, workspace: UUID, name: String) {
        self.project = project
        self.workspace = workspace
        _name = State(initialValue: String(name.prefix(SaveTemplate.longestName)).trimmed)
        // A pull request's preview is not what one starts from again.
        let own = project.environments.filter { $0.preview == nil }
        _environment = State(initialValue: (own.first { $0.id == project.environmentID } ?? own.first)?.id)
    }

    var body: some View {
        DialogFrame("Save as Template", text: "Data and custom domains are left out.") {
            #if os(macOS)
            // A field's edge is drawn around it, where the scrolling part would cut it.
            DialogScroll { form.padding(.vertical, 2) }.padding(.vertical, -2)
            #else
            form
            #endif
            if let problem { Text(problem).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).padding(.top, 16) }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Save", .primary, action: save).disabled(draft == nil).keyboardShortcut(.defaultAction)
        }
        .task(id: environment) { await read() }
    }

    private var form: some View {
        let environments = project.environments.filter { $0.preview == nil }
        return VStack(alignment: .leading, spacing: 20) {
            FormField("Name", wants: name.isBlank ? "Enter a name" : nil) { Field("Name", text: $name, focusesFirst: Self.focuses) }
                .onChange(of: name) { if name.count > SaveTemplate.longestName { name = String(name.prefix(SaveTemplate.longestName)) } }
            FormField("Description") { Field("Description", text: $description, prompt: "Optional") }
                .onChange(of: description) { if description.count > SaveTemplate.longestDescription { description = String(description.prefix(SaveTemplate.longestDescription)) } }
            if environments.count > 1 {
                FormField("Environment") {
                    PickerButton("Environment", selection: $environment, options: environments.map { (Optional($0.id), $0.name) }, asField: true)
                }
            }
            if let draft {
                group("Secrets", note: "Never saved", draft.values.filter(\.secret))
                group("Other Values", draft.values.filter { !$0.secret })
            } else if let unread {
                PageError(unread) { await read() }
            } else {
                VStack(alignment: .leading, spacing: 28) { ForEach([176, 128, 208] as [CGFloat], id: \.self) { Skeleton(width: $0) } }
                    .padding(.vertical, 12)
                    .accessibilityElement()
                    .accessibilityLabel("Loading")
            }
        }
    }

    @ViewBuilder
    private func group(_ title: String, note: String? = nil, _ values: [TemplateDraft.Value]) -> some View {
        if !values.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title).type(.subtitle, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                    if let note { Text(note).type(.caption).foregroundStyle(.fgSubtle) }
                }
                .padding(.top, 4)
                .padding(.bottom, 6)
                ForEach(values) { value in
                    if value.id != values.first?.id { Hairline() }
                    ValueRow(value: value, use: Binding { value.use(chosen) } set: { chosen[value.id] = $0 })
                }
            }
        }
    }

    private func read() async {
        guard let environment else { return }
        (draft, unread) = (nil, nil)
        do {
            let found: TemplateDraft = try await project.client.get("/projects/\(project.id.uuidString)/template", query: ["environment": environment.uuidString])
            guard self.environment == environment else { return } // another one was chosen while it was asked for again
            withAnimation(.panel) { draft = found }
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled || self.environment != environment { return }
            withAnimation(.panel) { unread = error.said }
        }
    }

    private func save() async throws {
        guard let environment, let draft else { return }
        withAnimation(.surface) { problem = nil }
        do {
            let saved: SavedTemplate = try await project.client.call("POST", "/projects/\(project.id.uuidString)/template",
                                                                     body: SaveTemplate(environment: environment, name: name, description: description, draft: draft, chosen: chosen))
            await AddShelf.of(project.installation).readSaved(workspace)
            toasts.show("\(saved.name) is a template now")
            dismiss()
        } catch {
            withAnimation(.surface) { problem = error.said }
            // A variable may have been added meanwhile: the list is read again, and what was chosen stays.
            if let now: TemplateDraft = try? await project.client.get("/projects/\(project.id.uuidString)/template", query: ["environment": environment.uuidString]),
               self.environment == environment { self.draft = now }
        }
    }
}

/// One value and what becomes of it.
private struct ValueRow: View {
    let value: TemplateDraft.Value
    @Binding var use: TemplateDraft.Use
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        // The largest text has no room for both.
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 16))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                // A long name breaks after an underscore.
                Text(value.name.replacingOccurrences(of: "_", with: "_\u{200B}")).type(.body, .medium).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
                Text(value.note).type(.caption).foregroundStyle(.fgMuted).lineLimit(size.isAccessibilitySize ? 3 : 1).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            PickerButton("\(value.name) of \(value.services)", selection: $use, options: value.uses.map { ($0, $0.label) })
        }
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
    }
}
