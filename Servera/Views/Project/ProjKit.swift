import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// The small pieces the project's screens share: tones, the chart series colours, chips, a
// checkbox, a sheet with its one primary action at the bottom, and a field for monospaced input.

/// A state's colour, as the dashboard's tones (lib/status.ts).
enum ProjTone {
    case success, warning, danger, info, neutral

    var color: Color {
        switch self {
        case .success: Theme.success
        case .warning: Theme.warning
        case .danger: Theme.danger
        case .info: ProjPalette.info
        case .neutral: Theme.fgSubtle
        }
    }

    /// The text colour of a line said in this tone: muted unless it warns.
    var text: Color {
        switch self {
        case .warning: Theme.warning
        case .danger: Theme.danger
        case .success: Theme.success
        default: Theme.fgMuted
        }
    }
}

/// The dashboard's colours the shared theme leaves out: every chart series (--series-1…8) and --info.
enum ProjPalette {
    static let info = dynamic(dark: 0xA1A1A6, light: 0x6E6E73)

    private static let series: [Color] = [
        dynamic(dark: 0x338CED, light: 0x257DE0), dynamic(dark: 0xE76624, light: 0xF47230),
        dynamic(dark: 0x00A888, light: 0x00B894), dynamic(dark: 0xD28E05, light: 0xF2A600),
        dynamic(dark: 0xE24D8B, light: 0xEE7FAC), dynamic(dark: 0x0AAC23, light: 0x008A17),
        dynamic(dark: 0x9887EF, light: 0x6A4CE2), dynamic(dark: 0xEB6263, light: 0xEC4647),
    ]

    /// A series colour by its fixed slot: colour follows the item, whatever the chart shows.
    static func series(_ slot: Int) -> Color { series[((slot % 8) + 8) % 8] }

    private static func dynamic(dark: UInt32, light: UInt32) -> Color {
        func color(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return Color(UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
    }
}

extension Binding where Value == Bool {
    /// True while an optional holds something; setting false empties it, as sheets and dialogs need.
    init<T: Sendable>(present item: Binding<T?>) {
        self.init(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

#if os(macOS)
// MARK: - The Mac's look (docs/design.md): forms are the dashboard's dialogs as window sheets.

#endif
