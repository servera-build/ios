import SwiftUI

// Everything that floats over the page, as the dashboard draws it in a portal above the app:
// dialogs over a dimmed, blurred page, menus and popovers beside their trigger, tooltips, toasts.
// A view asks for one with a preference; the host at the window's root (`.dsOverlayHost()`) draws
// it above everything, so nothing is clipped by the view that asked, and the content keeps reading
// the asking view's state as it changes. Mac sheets are never used for these (docs/mac-design.md).

/// What floats, and where.
enum DSOverlayKind {
    /// Centred near the top over the dimmed page (Dialog, ConfirmDialog).
    case dialog(top: CGFloat, dismissable: Bool)
    /// Beside its trigger (Menu, Popover): which side, which edge lines up, how far away.
    case attached(side: DSSide, align: DSAlign, offset: CGFloat, modal: Bool)
    /// Beside its trigger, never taking clicks (Tooltip).
    case tooltip(side: DSSide)
    /// Beside a field that keeps the keyboard, taking clicks but leaving the rest of the window
    /// alone (a combobox's list, such as the variable references).
    case floating(side: DSSide, align: DSAlign, offset: CGFloat)
}

enum DSSide { case top, bottom, leading, trailing }
enum DSAlign { case start, center, end }

struct DSOverlayEntry: Identifiable {
    let id: String
    let kind: DSOverlayKind
    let anchor: Anchor<CGRect>?
    let content: AnyView
    let dismiss: () -> Void
}

/// Whether a dialog is open in a host's content.
struct DSDialogOpenKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct DSOverlayKey: PreferenceKey {
    static var defaultValue: [DSOverlayEntry] { [] }
    static func reduce(value: inout [DSOverlayEntry], nextValue: () -> [DSOverlayEntry]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    /// The root of a window (and of every dialog's layer): draws what its views ask to float.
    func dsOverlayHost() -> some View {
        modifier(DSOverlayHost())
    }

    /// A form or flow as a sheet attached to the window, its content built from the dashboard's
    /// parts (DSDialog): Cancel and the main action at the bottom right, Return and Escape as on a
    /// Mac. `dismissable` false keeps it open while it works.
    func dsDialog<Content: View>(isPresented: Binding<Bool>, dismissable: Bool = true, top: CGFloat = 0.12,
                                 @ViewBuilder content: () -> Content) -> some View {
        let body = content()
        return sheet(isPresented: isPresented) {
            body
                .environment(\.dsDialogClose, dismissable ? { isPresented.wrappedValue = false } : nil)
                .interactiveDismissDisabled(!dismissable)
        }
    }

    /// A sheet for an item while it is set.
    func dsDialog<Item: Identifiable, Content: View>(item: Binding<Item?>, dismissable: Bool = true,
                                                     @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        sheet(item: item) { value in
            content(value)
                .environment(\.dsDialogClose, dismissable ? { item.wrappedValue = nil } : nil)
                .interactiveDismissDisabled(!dismissable)
        }
    }

    /// A small chooser or piece of information in a native popover, on the dashboard's surface.
    func dsPopover<Content: View>(isPresented: Binding<Bool>, side: DSSide = .bottom, align: DSAlign = .start,
                                  width: CGFloat? = 288, @ViewBuilder content: () -> Content) -> some View {
        let body = content()
        let edge: Edge = switch side {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
        return popover(isPresented: isPresented, arrowEdge: edge) {
            VStack(alignment: .leading, spacing: 0) { body }
                .frame(width: width)
                .dsPopoverBackground()
        }
    }
}

extension View {
    /// A popover's ground: the dashboard's material over the page colour (bg-material on a page).
    func dsPopoverBackground() -> some View {
        presentationBackground {
            ZStack {
                DS.bg
                DS.material
            }
        }
    }
}

/// Puts one floating thing in the preference while it is shown.
struct DSPresent: ViewModifier {
    let id: String
    @Binding var isPresented: Bool
    let kind: DSOverlayKind
    let anchored: Bool
    let content: AnyView
    @State private var key = UUID().uuidString

    func body(content base: Content) -> some View {
        Group {
            if anchored {
                base.anchorPreference(key: DSOverlayKey.self, value: .bounds) { anchor in
                    isPresented ? [entry(anchor)] : []
                }
            } else {
                base.transformPreference(DSOverlayKey.self) { value in
                    if isPresented { value.append(entry(nil)) }
                }
                .transformPreference(DSDialogOpenKey.self) { if isPresented { $0 = true } }
            }
        }
    }

    private func entry(_ anchor: Anchor<CGRect>?) -> DSOverlayEntry {
        let binding = $isPresented
        return DSOverlayEntry(id: "\(id)-\(key)", kind: kind, anchor: anchor, content: content,
                              dismiss: { binding.wrappedValue = false })
    }
}

/// Draws the floating things its content asks for, above it.
struct DSOverlayHost: ViewModifier {
    /// A dialog is open: the page behind it blurs (backdrop-blur-[6px]).
    @State private var dimmed = false

    func body(content: Content) -> some View {
        content
            .blur(radius: dimmed ? 6 : 0)
            .animation(.easeOut(duration: DS.Motion.fadeIn), value: dimmed)
            .onPreferenceChange(DSDialogOpenKey.self) { dimmed = $0 }
            .overlayPreferenceValue(DSOverlayKey.self) { entries in
                GeometryReader { proxy in
                    ZStack(alignment: .topLeading) {
                        ForEach(entries) { entry in
                            layer(entry, proxy: proxy)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                }
                // Something floating swallows the preference: an outer host must not draw it again.
            }
            .transformPreference(DSOverlayKey.self) { $0 = [] }
            .transformPreference(DSDialogOpenKey.self) { $0 = false }
    }

    @ViewBuilder
    private func layer(_ entry: DSOverlayEntry, proxy: GeometryProxy) -> some View {
        switch entry.kind {
        case .dialog(let top, let dismissable):
            DSDialogBackdrop(top: top, dismiss: { if dismissable { entry.dismiss() } }) { entry.content }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .dsOverlayHost()
                .transition(.opacity.animation(.easeOut(duration: DS.Motion.fadeIn)))
        case .attached(let side, let align, let offset, let modal):
            ZStack(alignment: .topLeading) {
                // A click anywhere else closes it, as Radix's outside click does.
                Color.black.opacity(0.0001)
                    .onTapGesture { entry.dismiss() }
                    .allowsHitTesting(true)
                    .accessibilityHidden(!modal)
                DSAttached(anchor: entry.anchor.map { proxy[$0] } ?? .zero, side: side, align: align, offset: offset,
                           bounds: CGRect(origin: .zero, size: proxy.size)) {
                    entry.content
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onExitCommand { entry.dismiss() }
            .dsOverlayHost()
        case .tooltip(let side):
            DSAttached(anchor: entry.anchor.map { proxy[$0] } ?? .zero, side: side, align: .center, offset: 6,
                       bounds: CGRect(origin: .zero, size: proxy.size)) {
                entry.content
            }
            .allowsHitTesting(false)
        case .floating(let side, let align, let offset):
            DSAttached(anchor: entry.anchor.map { proxy[$0] } ?? .zero, side: side, align: align, offset: offset,
                       bounds: CGRect(origin: .zero, size: proxy.size)) {
                entry.content
            }
        }
    }
}

/// Places its content beside an anchor rectangle, flipping and sliding to stay inside the window
/// with 8 points to spare (Radix's collisionPadding).
struct DSAttached<Content: View>: View {
    let anchor: CGRect
    let side: DSSide
    let align: DSAlign
    let offset: CGFloat
    let bounds: CGRect
    @ViewBuilder var content: Content
    @State private var size: CGSize = .zero

    var body: some View {
        content
            .fixedSize()
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .offset(x: origin.x, y: origin.y)
            .opacity(size == .zero ? 0 : 1)
    }

    private var origin: CGPoint {
        let pad: CGFloat = 8
        var side = side
        // Flip to the other side when this one has no room and the other has more.
        switch side {
        case .bottom where anchor.maxY + offset + size.height > bounds.maxY - pad && anchor.minY - offset - size.height > pad: side = .top
        case .top where anchor.minY - offset - size.height < pad: side = .bottom
        case .trailing where anchor.maxX + offset + size.width > bounds.maxX - pad: side = .leading
        case .leading where anchor.minX - offset - size.width < pad: side = .trailing
        default: break
        }
        var x: CGFloat, y: CGFloat
        switch side {
        case .bottom, .top:
            y = side == .bottom ? anchor.maxY + offset : anchor.minY - offset - size.height
            switch align {
            case .start: x = anchor.minX
            case .center: x = anchor.midX - size.width / 2
            case .end: x = anchor.maxX - size.width
            }
        case .leading, .trailing:
            x = side == .trailing ? anchor.maxX + offset : anchor.minX - offset - size.width
            switch align {
            case .start: y = anchor.minY
            case .center: y = anchor.midY - size.height / 2
            case .end: y = anchor.maxY - size.height
            }
        }
        x = min(max(x, bounds.minX + pad), bounds.maxX - pad - size.width)
        y = min(max(y, bounds.minY + pad), bounds.maxY - pad - size.height)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }
}

// MARK: - Dialog layer

/// The page behind a dialog: dimmed (--overlay), the dialog near the top, a click on the dim closes.
struct DSDialogBackdrop<Content: View>: View {
    let top: CGFloat
    let dismiss: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                DS.overlay
                    .contentShape(.rect)
                    .onTapGesture { dismiss() }
                content
                    .padding(.top, max(12, proxy.size.height * top))
                    .padding(.horizontal, 16)
            }
        }
    }
}

/// Closes the dialog on Escape, unless it is busy.
struct DSDialogLayer<Content: View>: View {
    let dismissable: Bool
    let close: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        content
            .onExitCommand { if dismissable { close() } }
            .environment(\.dsDialogClose, dismissable ? close : nil)
    }
}

/// A closure never compares equal to another, so it is kept out of @Entry (which warns that its
/// dependents would update every time); a plain key leaves that to the views that read it.
private struct DSDialogCloseKey: EnvironmentKey {
    static var defaultValue: (() -> Void)? { nil }
}

extension EnvironmentValues {
    /// Closes the dialog this view is in; nil outside a dialog or while it is busy.
    var dsDialogClose: (() -> Void)? {
        get { self[DSDialogCloseKey.self] }
        set { self[DSDialogCloseKey.self] = newValue }
    }
}

/// A popover's surface: the menus' material, rounded-card, the float shadow.
struct DSPopoverSurface<Content: View>: View {
    let width: CGFloat?
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(width: width)
            .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
            .dsMaterial(radius: DS.Radius.card)
            .transition(.opacity)
    }
}
