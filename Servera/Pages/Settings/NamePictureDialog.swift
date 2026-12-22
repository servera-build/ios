import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The name and the picture of a person or a workspace. Nothing changes before Save.
struct NamePictureDialog: View {
    enum Picture { case kept, gone, new(Data) }

    let title: String
    let savedName: String
    let address: String?
    /// A person is a circle, and has initials without a picture.
    let person: Bool
    let longest: Int
    let save: (_ name: String?, _ picture: Picture) async throws -> Void

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var picture = Picture.kept
    @State private var choosing = false
    @State private var dropping = false
    @State private var failure: Error?

    init(_ title: String, name: String, address: String?, person: Bool = false, longest: Int,
         save: @escaping (_ name: String?, _ picture: Picture) async throws -> Void) {
        self.title = title
        savedName = name
        self.address = address
        self.person = person
        self.longest = longest
        self.save = save
        _name = State(initialValue: name)
    }

    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var stored: String? { if case .kept = picture { address } else { nil } }
    private var chosen: Data? { if case .new(let data) = picture { data } else { nil } }
    private var hasPicture: Bool { stored != nil || chosen != nil }
    private var same: Bool {
        guard typed == savedName else { return false }
        return switch picture { case .kept: true; case .gone: address == nil; case .new: false }
    }

    var body: some View {
        DialogFrame(title) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 20) {
                    Button { choosing = true } label: { drawn.contentShape(.rect) }.buttonStyle(.plain).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        Button(hasPicture ? "Change Picture…" : "Choose Picture…") { choosing = true }.buttonStyle(.pill(.secondary, .small))
                        if hasPicture {
                            Button("Remove") { withAnimation(.surface) { picture = address == nil ? .kept : .gone } }.buttonStyle(.pill(.ghost, .small))
                        }
                    }
                }
                FormField("Name") { Field("Name", text: $name, submit: { Task { await go() } }) }
                    .onChange(of: name) { _, now in if now.count > longest { name = String(now.prefix(longest)) } }
                if let failure { Problem(failure) }
            }
            .imagePicker(isPresented: $choosing) { read($0) }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Save", .primary) { await go() }.disabled(typed.isEmpty || same).keyboardShortcut(.defaultAction)
        }
        #if os(macOS)
        .dropDestination(for: PictureDrop.self) { files, _ in
            guard let file = files.first else { return false }
            read(file.data)
            return true
        } isTargeted: { dropping = $0 }
        #endif
    }

    private var drawn: some View {
        Group {
            if person {
                PersonPicture(name: typed.isEmpty ? savedName : typed, address: stored, chosen: chosen.flatMap(Self.image), size: 80)
            } else if let image = chosen.flatMap(Self.image) {
                image.resizable().scaledToFill().frame(width: 80, height: 80).clipShape(shape)
            } else {
                ProjectLogo(address: stored, installation: session.installation, size: 80).clipShape(shape)
            }
        }
        .overlay { if dropping { shape.stroke(.fg, lineWidth: 2).padding(-4) } }
        .animation(.press, value: dropping)
    }

    private var shape: AnyShape { person ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: Corner.card, style: .continuous)) }

    private static func image(_ data: Data) -> Image? { UIImage(data: data).map(Image.init(uiImage:)) }

    private func read(_ data: Data?) {
        failure = nil
        if let data, let square = SquarePicture.make(data, as: person ? .jpeg : .png) {
            withAnimation(.surface) { picture = .new(square) }
        } else {
            failure = APIError(status: 0, message: "This picture cannot be read. Choose a PNG, JPEG or HEIC.")
        }
    }

    private func go() async {
        guard !typed.isEmpty, !same else { return }
        failure = nil
        do {
            try await save(typed == savedName ? nil : typed, picture)
            dismiss()
        } catch { failure = error }
    }
}

#if os(macOS)
/// A picture let go over the dialog: a file from the Finder, or the picture itself from another app.
private struct PictureDrop: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { PictureDrop(data: $0) }
    }
}
#endif

/// The middle of a picture as a square of 256 pixels: what the installation keeps.
enum SquarePicture {
    static func make(_ data: Data, as type: UTType, side: Int = 256) -> Data? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let out = CGFloat(side)
        // A photograph has no see-through parts: what has some stands on white.
        if type == .jpeg {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: out, height: out))
        }
        let scale = out / CGFloat(min(image.width, image.height))
        let drawn = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (out - drawn.width) / 2, y: (out - drawn.height) / 2, width: drawn.width, height: drawn.height))
        let result = NSMutableData()
        guard let square = context.makeImage(), let to = CGImageDestinationCreateWithData(result, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, square, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(to) ? result as Data : nil
    }
}
