import SwiftUI

// Menus, dialogs, toasts, states and the parts every pane is made of (Pane.tsx), for the Mac.

// MARK: - Menu

/// One line of a menu (Menu.tsx).
enum DSMenuEntry: Identifiable {
    case item(DSMenuItem)
    case label(String)
    case separator(String = UUID().uuidString)

    var id: String {
        switch self {
        case .item(let item): "item-\(item.title)"
        case .label(let title): "label-\(title)"
        case .separator(let key): "sep-\(key)"
        }
    }
}

struct DSMenuItem {
    let title: String
    var icon: DSIcons?
    var hint: String?
    var danger = false
    var disabled = false
    var checked = false
    /// The keys, as the menu shows them (⌘N).
    var shortcut: String?
    let action: () -> Void

    init(_ title: String, icon: DSIcons? = nil, hint: String? = nil, danger: Bool = false, disabled: Bool = false,
         checked: Bool = false, shortcut: String? = nil, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.hint = hint; self.danger = danger; self.disabled = disabled
        self.checked = checked; self.shortcut = shortcut; self.action = action
    }
}

extension View {
    /// The dashboard's dropdown menu beside this view: its material, 28-point items, the hovered or
    /// arrowed one in the accent; ↑ ↓ ⏎ and Escape work as in a menu.
    func dsMenu(isPresented: Binding<Bool>, side: DSSide = .bottom, align: DSAlign = .end, minWidth: CGFloat = 192,
                entries: [DSMenuEntry]) -> some View {
        modifier(DSPresent(id: "menu", isPresented: isPresented,
                           kind: .attached(side: side, align: align, offset: 6, modal: true), anchored: true,
                           content: AnyView(DSMenuList(entries: entries, minWidth: minWidth, close: { isPresented.wrappedValue = false }))))
    }
}

/// A trigger that opens a menu: whatever it shows, pressed while open.
struct DSMenuButton<Label: View>: View {
    var side: DSSide = .bottom
    var align: DSAlign = .end
    var minWidth: CGFloat = 192
    let entries: () -> [DSMenuEntry]
    @ViewBuilder var label: (Bool) -> Label
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: { label(open) }
            .buttonStyle(.plain)
            .dsMenu(isPresented: $open, side: side, align: align, minWidth: minWidth, entries: open ? entries() : [])
    }
}

struct DSMenuList: View {
    let entries: [DSMenuEntry]
    let minWidth: CGFloat
    let close: () -> Void
    @State private var highlighted: Int?
    @FocusState private var focused: Bool

    private var items: [(index: Int, item: DSMenuItem)] {
        entries.enumerated().compactMap { i, e in
            if case .item(let item) = e, !item.disabled { return (i, item) }
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                switch entry {
                case .item(let item):
                    DSMenuRow(item: item, highlighted: highlighted == index)
                        .onHover { inside in
                            if inside && !item.disabled { highlighted = index } else if highlighted == index { highlighted = nil }
                        }
                        .onTapGesture { run(item) }
                case .label(let title):
                    Text(title).ds(DS.Text.micro, .semibold).foregroundStyle(DS.fgSubtle)
                        .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 4)
                case .separator:
                    DS.border.frame(height: 1).padding(.horizontal, 8).padding(.vertical, 4)
                }
            }
        }
        .padding(6)
        .frame(minWidth: minWidth, alignment: .leading)
        .fixedSize()
        .dsMaterial(radius: DS.Radius.card)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.return) {
            if let h = highlighted, case .item(let item) = entries[h] { run(item) }
            return .handled
        }
        .onKeyPress(.escape) { close(); return .handled }
        .transition(.opacity)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func move(_ step: Int) {
        guard !items.isEmpty else { return }
        let positions = items.map(\.index)
        if let h = highlighted, let at = positions.firstIndex(of: h) {
            highlighted = positions[(at + step + positions.count) % positions.count]
        } else {
            highlighted = step > 0 ? positions.first : positions.last
        }
    }

    private func run(_ item: DSMenuItem) {
        guard !item.disabled else { return }
        close()
        // After the menu is gone, as Radix runs onSelect after closing.
        DispatchQueue.main.async { item.action() }
    }
}

private struct DSMenuRow: View {
    let item: DSMenuItem
    let highlighted: Bool

    var body: some View {
        let text: Color = highlighted ? (item.danger ? .white : DS.accentFg) : (item.danger ? DS.danger : DS.fg)
        HStack(alignment: item.hint == nil ? .center : .top, spacing: 8) {
            if let icon = item.icon {
                DSIcon(icon, size: 16)
                    .foregroundStyle(highlighted ? text : item.danger ? DS.danger : DS.fgMuted)
                    .padding(.top, item.hint == nil ? 0 : 1)
            }
            if let hint = item.hint {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title).ds(DS.Text.body, leading: .snug)
                    Text(hint).ds(DS.Text.micro, leading: .snug).foregroundStyle(highlighted ? text : DS.fgSubtle)
                }
            } else {
                Text(item.title).ds(DS.Text.body, leading: .none)
            }
            Spacer(minLength: 12)
            if let shortcut = item.shortcut {
                Text(shortcut).ds(DS.Text.caption, leading: .none).foregroundStyle(highlighted ? text : DS.fgSubtle)
            }
            if item.checked { DSIcon(.check, size: 14) }
        }
        .foregroundStyle(text)
        .padding(.horizontal, 8)
        .padding(.vertical, item.hint == nil ? 0 : 6)
        .frame(minHeight: 28)
        .background(highlighted ? (item.danger ? DS.dangerStrong : DS.accent) : .clear,
                    in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
        .opacity(item.disabled ? 0.5 : 1)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Dialog

/// Lays its one view out at its ideal height, at most `cap`: a scroll view as tall as its content
/// until it would pass the cap, then scrolling, in the first layout already.
struct DSCappedHeight: Layout {
    let cap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let ideal = view.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, cap))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Dialog.tsx's card: a header with the title, a line on what it is for and the close button; the
/// body; an optional footer bar with the actions. Present it with `.dsDialog(isPresented:)`.
struct DSDialog<Content: View, Footer: View>: View {
    let title: String
    var description: String?
    var size: DSDialogSize = .md
    var hideClose = false
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @Environment(\.dsDialogClose) private var close
    /// The body's own height, and the header's and footer's: the body scrolls once the whole would
    /// not fit the window, so a long form keeps its title and its actions in view.
    @State private var chromeHeight: CGFloat = 0

    /// The height of the window the dialog opens over (the sheet's parent, or its own window).
    @State private var windowHeight: CGFloat = 0

    /// The most the dialog may take: that window's content, less a margin above and below. Before
    /// the dialog's own window is known, the window in front is the one it opens over.
    private var room: CGFloat {
        let front = NSApp.keyWindow.map { Self.space(in: $0.sheetParent ?? $0) }
        let window = windowHeight > 0 ? windowHeight : (front ?? (NSScreen.main?.visibleFrame.height ?? 800) * 0.8)
        // A sheet sits in the middle of the window; this much to spare keeps it from pushing the
        // window to make room.
        return max(320, window - 120)
    }

    /// The window's content height, or less when the window runs past the screen's bottom: a sheet
    /// that would pass it makes macOS move the window up.
    static func space(in window: NSWindow) -> CGFloat {
        let content = window.contentLayoutRect.height
        guard let screen = window.screen?.visibleFrame else { return content }
        let top = window.frame.maxY - (window.frame.height - window.contentLayoutRect.maxY)
        return min(content, top - screen.minY)
    }

    /// The body's most: the room less the header and footer, guessed until they are measured.
    private var bodyCap: CGFloat {
        let chrome = chromeHeight > 0 ? chromeHeight : (Footer.self == EmptyView.self ? 72 : 164)
        return max(120, room - chrome)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // As tall as the body from the first frame, up to what the window has room for: a dialog
            // drawn taller first, then shrunk, made the window it opened over jump.
            DSCappedHeight(cap: bodyCap) {
                ScrollView {
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.bottom, Footer.self == EmptyView.self ? 24 : 0)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            footerBar
        }
        .frame(width: size.width)
        .background(DS.surface)
        .background(MacWindowReader { window in
            let height = Self.space(in: window.sheetParent ?? window)
            if abs(height - windowHeight) > 1 { windowHeight = height }
        })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    /// The title, its line, and the close button at the right, as Dialog.tsx has them.
    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).ds(DS.Text.title, .semibold, leading: .snug, tracking: -0.01).foregroundStyle(DS.fg)
                if let description {
                    Text(description).ds(DS.Text.body, leading: .relaxed).foregroundStyle(DS.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if !hideClose {
                DSIconButton(.x, label: "Close", size: .sm, iconSize: 18) {
                    if let close { close() } else { dismiss() }
                }
                .padding(.top, -2)
            }
        }
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 20)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { headerHeight = $0; chromeHeight = headerHeight + footerHeight }
    }

    @State private var headerHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    @Environment(\.dismiss) private var dismiss

    @ViewBuilder
    private var footerBar: some View {
        if Footer.self != EmptyView.self {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                footer
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .background(DS.surface2)
            .dsHairline(.top)
            .padding(.top, 24)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { footerHeight = $0; chromeHeight = headerHeight + footerHeight }
        }
    }
}

extension DSDialog where Footer == EmptyView {
    init(title: String, description: String? = nil, size: DSDialogSize = .md, hideClose: Bool = false,
         @ViewBuilder content: () -> Content) {
        self.init(title: title, description: description, size: size, hideClose: hideClose, content: content, footer: { EmptyView() })
    }
}

enum DSDialogSize {
    case md, lg, xl
    var width: CGFloat {
        switch self {
        case .md: 480
        case .lg: 600
        case .xl: 720
        }
    }
}

/// ConfirmDialog.tsx: what will happen, then Cancel and the action in its colour; with `confirmText`
/// the name must be typed first.
struct DSConfirmDialog<Extra: View>: View {
    let title: String
    var description: String?
    var warning = false
    let confirmLabel: String
    var confirmText: String?
    var danger = false
    var loading = false
    @ViewBuilder var extra: Extra
    let onConfirm: () -> Void
    @State private var typed = ""
    @Environment(\.dsDialogClose) private var close

    private var ok: Bool { confirmText.map { typed == $0 } ?? true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if warning { DSIcon(.triangleExclamationPoint, size: 18).foregroundStyle(DS.danger) }
                        Text(title).ds(DS.Text.title, .semibold, leading: .snug, tracking: -0.01).foregroundStyle(DS.fg)
                    }
                    if let description {
                        Text(description).ds(DS.Text.body, leading: .relaxed).foregroundStyle(DS.fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                extra
                if let confirmText {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Type \(Text(confirmText).font(.system(size: DS.Text.caption, weight: .medium, design: .monospaced)).foregroundStyle(DS.fg)) to confirm")
                            .ds(DS.Text.caption)
                            .foregroundStyle(DS.fgMuted)
                        DSTextField("", text: $typed, onSubmit: { if ok { onConfirm() } })
                    }
                }
            }
            .padding(24)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                DSButton("Cancel", variant: .ghost) { close?() }
                    .keyboardShortcut(.cancelAction)
                DSButton(confirmLabel, variant: danger ? .danger : .primary, loading: loading, action: onConfirm)
                    .disabled(!ok)
                    .keyboardShortcut(confirmText == nil ? .defaultAction : nil)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            .background(DS.surface2)
            .dsHairline(.top)
        }
        .frame(maxWidth: 440)
        .dsFloating(radius: DS.Radius.panel)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

extension DSConfirmDialog where Extra == EmptyView {
    init(title: String, description: String? = nil, warning: Bool = false, confirmLabel: String, confirmText: String? = nil,
         danger: Bool = false, loading: Bool = false, onConfirm: @escaping () -> Void) {
        self.init(title: title, description: description, warning: warning, confirmLabel: confirmLabel, confirmText: confirmText,
                  danger: danger, loading: loading, extra: { EmptyView() }, onConfirm: onConfirm)
    }
}

extension View {
    /// A yes-or-no question before something important: the Mac's alert, with the dashboard's
    /// words, the action destructive where the dashboard's is red. With `confirmText`, the name is
    /// typed into the alert's field first.
    func dsConfirm(isPresented: Binding<Bool>, title: String, description: String? = nil, confirmLabel: String,
                   confirmText: String? = nil, danger: Bool = false, loading: Bool = false,
                   onConfirm: @escaping () -> Void) -> some View {
        modifier(DSConfirmAlert(isPresented: isPresented, title: title, description: description, confirmLabel: confirmLabel,
                                confirmText: confirmText, danger: danger, onConfirm: onConfirm))
    }
}

// MARK: - Toasts

/// Toasts (sonner in the dashboard): bottom right, a surface card, gone after four seconds.
@MainActor
@Observable
final class DSToasts {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        var detail: String?
        var tone: DSTone = .neutral
    }

    private(set) var shown: [Toast] = []

    func show(_ text: String, detail: String? = nil, tone: DSTone = .neutral) {
        let toast = Toast(text: text, detail: detail, tone: tone)
        withAnimation(.dsSoft(DS.Motion.rise)) { shown.append(toast) }
        Task {
            try? await Task.sleep(for: .seconds(4))
            withAnimation(.easeOut(duration: 0.2)) { shown.removeAll { $0.id == toast.id } }
        }
    }
}

struct DSToastStack: View {
    let toasts: DSToasts

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(toasts.shown) { toast in
                DSToastView(toast: toast)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .allowsHitTesting(false)
    }
}

private struct DSToastView: View {
    let toast: DSToasts.Toast

    var body: some View {
                HStack(alignment: .top, spacing: 8) {
                    if toast.tone == .success { DSIcon(.circleCheck, size: 16).foregroundStyle(DS.success) }
                    if toast.tone == .danger { DSIcon(.circleExclamationPoint, size: 16).foregroundStyle(DS.danger) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(toast.text).ds(DS.Text.body, .medium).foregroundStyle(toast.tone == .danger ? DS.danger : DS.fg)
                        if let detail = toast.detail { Text(detail).ds(DS.Text.body).foregroundStyle(DS.fgMuted) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(width: 356, alignment: .leading)
                .background(DS.surface, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
                .dsShadow(DS.shadowLg, radius: DS.Radius.lg)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - States

/// EmptyState: an icon, a title, a line and the action, centred.
struct DSEmptyState<Action: View>: View {
    var icon: DSIcons?
    let title: String
    var description: String?
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: 0) {
            if let icon {
                // The dashboard's EmptyState keeps its icon on a soft square, the one place it does.
                DSIcon(icon, size: 24).foregroundStyle(DS.fgMuted)
                    .frame(width: 48, height: 48)
                    .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                    .padding(.bottom, 16)
            }
            Text(title).ds(DS.Text.title, .semibold).foregroundStyle(DS.fg).multilineTextAlignment(.center)
            if let description {
                Text(description).ds(DS.Text.body, leading: .relaxed).foregroundStyle(DS.fgMuted)
                    .multilineTextAlignment(.center).frame(maxWidth: 384).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if Action.self != EmptyView.self {
                action.padding(.top, 20)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 64)
        .frame(maxWidth: .infinity)
    }
}

extension DSEmptyState where Action == EmptyView {
    init(icon: DSIcons? = nil, title: String, description: String? = nil) {
        self.init(icon: icon, title: title, description: description, action: { EmptyView() })
    }
}

/// ErrorState: the message on danger-soft, and Retry.
struct DSErrorState: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(message).ds(DS.Text.body).foregroundStyle(DS.danger).fixedSize(horizontal: false, vertical: true)
            if let retry {
                Button("Retry", action: retry).buttonStyle(.plain).ds(DS.Text.body, .medium).underline().foregroundStyle(DS.danger)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(DS.dangerSoft, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// ProblemNote: why something did not go through, and what to do.
struct DSProblemNote: View {
    let summary: String
    var fix: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(summary.prefix(1).uppercased() + summary.dropFirst()).ds(DS.Text.body, .medium).foregroundStyle(DS.danger)
            if let fix { Text(fix).ds(DS.Text.body).foregroundStyle(DS.fg) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.dangerSoft, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
    }
}

/// Skeleton: a shimmering block while something loads.
struct DSSkeleton: View {
    var height: CGFloat = 44
    var width: CGFloat?
    var radius: CGFloat = DS.Radius.md
    @State private var bright = false

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(DS.surface3)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .opacity(bright ? 1 : 0.55)
            .animation(.easeInOut(duration: DS.Motion.shimmer / 2).repeatForever(autoreverses: true), value: bright)
            .onAppear { bright = true }
            .accessibilityHidden(true)
    }
}

/// The loader: the Servera mark, its road opening and closing, in the middle of where the content
/// will be. It shows only after a moment, so content that comes quickly never flashes it; the
/// shimmering rows it replaced flashed on every quick load.
struct DSMarkLoader: View {
    var size: CGFloat = 44
    var minHeight: CGFloat = 200
    @State private var shown = false

    var body: some View {
        ZStack {
            if shown {
                Mark(motion: .loop)
                    .foregroundStyle(DS.fgMuted)
                    .frame(width: size, height: size)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: minHeight)
        .task {
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.easeOut(duration: DS.Motion.fadeIn)) { shown = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

/// A list on its way: the mark loader, in the room the rows will take.
struct DSSkeletonRows: View {
    var rows = 4
    var body: some View {
        DSMarkLoader(size: 36, minHeight: CGFloat(max(rows, 2)) * 52)
    }
}

// MARK: - Panes (Pane.tsx)

/// PageHeader: a page's title, a line under it, an action, a hairline.
struct DSPageHeader<Action: View>: View {
    let title: String
    var summary: String?
    var level = 1
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).ds(DS.Text.display, .bold, design: .display, leading: .tight).foregroundStyle(DS.fg)
                    .accessibilityAddTraits(.isHeader)
                if let summary { Text(summary).ds(DS.Text.lead).foregroundStyle(DS.fgMuted) }
            }
            Spacer(minLength: 0)
            if Action.self != EmptyView.self { HStack(spacing: 8) { action } }
        }
        .padding(.bottom, 28)
        .dsHairline(.bottom)
        .padding(.bottom, 32)
    }
}

extension DSPageHeader where Action == EmptyView {
    init(title: String, summary: String? = nil, level: Int = 1) {
        self.init(title: title, summary: summary, level: level, action: { EmptyView() })
    }
}

/// Section: a titled part of a pane: its title (a count, an (i)) over a hairline, an action on the
/// right; then rows divided by hairlines, never a card.
struct DSSection<Content: View, Action: View>: View {
    let title: String
    var count: Int?
    var info: String?
    @ViewBuilder var action: Action
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("\(title)\(Text(count.map { "  \($0)" } ?? "").fontWeight(.regular).foregroundStyle(DS.fgSubtle))")
                    .ds(DS.Text.title, .semibold, design: .display, tracking: -0.01)
                    .foregroundStyle(DS.fg)
                    .monospacedDigit()
                    .accessibilityAddTraits(.isHeader)
                if let info { DSInfoTip(info) }
                Spacer(minLength: 0)
                if Action.self != EmptyView.self { HStack(spacing: 8) { action } }
            }
            // min-h-9 is border-box on the dashboard: 36 including the 12 under it.
            .frame(minHeight: 24)
            .padding(.bottom, 12)
            .dsHairline(.bottom)
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(.top, 12)
        }
    }
}

extension DSSection where Action == EmptyView {
    init(title: String, count: Int? = nil, info: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, count: count, info: info, action: { EmptyView() }, content: content)
    }
}

/// Group: rows divided by hairlines across the pane (the rows bring their own padding). The rows
/// run 12 points past the pane's edge on each side, so their hover reaches the edge.
struct DSGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    row.overlay(alignment: .top) {
                        if index > 0 { DS.border.frame(height: 1) }
                    }
                }
            }
        }
        .padding(.horizontal, -12)
    }
}

/// A row of a list: full width, a soft background on hover (rowClass).
struct DSRow<Content: View>: View {
    var action: (() -> Void)?
    var verticalPadding: CGFloat = 12
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 16) { content }
            .padding(.horizontal, 12)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(action != nil && hovering ? DS.surface2.opacity(0.6) : .clear)
            .contentShape(.rect)
            .onHover { hovering = $0 }
            .onTapGesture { action?() }
            .animation(.dsHover, value: hovering)
            .accessibilityAddTraits(action != nil ? .isButton : [])
    }
}

/// SettingRow: what it is on the left (a title and a line), its control on the right, hairlines
/// between settings.
struct DSSettingRow<Control: View, Lead: View>: View {
    let title: String
    var description: String?
    @ViewBuilder var lead: Lead
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 24) {
            if Lead.self != EmptyView.self { lead }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
                if let description {
                    Text(description).ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if Control.self != EmptyView.self { HStack(spacing: 12) { control }.fixedSize() }
        }
        .padding(.vertical, 24)
    }
}

extension DSSettingRow where Lead == EmptyView {
    init(title: String, description: String? = nil, @ViewBuilder control: () -> Control) {
        self.init(title: title, description: description, lead: { EmptyView() }, control: control)
    }
}

/// Settings divided by hairlines (SettingRow's border-b, none after the last), under an optional
/// heading of their own (SettingGroup).
struct DSSettingGroup<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title).ds(DS.Text.title, .semibold, design: .display, tracking: -0.01).foregroundStyle(DS.fg)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .dsHairline(.bottom)
                    .accessibilityAddTraits(.isHeader)
            }
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    row.overlay(alignment: .bottom) {
                        if index < rows.count - 1 { DS.border.frame(height: 1) }
                    }
                }
            }
        }
    }
}

/// StatusLine: where things stand, as a dot and a sentence, a line of detail, the one action.
struct DSStatusLine<Action: View>: View {
    let tone: DSTone
    let line: String
    var detail: String?
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Circle().fill(tone.solid).frame(width: 10, height: 10)
                    Text(line).ds(DS.Text.title, .semibold, tracking: -0.01).foregroundStyle(DS.fg)
                }
                if let detail { Text(detail).ds(DS.Text.body).foregroundStyle(DS.fgMuted).padding(.leading, 20) }
            }
            Spacer(minLength: 0)
            if Action.self != EmptyView.self { HStack(spacing: 8) { action } }
        }
    }
}

/// Initials on a quiet circle, for a person without a picture.
struct DSInitials: View {
    let name: String
    var size: CGFloat = 36

    var body: some View {
        let parts = name.contains("@") ? [name.trimmingCharacters(in: .whitespaces)]
            : name.split(whereSeparator: { " ._-".contains($0) }).map(String.init)
        let text = ((parts.first?.first.map(String.init) ?? "?") + (parts.count > 1 ? String(parts[1].prefix(1)) : "")).uppercased()
        Text(text)
            .ds(DS.Text.caption, .semibold, leading: .none)
            .foregroundStyle(DS.fgMuted)
            .frame(width: size, height: size)
            .background(DS.surface3, in: .circle)
            .accessibilityHidden(true)
    }
}

/// MoreRow: how many more there are, and the way to see them.
struct DSMoreRow: View {
    let hidden: Int
    @Binding var open: Bool
    var label: String?
    @State private var hovering = false

    var body: some View {
        Button { open.toggle() } label: {
            Text(open ? "Show fewer" : "Show \(hidden) more\(label.map { " \($0)" } ?? "")")
                .ds(DS.Text.caption, .medium)
                .foregroundStyle(hovering ? DS.fg : DS.fgMuted)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(hovering ? DS.surface2.opacity(0.6) : .clear)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Side navigation

/// The settings' side list (SettingsPage.tsx): 32-point items with a 16-point icon at 1.75, the rest
/// muted with a soft hover, the chosen one on a flat surface-2.
struct DSSideNavItem: View {
    let title: String
    let icon: DSIcons
    let selected: Bool
    var tone: Color?
    /// With a tone, whether the title wears it too, or only the icon does.
    var tintsTitle = true
    var trailing: String?
    let action: () -> Void
    @State private var hovering = false

    private var titleTone: Color? { tintsTitle ? tone : nil }

    /// SettingsPage.tsx's items: surface-2 when chosen, surface-2 at 60% on hover; Danger Zone in
    /// danger-soft and the danger colour (80% until chosen or hovered).
    private var fill: Color? {
        if titleTone != nil { return selected ? DS.dangerSoft : hovering ? DS.dangerSoft.opacity(0.6) : nil }
        return selected ? DS.surface2 : hovering ? DS.surface2.opacity(0.6) : nil
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                DSIcon(icon, size: 16, stroke: 1.75)
                    .foregroundStyle(tone.map { selected || hovering ? $0 : $0.opacity(0.8) } ?? (selected ? DS.fg : DS.fgSubtle))
                Text(title).ds(DS.Text.body, selected ? .medium : .regular, leading: .none)
                    .foregroundStyle(titleTone.map { selected || hovering ? $0 : $0.opacity(0.8) } ?? (selected || hovering ? DS.fg : DS.fgMuted))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let trailing {
                    Text(trailing).ds(DS.Text.caption, leading: .none).monospacedDigit().foregroundStyle(DS.fgSubtle)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(fill ?? .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// A group's heading in the side list.
struct DSSideNavHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).ds(DS.Text.micro, .semibold).foregroundStyle(DS.fgSubtle)
            .padding(.horizontal, 10).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct DSConfirmAlert: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let description: String?
    let confirmLabel: String
    let confirmText: String?
    let danger: Bool
    let onConfirm: () -> Void
    @State private var typed = ""

    func body(content: Content) -> some View {
        content.alert(title, isPresented: $isPresented) {
            if let confirmText {
                TextField(confirmText, text: $typed)
            }
            Button("Cancel", role: .cancel) { typed = "" }
            Button(confirmLabel, role: danger ? .destructive : nil) {
                guard confirmText.map({ typed == $0 }) ?? true else { return }
                typed = ""
                onConfirm()
            }
            .disabled(confirmText.map { typed != $0 } ?? false)
        } message: {
            Text([description, confirmText.map { "Type \($0) to confirm." }].compactMap { $0 }.joined(separator: "\n\n"))
        }
    }
}
