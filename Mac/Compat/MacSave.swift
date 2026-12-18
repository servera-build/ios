#if os(macOS)
import AppKit
import UniformTypeIdentifiers

/// Saves text to a file the person picks: the Mac's Download, where the iPhone shares.
@MainActor
enum MacSave {
    static func text(_ text: String, name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: (name as NSString).pathExtension) ?? .plainText]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let write: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                MacAlert.show("Not saved", error.localizedDescription)
            }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: write) } else { write(panel.runModal()) }
    }
}
#endif
