import SwiftUI

// What pages are built from (docs/design.md, "Pages"): a page is groups, a group is one grey pane of
// rows, a row is one line. Nothing else has a box.

extension Tone {
    /// The colour of a word that says it.
    var ink: Ink {
        switch self {
        case .success: .success
        case .warning: .warning
        case .danger: .danger
        case .neutral: .fgMuted
        case .change: .change
        }
    }

    var dot: Ink { self == .neutral ? .fgSubtle : ink }
}

/// The small dot that says how something is; it breathes while work is under way. Give it a label
/// where no word beside it says the same.
struct Dot: View {
    let tone: Tone
    var busy = false
    var size: CGFloat = 8
    var label: String?
    @Environment(\.isAway) private var away
    /// What waits for a deploy waits all the same.
    private var unsure: Bool { away && tone != .change }

    init(_ tone: Tone, busy: Bool = false, size: CGFloat = 8, label: String? = nil) {
        self.tone = tone
        self.busy = busy
        self.size = size
        self.label = label
    }

    var body: some View {
        Circle()
            .fill((unsure ? .neutral : tone).dot)
            .frame(width: size, height: size)
            .modifier(Breathing(on: busy && !unsure))
            .accessibilityHidden(label == nil)
            .accessibilityLabel(label ?? "")
    }
}

/// The slow pulse of something under way.
struct Breathing: ViewModifier {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        if on, !still {
            content.phaseAnimator([false, true]) { view, dim in
                view.opacity(dim ? 0.35 : 1).scaleEffect(dim ? 0.8 : 1)
            } animation: { _ in .easeInOut(duration: 0.7) }
        } else {
            content
        }
    }
}

/// The line between two rows.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(.border).frame(height: 1)
    }
}

/// Groups below each other, with the space that tells them apart.
struct Groups<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 40) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One pane of rows, a hairline between them. A title only where a page has two groups to tell
/// apart; an action beside it belongs to the whole group.
struct Pane<Content: View, Action: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    @ViewBuilder var action: Action

    init(_ title: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder action: () -> Action) {
        self.title = title
        self.content = content()
        self.action = action()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if title != nil || Action.self != EmptyView.self {
                PaneHead {
                    Text(title ?? "").type(.subtitle, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader).accessibilityHidden(title == nil)
                    HStack(spacing: 12) { action }
                }
                .frame(minHeight: Size.smallButton)
                .padding(.horizontal, 4)
            }
            Group(subviews: content) { rows in
                if !rows.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            if row.id != rows.first?.id { Hairline() }
                            row
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .onPane()
                }
            }
        }
    }
}

/// A group's title, and at the end of its line what can be done with it: under the title where the two do not
/// fit beside each other, so that a long name on a button never breaks it.
private struct PaneHead: Layout {
    private static let gap: CGFloat = 12, under: CGFloat = 8

    private func beside(_ title: LayoutSubview, _ action: LayoutSubview, _ room: CGFloat) -> Bool {
        let end = action.sizeThatFits(.unspecified).width
        return end == 0 || title.sizeThatFits(.unspecified).width + Self.gap + end <= room
    }

    /// How wide the title may be beside the action.
    private func left(_ action: LayoutSubview, of room: CGFloat) -> CGFloat {
        let end = action.sizeThatFits(.unspecified).width
        return end == 0 ? room : max(0, room - end - Self.gap)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let title = subviews[0], action = subviews[1]
        guard let room = proposal.width, room.isFinite else {
            let (a, b) = (title.sizeThatFits(.unspecified), action.sizeThatFits(.unspecified))
            return CGSize(width: a.width + (b.width > 0 ? Self.gap + b.width : 0), height: max(a.height, b.height))
        }
        if beside(title, action, room) {
            return CGSize(width: room, height: max(title.sizeThatFits(.init(width: left(action, of: room), height: nil)).height, action.sizeThatFits(.unspecified).height))
        }
        let all = ProposedViewSize(width: room, height: nil)
        return CGSize(width: room, height: title.sizeThatFits(all).height + Self.under + action.sizeThatFits(all).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let title = subviews[0], action = subviews[1]
        if beside(title, action, bounds.width) {
            title.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .init(width: left(action, of: bounds.width), height: nil))
            action.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
        } else {
            let all = ProposedViewSize(width: bounds.width, height: nil)
            title.place(at: bounds.origin, proposal: all)
            action.place(at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading, proposal: all)
        }
    }
}

extension Pane where Action == EmptyView {
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, content: content, action: { EmptyView() })
    }
}

/// One line of a pane: what it is, and at its end its value, its control or its menu. A second line
/// is for a problem, or for what tells two rows apart, never for an explanation. With `action` the
/// whole row leads somewhere, and a chevron says so.
struct Row<Trail: View, Lead: View>: View {
    let title: String
    var note: String?
    var tone: Tone?
    var value: String?
    var chevron = true
    /// A field at its end goes under the title where there is no room for both.
    var stacks = false
    /// It is read to its end, as what is wrong is: on a phone its button goes under the words, in line with those after its dot.
    var whole = false
    var action: (() -> Void)?
    /// The colour of its value, where that says how something is.
    private var valueTone: Tone?
    /// The language its value is written in, where that is code.
    private var lang: Syntax.Lang?
    /// It is an extension whose code Servera has not read.
    private var isUnreviewed = false
    let trail: Trail
    let lead: Lead
    @Environment(\.isWide) private var wide
    /// Very large type has no room for a value beside its title: it stands under it.
    @Environment(\.dynamicTypeSize) private var size

    init(_ title: String, lead: Lead, note: String? = nil, tone: Tone? = nil, value: String? = nil, chevron: Bool = true, stacks: Bool = false,
         whole: Bool = false, action: (() -> Void)? = nil, @ViewBuilder trail: () -> Trail) {
        self.title = title
        self.note = note
        self.tone = tone
        self.value = value
        self.chevron = chevron
        self.stacks = stacks
        self.whole = whole
        self.action = action
        self.trail = trail()
        self.lead = lead
    }

    var body: some View {
        if let action {
            HStack(spacing: 0) {
                Button(action: action) {
                    line { if chevron, Trail.self == EmptyView.self { Chevron() } }
                        .contentShape(.rect)
                }
                .buttonStyle(RowPressStyle())
                if Trail.self != EmptyView.self {
                    trail.padding(.trailing, 20)
                }
            }
        } else if stacks, !wide {
            VStack(alignment: .leading, spacing: 10) {
                line { EmptyView() }.padding(.bottom, -20).frame(minHeight: 0)
                trail.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
            }
            .padding(.bottom, 14)
            .padding(.top, 4)
        } else if whole, !wide, Trail.self != EmptyView.self {
            VStack(alignment: .leading, spacing: 0) {
                line { EmptyView() }
                Group(subviews: trail) { buttons in
                    if !buttons.isEmpty {
                        HStack(spacing: 8) { buttons }.padding(.leading, Lead.self == EmptyView.self ? 20 : 44).padding(.trailing, 20).padding(.bottom, 14)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if size.isAccessibilitySize, Trail.self != EmptyView.self {
            // Beside what is at its end the words keep a readable width, or it goes under them.
            ViewThatFits(in: .horizontal) {
                line(words: 190) { trail }
                VStack(alignment: .leading, spacing: 0) {
                    line { EmptyView() }
                    trail.padding(.horizontal, 20).padding(.bottom, 14)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            line { trail }
        }
    }

    /// On a phone a note takes the width of title and value, not what the value leaves of it.
    private var noteUnderBoth: Bool { !wide && note != nil && value != nil && !valueUnder }
    /// Very large type, and words that are read to their end on a phone, leave a value no room beside them.
    private var valueUnder: Bool { size.isAccessibilitySize || whole && !wide }

    private var isWhole: Bool { whole || tone == .danger || tone == .warning }

    @ViewBuilder
    private var worth: some View {
        if let value, !valueUnder {
            CodeText(value, lang ?? .text, flat: true).type(lang == nil ? .body : .caption, mono: lang != nil).foregroundStyle(valueTone?.ink ?? .fgMuted).monospacedDigit().lineLimit(1).truncationMode(.middle)
        }
    }

    private func line(words: CGFloat? = nil, @ViewBuilder end: () -> some View) -> some View {
        HStack(spacing: 16) {
            if Lead.self != EmptyView.self { lead }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(whole ? title.breaking(at: size) : title).type(.body, .medium).foregroundStyle(.fg).lineLimit(isWhole ? nil : size.isAccessibilitySize ? 4 : isUnreviewed ? 4 : note == nil && wide ? 1 : 2).truncationMode(.tail)
                        .unhyphenated(whole && !title.contains(" "))
                        .fixedSize(horizontal: false, vertical: isWhole)
                    if isUnreviewed { StandingMark(reviewed: false, size: 16, says: true).padding(.leading, -10) }
                    if noteUnderBoth {
                        Spacer(minLength: 0).layoutPriority(-1)
                        worth
                    }
                }
                if let value, valueUnder {
                    CodeText(whole && lang == nil ? value.breaking(at: size) : value, lang ?? .text, breaks: whole && lang != nil, flat: !whole).type(size.isAccessibilitySize ? .body : .caption, mono: lang != nil).foregroundStyle(valueTone?.ink ?? .fgMuted).monospacedDigit()
                        .lineLimit(whole ? nil : 3).fixedSize(horizontal: false, vertical: whole)
                }
                if let note {
                    Text(note).type(.caption).foregroundStyle(tone?.ink ?? .fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(minWidth: words, idealWidth: words, alignment: .leading)
            if !noteUnderBoth {
                Spacer(minLength: 0).layoutPriority(-1)
                worth
            }
            end()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
        // As high as its words also where a dialog first offers it less.
        .fixedSize(horizontal: false, vertical: isWhole)
        .accessibilityElement(children: .combine)
    }
}

extension Row {
    /// Its value says how something is: "Backing up…" in amber.
    func valued(_ tone: Tone?) -> Self {
        var row = self
        row.valueTone = tone
        return row
    }

    /// Its value is code: a command, in its letters and colours. None leaves it as it is.
    func code(_ lang: Syntax.Lang?) -> Self {
        var row = self
        row.lang = lang
        return row
    }

    /// The amber sign after its name.
    func unreviewed(_ is: Bool) -> Self {
        var row = self
        row.isUnreviewed = `is`
        return row
    }
}

extension Row where Lead == EmptyView {
    init(_ title: String, note: String? = nil, tone: Tone? = nil, value: String? = nil, chevron: Bool = true, stacks: Bool = false,
         whole: Bool = false, action: (() -> Void)? = nil, @ViewBuilder trail: () -> Trail) {
        self.init(title, lead: EmptyView(), note: note, tone: tone, value: value, chevron: chevron, stacks: stacks, whole: whole, action: action, trail: trail)
    }
}
extension Row where Trail == EmptyView {
    init(_ title: String, lead: Lead, note: String? = nil, tone: Tone? = nil, value: String? = nil, chevron: Bool = true, whole: Bool = false, action: (() -> Void)? = nil) {
        self.init(title, lead: lead, note: note, tone: tone, value: value, chevron: chevron, whole: whole, action: action, trail: { EmptyView() })
    }
}
extension Row where Trail == EmptyView, Lead == EmptyView {
    init(_ title: String, note: String? = nil, tone: Tone? = nil, value: String? = nil, chevron: Bool = true, action: (() -> Void)? = nil) {
        self.init(title, lead: EmptyView(), note: note, tone: tone, value: value, chevron: chevron, action: action, trail: { EmptyView() })
    }
}

/// Says that pressing a row leads somewhere.
struct Chevron: View {
    var body: some View {
        Icon(.chevronRight, size: 16).foregroundStyle(.fgSubtle).padding(.trailing, -4)
    }
}

/// Everything else that can be done with a row, behind ⋯.
struct RowMenu<Content: View>: View {
    var label = "More"
    @ViewBuilder var content: Content

    init(_ label: String = "More", @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        Menu { content } label: {
            Icon(.ellipsis).foregroundStyle(.fgMuted).frame(width: Size.target, height: Size.target).contentShape(.circle)
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        // The Mac's own switches draw nothing in a menu: what can be chosen there is the menu's.
        .toggleStyle(.automatic)
        .buttonStyle(QuietRound())
        .fixedSize()
        .padding(.trailing, -10)
        // As large as a finger, in a row no taller for it.
        .padding(.vertical, -6)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// A row that does something to the list it ends: "Add Variable", "Show 9 More". At its `end` is what
/// can be done with the whole list.
struct ActionRow<End: View>: View {
    let title: String
    var icon: Icons?
    var danger = false
    /// How wide the marks of the rows over it are, so that its words stand under their names.
    var mark: CGFloat = 20
    let action: () -> Void
    @ViewBuilder var end: End

    init(_ title: String, icon: Icons? = nil, danger: Bool = false, mark: CGFloat = 20, action: @escaping () -> Void, @ViewBuilder end: () -> End) {
        self.title = title
        self.icon = icon
        self.danger = danger
        self.mark = mark
        self.action = action
        self.end = end()
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 16) {
                    if let icon { Icon(icon).frame(width: mark) }
                    Text(title).type(.body, .medium)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(danger ? .danger : .fgMuted)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(minHeight: Size.row)
                .contentShape(.rect)
            }
            .buttonStyle(RowPressStyle())
            if End.self != EmptyView.self { end.padding(.trailing, 20) }
        }
    }
}

extension ActionRow where End == EmptyView {
    init(_ title: String, icon: Icons? = nil, danger: Bool = false, mark: CGFloat = 20, action: @escaping () -> Void) {
        self.init(title, icon: icon, danger: danger, mark: mark, action: action) { EmptyView() }
    }
}

/// A pane with nothing in it yet: one line, and the first thing to do.
struct EmptyRow<Action: View>: View {
    let text: String
    /// What the first thing to do brings, where its name does not say it.
    var note: String?
    @ViewBuilder var action: Action

    init(_ text: String, note: String? = nil, @ViewBuilder action: () -> Action) {
        self.text = text
        self.note = note
        self.action = action()
    }

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text).type(.body)
                if let note { Text(note).type(.caption).fixedSize(horizontal: false, vertical: true) }
            }
            .foregroundStyle(.fgMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
    }
}

extension EmptyRow where Action == EmptyView {
    init(_ text: String) { self.init(text) { EmptyView() } }
}

/// A row that is pressed: a step lighter under the pointer, a step more under the finger.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { RowPress(configuration: configuration) }

    private struct RowPress: View {
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .opacity(enabled ? 1 : 0.5)
                .background { if hovered || configuration.isPressed { Rectangle().fill(.surface2).opacity(configuration.isPressed ? 1 : 0.7) } }
                .animation(.press, value: hovered)
                .onHover { hovered = $0 && enabled }
        }
    }
}
