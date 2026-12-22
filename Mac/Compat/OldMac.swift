import AppKit
import SwiftUI

// What the Mac pages from before the new design still use. It goes with the last of them.

/// The panel's close: a bare 24-point × at 1.75 in a 36-point target, muted until hovered.
struct MacPanelClose: View {
    let action: () -> Void
    var takesEscape = true
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            DSIcon(.x, size: 24, stroke: 1.75)
                .foregroundStyle(hovering ? DS.fg : DS.fgMuted)
                .frame(width: 36, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .keyboardShortcut(takesEscape ? .cancelAction : nil)
        .accessibilityLabel("Close (Esc)")
        .dsTooltip("Close (Esc)", side: .bottom)
    }
}

/// A project's commands, which the menus and the command palette ask of the project in front:
/// adding to it (the dashboard's ⌘K), its sections, and the palette itself.
@MainActor
@Observable
final class MacProjectCommands {
    /// What floats over the canvas's left side (the move from Railway's panel): the canvas fits and
    /// centres the project in what is left beside it.
    var canvasLeadingInset: CGFloat = 0
    /// What to add, as the add menu's forms; the menu opens it.
    struct AddRequest: Equatable {
        let kind: Kind
        let nonce = UUID()
    }

    enum Kind: Equatable {
        case repo, image, function, cron, database, template, bucket, compose
        /// A database from the palette's list, at a major version (nil: the newest).
        case databaseTemplate(String, String?)
        /// A template of several services from the palette's list.
        case stack(String)
    }

    var addRequest: AddRequest?
    /// A Compose file to import into the project, open in its sheet ("" opens it empty).
    var composeContent: String?
    /// New Environment ("new") or Sync From… ("sync"), asked of the host.
    var environmentSheet: String?
    var palette = false
    var paletteAddOnly = false
    /// The canvas's services, for the palette's Go to Service.
    var services: [CanvasService] = []
    var open: (UUID) -> Void = { _ in }

    func add(_ kind: Kind) { addRequest = AddRequest(kind: kind) }

    func showPalette(addOnly: Bool) {
        paletteAddOnly = addOnly
        palette = true
    }
}
