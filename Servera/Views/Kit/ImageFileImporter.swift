import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The image types a logo or a picture may come in.
private let pickableImages: [UTType] = [.png, .jpeg, .webP, .heic, .tiff, .image]

extension View {
    /// Picks one image wherever the person keeps it. On the Mac, the open panel: a logo or a picture
    /// comes from Downloads, the Desktop or a project's folder, not only from the photo library,
    /// which is all PhotosPicker opens there. On a phone, the photo library or Files, asked first.
    func imagePicker(isPresented: Binding<Bool>, onPick: @escaping (Data?) -> Void) -> some View {
        modifier(ImagePickerModifier(isPresented: isPresented, onPick: onPick))
    }
}

private struct ImagePickerModifier: ViewModifier {
    @Binding var isPresented: Bool
    let onPick: (Data?) -> Void
    @State private var photos = false
    @State private var files = false
    @State private var item: PhotosPickerItem?

    func body(content: Content) -> some View {
        #if os(macOS)
        content.fileImporter(isPresented: $isPresented, allowedContentTypes: pickableImages) { result in
            read(result)
        }
        #else
        content
            .confirmationDialog("Choose a picture", isPresented: $isPresented, titleVisibility: .hidden) {
                Button("Photo Library") { photos = true }
                Button("Files") { files = true }
            }
            .photosPicker(isPresented: $photos, selection: $item, matching: .images)
            .onChange(of: item) {
                guard let item else { return }
                self.item = nil
                Task { onPick(try? await item.loadTransferable(type: Data.self)) }
            }
            .fileImporter(isPresented: $files, allowedContentTypes: pickableImages) { result in
                read(result)
            }
        #endif
    }

    private func read(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        onPick(try? Data(contentsOf: url))
    }
}
