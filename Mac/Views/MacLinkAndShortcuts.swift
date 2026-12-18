import SwiftUI

/// File → Open Link…: a dashboard address (https://…/projects/…), a pairing link or an app link,
/// taken from the clipboard when it holds one.
struct MacOpenLinkSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open Link").font(.title3.weight(.bold)).foregroundStyle(Theme.fg)
            ProjField(label: "Address", text: $text, placeholder: "https://servera.example.com/projects/…", mono: true)
                .onSubmit(open)
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(Theme.danger)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(SecondaryButtonStyle())
                    .frame(width: 110)
                Button("Open", action: open)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PrimaryButtonStyle())
                    .frame(width: 110)
                    .disabled(URL(string: text.trimmingCharacters(in: .whitespaces))?.scheme == nil)
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(Theme.bg)
        .onAppear {
            let pasted = UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString ?? ""
            if let url = URL(string: pasted.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme != nil, pasted.count < 2000 {
                text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    private func open() {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)) else { return }
        let links = MacLinks.shared
        if links.handle(url, model: model) {
            dismiss()
        } else {
            failure = links.failure
            links.failure = nil
        }
    }
}

/// The Mac's keyboard shortcuts (the dashboard's Keyboard Shortcuts dialog, ShortcutsDialog.tsx).
struct MacShortcutsView: View {
    @Environment(\.dismiss) private var dismiss

    private let groups: [(String, [(String, String)])] = [
        ("Everywhere", [
            ("⌘K", "Go to a project or service; in a project, add an app, database or bucket"),
            ("⇧⌘N", "New project"),
            ("⌥⌘N", "New window"),
            ("⇧⌘O", "Open a dashboard link"),
            ("⇧⌘P  ⌥⌘S  ⌥⌘A", "Projects, Servers, Agents"),
            ("⇧⌘R", "Reload"),
            ("⌘,", "Settings"),
            ("/", "Filter the projects"),
        ]),
        ("Project", [
            ("⌘N", "Add a service"),
            ("⌘1 – ⌘4", "Architecture, Observability, Logs, Settings"),
            ("⌘+  ⌘−  ⌘0  ⌘9", "Zoom in, zoom out, actual size, fit the canvas"),
            ("Scroll  ⌘ Scroll", "Move around the canvas, zoom"),
            ("⇧↵", "Deploy the pending changes"),
        ]),
        ("Service panel", [
            ("1 – 7  ⌥⌘1 – ⌥⌘9", "Switch sections"),
            ("⌘R  ⌃⌘R", "Redeploy, restart"),
            ("Esc", "Close the panel"),
            ("⌘S", "Deploy a function's code"),
            ("⌘↵", "Run a database query"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Keyboard Shortcuts").font(.title3.weight(.bold)).foregroundStyle(Theme.fg)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(24)
            Rectangle().fill(Theme.border).frame(height: 1)
            ScrollView { list.padding(24) }
        }
        .frame(width: 560, height: 520)
        .background(Theme.bg)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(groups, id: \.0) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.0).font(.footnote.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                    CardList {
                        ForEach(group.1, id: \.0) { keys, what in
                            HStack(spacing: 16) {
                                Text(what).font(.subheadline).foregroundStyle(Theme.fgMuted)
                                Spacer(minLength: 12)
                                Text(keys)
                                    .font(.subheadline.monospaced().weight(.medium))
                                    .foregroundStyle(Theme.fg)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Theme.surface3, in: .rect(cornerRadius: 6))
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                        }
                    }
                }
            }
        }
    }
}
