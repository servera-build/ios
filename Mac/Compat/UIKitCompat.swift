#if os(macOS)
import AppKit
import SwiftUI

// The iPhone app's code builds for the Mac as it is: these are the few UIKit names and iOS-only
// modifiers it uses, said in AppKit's words, or nothing where the Mac has no such thing (a
// keyboard type, a navigation bar's title mode). Kept to what the shared code needs.

typealias UIColor = NSColor
typealias UIFont = NSFont
typealias UIImage = NSImage

/// A colour's provider, which only reads constants it was given.
private struct UncheckedProvider: @unchecked Sendable {
    let make: (MacTraits) -> NSColor
}

/// The appearance a dynamic colour is asked for, as UIKit's trait collection says it.
struct MacTraits {
    enum Style { case light, dark, unspecified }
    let userInterfaceStyle: Style
}

extension NSColor {
    /// UIKit's `UIColor { traits in … }`: a colour that follows the appearance.
    convenience init(dynamicProvider: @escaping (MacTraits) -> NSColor) {
        let provider = UncheckedProvider(make: dynamicProvider)
        self.init(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantDark, .vibrantLight, .accessibilityHighContrastDarkAqua,
                                                   .accessibilityHighContrastAqua]) .map { [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua].contains($0) } ?? false
            return provider.make(MacTraits(userInterfaceStyle: dark ? .dark : .light))
        }
    }

    static var label: NSColor { .labelColor }
    static var secondaryLabel: NSColor { .secondaryLabelColor }
    static var systemBackground: NSColor { .windowBackgroundColor }
}

extension NSImage {
    /// UIKit's `UIImage(contentsOfFile:)` returns nil for a missing file, as NSImage's does.
    convenience init?(systemName: String) {
        self.init(systemSymbolName: systemName, accessibilityDescription: nil)
    }

    /// PNG bytes, as UIKit's `pngData()`.
    func pngData() -> Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// A CGImage, as UIKit's `cgImage`.
    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}

extension SwiftUI.Image {
    init(uiImage: NSImage) { self.init(nsImage: uiImage) }
}

extension SwiftUI.Color {
    init(uiColor: NSColor) { self.init(nsColor: uiColor) }
}

extension SwiftUI.Font {
    init(_ font: NSFont) { self.init(font as CTFont) }
}

/// UIKit's general pasteboard, on the Mac's.
@MainActor
final class UIPasteboard {
    static let general = UIPasteboard()

    var string: String? {
        get { NSPasteboard.general.string(forType: .string) }
        set {
            NSPasteboard.general.clearContents()
            if let newValue { NSPasteboard.general.setString(newValue, forType: .string) }
        }
    }

    var url: URL? {
        get { NSPasteboard.general.readObjects(forClasses: [NSURL.self])?.first as? URL }
        set {
            NSPasteboard.general.clearContents()
            if let newValue { NSPasteboard.general.writeObjects([newValue as NSURL]) }
        }
    }

    var hasStrings: Bool { NSPasteboard.general.string(forType: .string) != nil }
}

/// A text field's keyboard: the Mac has one keyboard, so it says nothing.
enum UIKeyboardType: Sendable {
    case `default`, asciiCapable, numbersAndPunctuation, URL, numberPad, phonePad, namePhonePad, emailAddress,
         decimalPad, twitter, webSearch, asciiCapableNumberPad
}

/// What iOS capitalises in a text field; the Mac capitalises nothing on its own.
struct TextInputAutocapitalization: Sendable {
    static let never = TextInputAutocapitalization()
    static let words = TextInputAutocapitalization()
    static let sentences = TextInputAutocapitalization()
    static let characters = TextInputAutocapitalization()
}

/// A navigation bar's title mode: the Mac's window has a toolbar, not a navigation bar.
enum MacTitleDisplayMode { case automatic, inline, large }

enum MacTextContentType { case URL, emailAddress, password, newPassword, oneTimeCode, username, name, telephoneNumber, organizationName }

extension View {
    func keyboardType(_ type: UIKeyboardType) -> some View { self }
    func textInputAutocapitalization(_ autocapitalization: TextInputAutocapitalization?) -> some View { self }
    func navigationBarTitleDisplayMode(_ mode: MacTitleDisplayMode) -> some View { self }
    func navigationBarBackButtonHidden(_ hidden: Bool = true) -> some View { self }

    /// A cover over the whole window is a sheet on the Mac.
    func fullScreenCover<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                        @ViewBuilder content: @escaping () -> Content) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) { content().frame(minWidth: 720, minHeight: 520) }
    }

    func fullScreenCover<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                            @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        sheet(item: item, onDismiss: onDismiss) { content($0).frame(minWidth: 720, minHeight: 520) }
    }
}


extension ToolbarItemPlacement {
    /// iOS's navigation bar ends: the window toolbar's on the Mac.
    static var topBarTrailing: ToolbarItemPlacement { .primaryAction }
    static var topBarLeading: ToolbarItemPlacement { .navigation }
    static var bottomBar: ToolbarItemPlacement { .automatic }
}

extension ToolbarPlacement {
    static var navigationBar: ToolbarPlacement { .windowToolbar }
    static var tabBar: ToolbarPlacement { .windowToolbar }
}

/// The few calls the shared code makes on the application object.
@MainActor
final class UIApplication {
    static let shared = UIApplication()
    static let openSettingsURLString = "x-apple.systempreferences:"
    static let openNotificationSettingsURLString = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"

    func open(_ url: URL) { NSWorkspace.shared.open(url) }
    func open(_ url: URL, options: [String: Any] = [:], completionHandler: ((Bool) -> Void)? = nil) {
        completionHandler?(NSWorkspace.shared.open(url))
    }
}

extension NSView {
    func setNeedsDisplay() { needsDisplay = true }
    func setNeedsLayout() { needsLayout = true }
    func layoutIfNeeded() { layoutSubtreeIfNeeded() }
}
#endif

#if os(macOS)
enum MacRenderingMode { case automatic, alwaysOriginal, alwaysTemplate }

extension NSImage {
    /// UIKit's template rendering: the Mac says it with `isTemplate`.
    func withRenderingMode(_ mode: MacRenderingMode) -> NSImage {
        let image = copy() as! NSImage
        image.isTemplate = mode == .alwaysTemplate
        return image
    }
}
#endif

#if os(macOS)
/// A search field's place: the Mac's is the window's toolbar.
enum MacDrawerMode { case always, automatic }

extension SearchFieldPlacement {
    static func navigationBarDrawer(displayMode: MacDrawerMode) -> SearchFieldPlacement { .automatic }
}

extension UIApplication {
    /// Asks Apple for this Mac's notification token; MacAppDelegate hands it to PushRegistry.
    func registerForRemoteNotifications() { NSApplication.shared.registerForRemoteNotifications() }
}

enum MacImage {
    /// The image's centre square, drawn at `side` pixels, as PNG (lib/logo.ts).
    static func squarePNG(_ image: NSImage, side: Int) -> Data? {
        let size = image.size
        let shortest = min(size.width, size.height)
        guard shortest > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = NSSize(width: side, height: side)
        let out = CGFloat(side)
        let scale = out / shortest
        let drawn = NSSize(width: size.width * scale, height: size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: (out - drawn.width) / 2, y: (out - drawn.height) / 2, width: drawn.width, height: drawn.height))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// The image's centre square at `side` pixels as JPEG, on white where it was transparent: a
    /// person's picture (ADR 0084). Drawn on a bitmap with alpha, the only kind a graphics context
    /// opens on, and written without it.
    static func squareJPEG(_ image: NSImage, side: Int) -> Data? {
        let size = image.size
        let shortest = min(size.width, size.height)
        guard shortest > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = NSSize(width: side, height: side)
        let out = CGFloat(side)
        let scale = out / shortest
        let drawn = NSSize(width: size.width * scale, height: size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: out, height: out).fill()
        image.draw(in: NSRect(x: (out - drawn.width) / 2, y: (out - drawn.height) / 2, width: drawn.width, height: drawn.height))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }
}
#endif
