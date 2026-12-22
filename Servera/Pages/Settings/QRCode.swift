import CoreImage.CIFilterBuiltins
import SwiftUI

/// A QR code on white, drawn here: what is in it never goes to a QR service.
struct QRCode: View {
    let text: String
    var side: CGFloat = 196
    let label: String
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit() } else { Color.white }
        }
        .padding(12)
        .frame(width: side, height: side)
        .background(.white, in: .rect(cornerRadius: Corner.card, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isImage)
        .task(id: text) { image = Self.draw(text) }
    }

    private static func draw(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        // The filter adds a margin of its own; the ground here has one.
        let code = output.cropped(to: output.extent.insetBy(dx: 1, dy: 1)).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        return CIContext().createCGImage(code, from: code.extent)
    }
}
