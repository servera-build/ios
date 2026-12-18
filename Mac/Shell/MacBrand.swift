import SwiftUI

/// The page column every home page uses (max-w-[1240px], px-4 sm:px-8 lg:px-10): centred, at most
/// 1240 points wide with its padding. On the Mac its left edge also stays clear of the window's buttons, which sit in
/// the top bar where the dashboard has nothing.
struct MacPageColumn: ViewModifier {
    @Environment(\.macLightsEnd) private var lightsEnd
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        let m = MacPageColumn.metrics(width: width, lightsEnd: lightsEnd)
        content
            .frame(width: max(0, m.column), alignment: .leading)
            .padding(.leading, m.left)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }

    static func metrics(width: CGFloat, lightsEnd: CGFloat) -> (left: CGFloat, column: CGFloat) {
        let pad: CGFloat = width < 640 ? 16 : width < 1024 ? 32 : 40
        // max-w-[1240px] holds the padding too (border-box).
        let outer = min(1240, width)
        let right = (width - outer) / 2 + pad
        var left = right
        // The logo sits 6 points left of the column (-ml-1.5); it keeps 12 points from the buttons.
        let clear = lightsEnd > 0 ? lightsEnd + 18 : 0
        if left < clear { left = clear }
        let column = width - left - right
        return (left.rounded(), column.rounded())
    }
}

extension View {
    func macPageColumn() -> some View { modifier(MacPageColumn()) }
}

extension EnvironmentValues {
    /// Where the window's buttons end in the top bar (MacWindowChrome); 0 when they are not there.
    @Entry var macLightsEnd: CGFloat = 0
}

/// The dashboard's logo in the bar: the mark, 24 points, in a 36-point button that leads home.
struct MacLogoButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Mark(motion: .still)
                .foregroundStyle(DS.fg)
                .frame(width: 24, height: 24)
                .frame(width: 36, height: 36)
                .background(hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("All projects")
    }
}

/// The bar's divider between the logo and the scope (h-5 w-px bg-border-strong).
struct MacBarDivider: View {
    var body: some View {
        DS.borderStrong.frame(width: 1, height: 20)
    }
}

/// ProjectLogo.tsx: a project's logo, or the mark as an outline on a quiet square until it has one.
struct MacProjectLogo: View {
    enum Size {
        case xs, sm, md, lg, xl
        var side: CGFloat {
            switch self {
            case .xs: 16
            case .sm: 20
            case .md: 24
            case .lg: 32
            case .xl: 64
            }
        }
        var radius: CGFloat {
            switch self {
            case .xs: DS.Radius.sm
            case .sm, .md: DS.Radius.xs
            case .lg: DS.Radius.control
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

/// A workspace's logo, when it has one.
struct MacWorkspaceLogo: View {
    let address: String?
    let installation: Installation
    var side: CGFloat = 24
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(.rect(cornerRadius: side >= 36 ? DS.Radius.control : DS.Radius.xs, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: side >= 36 ? DS.Radius.control : DS.Radius.xs, style: .continuous)
                        .strokeBorder(DS.border, lineWidth: 1))
            }
        }
        .task(id: address) {
            guard let address, !address.isEmpty else { image = nil; return }
            if let data = try? await installation.client().data(at: address) { image = NSImage(data: data) }
        }
    }
}
