import SwiftUI

/// A template's mark (ADR 0040), as the dashboard's StackMark draws it: one colour (the template's,
/// or the text colour) on the mark's shape, or a full-colour logo lifted on the dark appearance. The
/// marks are bundled (scripts/sync-template-marks.py); one the app does not have yet is the generic
/// stack mark.
struct TemplateMark: View {
    let icon: String?
    var size: CGFloat = 26
    @Environment(\.colorScheme) private var scheme
    @Environment(RemoteMarks.self) private var remote: RemoteMarks?

    static func has(_ icon: String?) -> Bool { icon.map { TemplateMarks.all[$0] != nil } ?? false }

    var body: some View {
        if let icon, let mark = TemplateMarks.all[icon] {
            if mark.full {
                Image("mark-\(icon)")
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .modifier(LogoLift(on: scheme == .dark))
            } else {
                Image("mark-\(icon)")
                    .resizable()
                    .renderingMode(.template)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .foregroundStyle(mark.color.flatMap(Color.init(hex:)) ?? Theme.fg)
            }
        } else if let icon, let remote, let mark = remote.mark(icon), let image = remote.image(icon) {
            // A template newer than the app: its mark from the installation.
            if mark.full {
                Image(uiImage: image).resizable().scaledToFit().frame(width: size, height: size)
                    .modifier(LogoLift(on: scheme == .dark))
            } else {
                Image(uiImage: image.withRenderingMode(.alwaysTemplate))
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .foregroundStyle(mark.color.flatMap(Color.init(hex:)) ?? Theme.fg)
            }
        } else {
            DSIcon(.layers, size: size * 0.75, stroke: 1.75)
                .foregroundStyle(Theme.fgMuted)
                .frame(width: size, height: size)
        }
    }
}

/// A full-colour logo lifted on the dark appearance, as the dashboard's .logo-lift (brightness 2.4,
/// a little more saturation): logos drawn in dark ink would otherwise disappear.
private struct LogoLift: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.brightness(on ? 0.28 : 0).saturation(on ? 1.1 : 1)
    }
}

private extension Color {
    /// A colour from "#rrggbb", as the catalog gives a template's mark.
    init?(hex text: String) {
        guard text.hasPrefix("#"), text.count == 7, let value = UInt32(text.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
