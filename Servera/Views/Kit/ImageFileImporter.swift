#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// The Mac's open panel for one image file. A logo comes from Downloads, the Desktop or a
    /// project's folder, not from the photo library, which is what PhotosPicker opens on the Mac.
    func imageFileImporter(isPresented: Binding<Bool>, onPick: @escaping (Data?) -> Void) -> some View {
        fileImporter(isPresented: isPresented, allowedContentTypes: [.png, .jpeg, .webP, .heic, .tiff, .image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            onPick(try? Data(contentsOf: url))
        }
    }
}
#endif
