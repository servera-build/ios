import SwiftUI

/// The page column every home page uses (max-w-[1240px] with px-4 sm:px-8 lg:px-10, border-box):
/// centred in the content beside the sidebar, at most 1240 points wide with its padding.
struct MacPageColumn: ViewModifier {
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        let pad: CGFloat = width < 640 ? 16 : width < 1024 ? 32 : 40
        let column = max(0, min(1240, width) - 2 * pad)
        content
            .frame(width: column, alignment: .leading)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }
}

extension View {
    func macPageColumn() -> some View { modifier(MacPageColumn()) }
}

/// ProjectLogo.tsx: a project's logo, or the mark as an outline on a quiet square until it has one.
struct MacProjectLogo: View {
    enum Size {
        /// row: size-7 rounded-control, the global search's projects.
        case xs, sm, md, row, lg, xl
        var side: CGFloat {
            switch self {
            case .xs: 16
            case .sm: 20
            case .md: 24
            case .row: 28
            case .lg: 32
            case .xl: 64
            }
        }
        var radius: CGFloat {
            switch self {
            case .xs: DS.Radius.sm
            case .sm, .md: DS.Radius.xs
            case .row, .lg: DS.Radius.control
            case .xl: DS.Radius.card
            }
        }
    }

    let address: String?
    let installation: Installation
    var size: Size = .md
    @State private var image: NSImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: size.side, height: size.side)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(DS.border, lineWidth: 1))
            } else {
                // The dashboard's avatar for a project without a logo (the sidebar draws its marks bare).
                shape.fill(DS.surface3)
                    .frame(width: size.side, height: size.side)
                    .overlay {
                        MarkOutline()
                            .stroke(DS.fgSubtle, style: StrokeStyle(lineWidth: (size == .xl ? 0.9 : 1.6) * size.side * 0.72 / 26, lineJoin: .round))
                            .frame(width: size.side * 0.72, height: size.side * 0.72)
                    }
            }
        }
        .accessibilityHidden(true)
        .task(id: address) {
            guard let address, !address.isEmpty else { image = nil; return }
            if let data = try? await installation.client().data(at: address) { image = NSImage(data: data) }
        }
    }
}

