import SwiftUI

/// Variables (docs/design.md): a list of names and values and nothing more, of a service or those a
/// project shares. With a laptop's room everything is done in the rows; on a phone a press opens a
/// sheet for one variable. What concerns all of them is in the menu.
struct VariablesEditor: View {
    @State private var store: VariableStore
    @State private var sheet: VariableSheet.Of?
    @State private var room: CGFloat = 700
    @FocusState private var finding: Bool
    @Environment(\.isWide) private var wide
    @Environment(\.scenePhase) private var phase
    @Environment(Toasts.self) private var toasts: Toasts?
    @Environment(LiveChanges.self) private var live: LiveChanges?
    @Environment(InstallationModel.self) private var installation: InstallationModel?

    /// With more than this a list has a field to find one in.
    private static let many = 12

    init(_ project: ProjectModel, service: UUID? = nil) {
        _store = State(initialValue: VariableStore(project, service: service))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if store.refused {
                Pane { EmptyRow("Viewers cannot see variables") }
            } else if store.list == nil, let failure = store.failure {
                PageError(failure) { await store.load() }
            } else {
                if store.list == nil ? store.lastCount > Self.many : store.rows.count > Self.many || !store.find.isEmpty {
                    // It comes with its list, and has its place before.
                    FindVariable(text: $store.find, focused: $finding).opacity(store.list == nil ? 0 : 1).disabled(store.list == nil)
                }
                // The last ones are Add Variable, and what Servera provides to a service.
                if let list = store.list { pane(list) } else { SkeletonRows(min(store.lastCount, 20) + (store.service == nil ? 1 : 2)) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .showsOffers()
        .onGeometryChange(for: CGFloat.self) { $0.bounds(of: .scrollView)?.height ?? 700 } action: { room = $0 }
        .modifier(PageKeys(on: store.list != nil && !finding, paste: { store.paste($0) }, find: { finding = true }))
        .dialog(item: $store.question, size: .small) { question in
            QuestionFrame(question.title, text: question.text, action: question.action, danger: question.danger) {
                try await question.yes()
                store.question = nil
            }
        }
        .dialog(item: Binding(get: { store.text }, set: { if $0 == nil, let old = store.text { store.closed(old) } }), size: .extra) {
            AsTextDialog(store: store, text: $0, height: min(420, max(200, room * (wide ? 0.55 : 0.42))))
        }
        .dialog(item: $sheet) { VariableSheet(store: store, of: $0) }
        .onChange(of: deleted, initial: true) { _, now in store.deleted = now }
        .onAppear { store.toasts = toasts; store.came() }
        .onDisappear { store.went() }
        .onChange(of: phase) { _, now in if now == .background { store.hide() } }
        .task { await store.run(live) }
    }

    private var deleted: [VariableProblem.Gone] {
        (installation?.deleted?.items ?? []).filter { $0.kind == "service" && $0.projectId == store.project.id }.map { .init(id: $0.id, name: $0.name) }
    }

    /// What can be done with all of them at once.
    private var listMenu: some View {
        RowMenu("More for All Variables") {
            Button("Edit as Text…") { store.editAsText() }
            Button("Copy All") { store.copyAll() }.disabled(store.list?.variables.isEmpty != false)
            Button(store.shown ? "Hide Values" : "Show Values") { withAnimation(.surface) { store.shown.toggle() } }
                .disabled(store.list?.variables.isEmpty != false)
        }
    }

    // MARK: The list

    private var looked: String { store.find.trimmingCharacters(in: .whitespaces) }

    private func pane(_ list: VariableList) -> some View {
        let rows = looked.isEmpty ? store.rows : store.rows.filter { $0.found(looked) }
        let provided = looked.isEmpty ? list.provided : list.provided.filter { VariableList.named($0, looked) }
        // One the service has itself, or had until the next deploy, stands among its own.
        let shared = list.shared.filter { name in VariableList.named(name, looked) && !store.rows.contains { $0.key == name } }
        let nothing = !looked.isEmpty && rows.isEmpty && provided.isEmpty && shared.isEmpty
        return Pane {
            ForEach(rows) { row in
                if let v = row.variable {
                    VariableRow(store: store, list: list, v: v) { sheet = .init(key: v.key) }
                } else if let gone = row.gone {
                    DeletedVariableRow(store: store, change: gone)
                }
            }
            ForEach(store.further, id: \.self) { Text($0).type(.body).foregroundStyle(.warning).rowText() }
            if nothing { EmptyRow("Nothing is called “\(looked)”") }
            if let adding = store.adding {
                AddingRow(store: store, adding: adding)
            } else {
                ActionRow("Add Variable", icon: .plus) { add(nothing) } end: { listMenu }
            }
            if !provided.isEmpty || !shared.isEmpty {
                ProvidedVariables(shared: shared, names: provided, values: list.resolved, sealed: list.unreadable, open: !looked.isEmpty, shown: store.shown)
            }
        }
    }

    private func add(_ named: Bool) {
        // Someone looked for it, and it is not there: that is its name.
        let name = named ? VariableList.asName(looked).uppercased() : ""
        if wide { store.add(name) } else { sheet = .init(name: name) }
    }
}

extension View {
    fileprivate func rowText() -> some View {
        fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
    }
}

private struct FindVariable: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Icon(.search, size: 16).foregroundStyle(.fgSubtle)
            TextField("Search variables", text: $text, prompt: Text("Search").foregroundStyle(.fgSubtle))
                .textFieldStyle(.plain)
                .type(.body)
                .foregroundStyle(.fg)
                .focused(focused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                #else
                .onExitCommand { if text.isEmpty { focused.wrappedValue = false } else { text = "" } }
                #endif
            if !text.isEmpty {
                Button { text = ""; focused.wrappedValue = true } label: {
                    Icon(.x, size: 14).foregroundStyle(.fgMuted).frame(width: 28, height: 28)
                }
                .buttonStyle(QuietRound())
                .accessibilityLabel("Clear")
                .padding(.trailing, -9)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: Size.button)
        .background(focused.wrappedValue ? .bg : .surface2, in: .capsule)
        .overlay { if focused.wrappedValue { Capsule().strokeBorder(.fg, lineWidth: 1.5) } }
        .contentShape(.capsule)
        .onTapGesture { focused.wrappedValue = true }
        .animation(.press, value: focused.wrappedValue)
    }
}

/// The whole list as the text of a .env file. A line that is gone deletes its variable; what would
/// change is said before it is saved.
private struct AsTextDialog: View {
    let store: VariableStore
    let text: ListAsText
    let height: CGFloat
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide

    var body: some View {
        let edit = text.edit
        let ahead = text.ahead(edit.patch)
        let wrong = edit.errors.first.map { "Line \($0.line): \($0.why)" + (edit.errors.count > 1 ? ", and \(Format.plural(edit.errors.count - 1, "more line"))" : "") }
        let says = Text(text.error ?? wrong ?? (ahead.isEmpty ? " " : ahead)).type(.caption)
            .foregroundStyle(text.error ?? wrong == nil ? .fgMuted : .danger).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity)
        DialogFrame("Edit as Text") {
            VStack(alignment: .leading, spacing: 10) {
                TypedField(label: "Variables as text", typed: text.typed, prompt: "NAME=value", wrong: text.error != nil, height: height)
                    .coveredWhileAway()
                if !wide { says }
            }
            .padding(.bottom, wide ? 0 : -12)
        } footer: {
            if wide {
                says.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                Button("Cancel") { store.text = nil }.dialogButton(leaves: true)
            }
            WorkButton("Save", .primary) {
                do {
                    try await store.save(text)
                    store.text = nil
                } catch {
                    text.error = error.localizedDescription
                    text.typed.focus()
                }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!edit.errors.isEmpty || ahead.isEmpty)
        }
        .showsOffers()
        .onAppear { text.typed.onEscape = { dismiss() } }
    }
}

// MARK: - Keys anywhere on the page

/// ⌘V adds what a .env file holds, and / or ⌘F finds one, while nothing is typed in.
private struct PageKeys: ViewModifier {
    let on: Bool
    let paste: (String) -> Bool
    let find: () -> Void

    func body(content: Content) -> some View {
        #if os(macOS)
        content.background { if on { Catcher(paste: paste, find: find) } }
        #else
        content.background {
            if on {
                Group {
                    Button("Paste") { if let text = UIPasteboard.general.string { _ = paste(text) } }.keyboardShortcut("v", modifiers: .command)
                    Button("Find", action: find).keyboardShortcut("f", modifiers: .command)
                }
                .opacity(0)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
        }
        #endif
    }

    #if os(macOS)
    private struct Catcher: NSViewRepresentable {
        let paste: (String) -> Bool
        let find: () -> Void

        func makeNSView(context: Context) -> Watch { Watch() }
        func updateNSView(_ view: Watch, context: Context) {
            view.paste = paste
            view.find = find
        }
        static func dismantleNSView(_ view: Watch, coordinator: ()) { view.stop() }

        final class Watch: NSView {
            var paste: (String) -> Bool = { _ in false }
            var find: () -> Void = {}
            private var monitor: Any?

            override func hitTest(_ point: NSPoint) -> NSView? { nil }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                stop()
                guard window != nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self, let window = self.window, event.window === window, window.attachedSheet == nil, !(window.firstResponder is NSText) else { return event }
                    let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
                    let key = event.charactersIgnoringModifiers?.lowercased()
                    if flags == .command, key == "v", let text = Pasted.text(.general), self.paste(text) { return nil }
                    if flags == .command && key == "f" || flags.subtracting(.shift).isEmpty && event.characters == "/" {
                        self.find()
                        return nil
                    }
                    return event
                }
            }

            func stop() {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
        }
    }
    #endif
}
