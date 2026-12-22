import AppKit
import SwiftUI

/// File › Open Link…: an address of the dashboard, a pairing link or an app link, taken from the
/// clipboard when it holds one.
struct OpenLinkDialog: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var failure: String?

    var body: some View {
        DialogFrame("Open Link") {
            FormField("Address", error: failure) {
                Field("Address", text: $text, prompt: "https://servera.example.com/projects/…", mono: true, wrong: failure != nil, focusesFirst: true, submit: open)
            }
        } footer: {
            Button("Cancel") { dismiss() }.buttonStyle(.pill(.secondary)).keyboardShortcut(.cancelAction)
            Button("Open", action: open).buttonStyle(.pill(.primary)).keyboardShortcut(.defaultAction).disabled(address?.scheme == nil)
        }
        .onAppear {
            let copied = (NSPasteboard.general.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if copied.count < 2000, URL(string: copied)?.scheme != nil { text = copied }
        }
        .onChange(of: text) { failure = nil }
    }

    private var address: URL? { URL(string: text.trimmingCharacters(in: .whitespaces)) }

    private func open() {
        guard let address else { return }
        let links = MacLinks.shared
        if links.handle(address, model: app) {
            dismiss()
        } else {
            failure = links.failure
            links.failure = nil
        }
    }
}
