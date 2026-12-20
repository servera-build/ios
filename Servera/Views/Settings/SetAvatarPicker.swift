import SwiftUI

/// The account's picture (ADR 0084): a tap picks an image (a file on the Mac; the photo library or
/// Files on a phone), cropped to a square from its centre and sent as a 256-pixel JPEG; Change on
/// the picture, Remove under it. Without one, the initials.
struct SetAvatarPicker: View {
    @Environment(Session.self) private var session
    let name: String
    var size: CGFloat = 48
    @State private var choosing = false
    @State private var uploading = false
    @State private var removing = false
    @State private var hovering = false
    @State private var toast: Toast?

    private var avatar: String? { session.user?.avatar }

    var body: some View {
        VStack(spacing: 4) {
            Button { choosing = true } label: {
                ZStack {
                    SetInitials(name: name, size: size, avatar: avatar)
                    // Change on hover (the Mac), as the dashboard's; a phone shows it always faintly.
                    Circle().fill(.black.opacity(hovering ? 0.55 : 0))
                    if hovering {
                        Text(avatar == nil ? "Add" : "Change")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    if uploading {
                        Circle().fill(Theme.surface.opacity(0.8))
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: size, height: size)
                .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .imagePicker(isPresented: $choosing) { data in Task { await upload(data) } }
            .onHover { hovering = $0 }
            .accessibilityLabel(avatar == nil ? "Upload a picture" : "Change your picture")
            if avatar != nil {
                Button("Remove") { Task { await remove() } }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.fgSubtle)
                    .disabled(removing)
            }
        }
        .toast($toast)
    }

    private func upload(_ data: Data?) async {
        uploading = true
        defer { uploading = false }
        guard let data, let source = UIImage(data: data), let jpeg = Self.square(source) else {
            toast = Toast(text: "This image cannot be read. Choose a PNG, JPEG or HEIC photo.", failed: true)
            return
        }
        do {
            try await session.client.upload("PUT", "/me/avatar", data: jpeg, type: "image/jpeg")
            await session.load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func remove() async {
        removing = true
        defer { removing = false }
        do {
            try await session.client.delete("/me/avatar")
            await session.load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    /// The picture's centre as a 256-pixel square JPEG (a photograph stays far under 256 KiB).
    #if os(iOS)
    static func square(_ image: UIImage) -> Data? {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format)
        let scale = 256 / side
        let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return renderer.jpegData(withCompressionQuality: 0.9) { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            image.draw(in: CGRect(x: (256 - drawn.width) / 2, y: (256 - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
    }
    #else
    static func square(_ image: NSImage) -> Data? { MacImage.squareJPEG(image, side: 256) }
    #endif
}
