import SwiftUI

/// Which files a push has to change to be deployed: gitignore patterns, set in a dialog.
struct WatchPathsSetting: View {
    @Environment(ServiceSettings.self) private var settings
    @State private var open = false

    var body: some View {
        let paths = (settings["source.watchPaths"].array ?? []).compactMap(\.string), root = RepositoryTree.root(settings["source.rootDir"].string)
        // Without a pattern it is the directory that is built.
        let only = paths.isEmpty ? (root.isEmpty ? nil : "/\(root)") : paths.count == 1 ? paths[0] : nil
        SettingRow("Watch paths", waiting: settings.waiting("source.watchPaths"),
                   value: only ?? (paths.isEmpty ? "Everything" : "\(paths.count) patterns"), mono: only != nil,
                   action: settings.canEdit || paths.count > 1 ? { open = true } : nil)
            .anchored("source.watchPaths")
            .dialog(isPresented: $open) { WatchPathsDialog(paths: paths, root: root).environment(settings) }
    }
}

private struct WatchPathsDialog: View {
    @State var paths: [String]
    let root: String
    @State private var text = ""
    @State private var tree = RepositoryTree()
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    private var typed: String { text.trimmingCharacters(in: .whitespaces) }
    private var all: [String] { typed.isEmpty || paths.contains(typed) ? paths : paths + [typed] }

    var body: some View {
        let offers = typed.isEmpty ? [] : Array(RepositoryTree.filter(tree.patterns(under: root), typed: typed, without: paths).prefix(6))
        SettingForm("Watch Paths", text: "A push is deployed only when it changes a file that matches. Without a pattern, \(root.isEmpty ? "every push is" : "every push that changes /\u{2060}\(root) is").") {
            let all = all
            try await settings.save("source.watchPaths", all.isEmpty ? .null : .array(all.map { .string($0) }))
            dismiss()
        } fields: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Field("Pattern", text: $text, prompt: "Add a pattern, like /apps/api/**", mono: true, submit: add)
                    if !tree.patterns(under: root).isEmpty { suggestions }
                    if !typed.isEmpty { Button("Add", action: add).buttonStyle(.pill(.secondary)) }
                }
                if !offers.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(offers, id: \.self) { offer in
                            PickRow { text = offer; add() } label: { Text(offer).type(.caption, mono: true).truncationMode(.middle) }
                        }
                        if let note = tree.note { Text(note).type(.caption).foregroundStyle(.fgSubtle).padding(.vertical, 6) }
                    }
                }
                ForEach(paths, id: \.self) { path in
                    HStack(spacing: 8) {
                        Text(path).type(.caption, mono: true).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Spacer(minLength: 0)
                        IconButton(.x, "Remove \(path)", size: 16) { withAnimation(.leave) { paths.removeAll { $0 == path } } }
                    }
                    .padding(.leading, 14)
                    .transition(.opacity)
                }
            }
        }
        .task { tree = await RepositoryTree.read(settings) }
    }

    private var suggestions: some View {
        Menu {
            Section(tree.note ?? "") {
                ForEach(RepositoryTree.filter(tree.patterns(under: root), typed: "", without: paths).prefix(80), id: \.self) { offer in
                    Button(offer) { text = offer; add() }
                }
            }
        } label: { FieldEnd(icon: .folder) }
            .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(QuietRound()).fixedSize()
            .accessibilityLabel("Patterns from the repository")
            .help("Patterns from the repository")
    }

    private func add() {
        withAnimation(.panel) { paths = all }
        text = ""
    }
}
