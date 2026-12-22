import SwiftUI

/// Restore, for a database that can go back to any second: a moment is chosen, by its time or by what
/// happened around it, and becomes a new database. The moment of a backup can also go over this one.
struct MomentDialog: View {
    let subject: BackupSubject
    let reach: BackupReach
    let list: [KeptBackup]
    let keeper: BackupKeeper
    let beside: (Date) -> Void
    let over: (KeptBackup) -> Void
    /// Over the database itself, where the moment is one of a backup.
    @State private var replaces = false
    /// Read again every few seconds: what is said beside it stays true while the dialog is open.
    @State private var now = Date.now
    @State private var opened: MomentSpan
    @State private var chosen: Date?
    /// What stands in the field while it is written, and is not a moment's own time yet.
    @State private var typed: String?
    /// Restore was pressed with a time that is none: its field gets the keyboard.
    @State private var asked = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide
    @ScaledMetric(relativeTo: .body) private var field: CGFloat = 128

    /// `first` is the backup that was picked in the list.
    init(subject: BackupSubject, reach: BackupReach, list: [KeptBackup], first: KeptBackup?, keeper: BackupKeeper, beside: @escaping (Date) -> Void, over: @escaping (KeptBackup) -> Void) {
        self.subject = subject
        self.reach = reach
        self.list = list
        self.keeper = keeper
        self.beside = beside
        self.over = over
        _chosen = State(initialValue: first?.moment)
        _opened = State(initialValue: MomentSpan(from: reach.from ?? .now, to: reach.to ?? .now))
    }

    var body: some View {
        let span = MomentSpan(from: reach.from ?? opened.from, to: reach.to ?? now)
        let around = (keeper.deployed ?? DeployedAround()).happenings(list, in: span)
        // Until one is chosen, it is the one before the last change, as soon as that is known.
        let moment = chosen ?? around.firstMoment(in: opened)
        let timeline = MomentTimeline(around, in: span, since: keeper.deployed?.since, now: now, ends: reach.to != nil)
        let wrong = wrong(moment, span)
        let name = subject.name, backup = subject.running ? list.at(moment) : nil, replaces = replaces && backup != nil

        DialogFrame("Restore \(name)") {
            VStack(alignment: .leading, spacing: 12) {
                let layout = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                layout {
                    HStack(spacing: 8) {
                        MomentField(text: typed ?? Format.time(moment), wrong: wrong != nil, asked: asked) { text in
                            guard text != Format.time(moment) else { return }
                            typed = text
                            if let t = Clocks.moment(on: moment, text) { chosen = t }
                        } step: { unit, by in
                            if let next = Calendar.current.date(byAdding: unit, value: by, to: moment) { choose(next, span) }
                        } left: { if wrong == nil { typed = nil } }
                        .frame(width: wide ? 112 : min(field, 200))
                        PickerButton("Day", selection: Binding(get: { Calendar.current.startOfDay(for: moment) }, set: { day in
                            choose(Clocks.moment(on: day, Format.time(moment)) ?? moment, span)
                        }), options: span.days.map { ($0, Format.dayLabel($0.addingTimeInterval(43200), now: now)) }, asField: true)
                        .frame(width: wide ? 148 : nil)
                    }
                    Text(wrong ?? Format.ago(moment, now: now)).type(.body).foregroundStyle(wrong == nil ? .fgMuted : .danger).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                Group {
                    if keeper.deployed == nil { MomentWaiting() } else {
                        MomentRail(timeline: timeline, moment: moment, span: span) { choose($0, span) }
                    }
                }
                .frame(height: MomentRail.height)
                // The rail measures in lines of one height: text grows as far as those have room.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.horizontal, -24)
                VStack(spacing: 8) {
                    Choice("Into a new database", text: "\(name) itself is not changed.", on: !replaces) { self.replaces = false }
                    Choice("Over \(name)", text: !subject.running ? "Only while it runs." : backup == nil ? "Only from a backup." : subject.outlives, on: replaces) { self.replaces = true }
                        .disabled(backup == nil)
                        .opacity(backup == nil ? 0.5 : 1)
                }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Restore", replaces ? .danger : .primary) {
                guard wrong == nil else { return asked += 1 }
                guard await confirmsRestore(name) else { return }
                dismiss()
                if replaces, let backup { over(backup) } else { beside(moment) }
            }
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("restore-moment")
        }
        .task { if keeper.deployed == nil { await keeper.loadDeployed() } }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                now = .now
            }
        }
    }

    private func choose(_ moment: Date, _ span: MomentSpan) {
        typed = nil
        chosen = span.clamp(moment)
    }

    private func wrong(_ moment: Date, _ span: MomentSpan) -> String? {
        if let typed, Clocks.parse(typed) == nil { return "Write a time like 14:02 or 14:02:11" }
        if moment < span.from { return "The first moment is \(BackupTime.inSentence(span.from, now: now, seconds: true))" }
        if moment > span.to { return reach.to == nil ? "This is still to come" : "The last moment is \(BackupTime.inSentence(span.to, now: now, seconds: true))" }
        return nil
    }
}

/// The time, to the second. An arrow key changes the part of it the caret stands in.
private struct MomentField: View {
    let text: String
    let wrong: Bool
    let asked: Int
    let write: (String) -> Void
    let step: (Calendar.Component, Int) -> Void
    let left: () -> Void
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Time", text: Binding(get: { text }, set: write), selection: $selection)
            .textFieldStyle(.plain)
            .type(.body)
            .monospacedDigit()
            .foregroundStyle(.fg)
            .focused($focused)
            #if os(iOS)
            .keyboardType(.numbersAndPunctuation)
            #endif
            .autocorrectionDisabled()
            .padding(.horizontal, 14)
            .frame(height: Size.field)
            .contentShape(.rect)
            .onTapGesture { focused = true }
            .modifier(FieldGround(focused: focused, wrong: wrong))
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                let at = caret, start = at <= 2 ? 0 : at <= 5 ? 3 : 6
                step(at <= 2 ? .hour : at <= 5 ? .minute : .second, press.key == .upArrow ? 1 : -1)
                Task { mark(start) }
                return .handled
            }
            .onChange(of: focused) { if !focused { left() } }
            .onChange(of: asked) { focused = true }
            .accessibilityIdentifier("moment-time")
    }

    private var caret: Int {
        guard case .selection(let range)? = selection?.indices else { return 0 }
        return text.distance(from: text.startIndex, to: min(range.lowerBound, text.endIndex))
    }

    /// The part that was changed stays marked.
    private func mark(_ start: Int) {
        guard text.count >= start + 2 else { return }
        let from = text.index(text.startIndex, offsetBy: start)
        selection = TextSelection(range: from..<text.index(from, offsetBy: 2))
    }
}

/// What happened to the database, newest first, parted at the chosen moment. What stands above it came
/// later, and is not in what is restored. The moment itself can be taken and moved through the lines.
private struct MomentRail: View {
    let timeline: MomentTimeline
    let moment: Date
    let span: MomentSpan
    let choose: (Date) -> Void
    @State private var position = ScrollPosition()
    @State private var offset: CGFloat = 0
    @State private var settled = false
    /// Where the hand holds the moment, while it does.
    @State private var held: CGFloat?
    @State private var grabbed: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var still
    @FocusState private var focused: Bool

    #if os(macOS)
    private let line: CGFloat = 40
    /// The dialog fits in the smallest window: there the rail gives up what is missing.
    static var height: CGFloat {
        let window = NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.sheetParent == nil }
        return min(240, max(160, (window?.frame.height ?? 900) - 420))
    }
    #else
    private let line: CGFloat = 46
    static let height: CGFloat = 320
    #endif
    private var height: CGFloat { Self.height }
    /// The place of the moment among the lines: they part for it.
    private let cut: CGFloat = 36
    private let pad: CGFloat = 16

    var body: some View {
        let after = timeline.after(moment), y = pad + CGFloat(after) * line
        ScrollView {
            ZStack(alignment: .top) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(timeline.lines.enumerated()), id: \.element.id) { i, l in
                        MomentLineView(line: l, on: l.moment == moment, lost: i < after, opens: i == 0 || !timeline.lines[i - 1].told,
                                       closes: i == timeline.lines.count - 1 || !timeline.lines[i + 1].told, height: line, choose: choose)
                            .offset(y: i < after ? 0 : cut)
                    }
                }
                .padding(.top, pad)
                marker.offset(y: held ?? y)
            }
            .frame(height: 2 * pad + cut + CGFloat(timeline.lines.count) * line, alignment: .top)
            .coordinateSpace(.named("rail"))
            .animation(still ? nil : .panel, value: after)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { offset = $1 }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 16)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 32)
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { press in
            let moments = timeline.lines.compactMap(\.moment)
            let next: Date? = switch press.key {
            case .downArrow: moments.first { $0 < moment }
            case .upArrow: moments.last { $0 > moment }
            case .home: moments.first
            default: moments.last
            }
            if let next { choose(next) }
            return .handled
        }
        .onAppear { reveal(y) }
        .onChange(of: y) { if held == nil { reveal(y) } }
        .sensoryFeedback(.selection, trigger: after) { _, _ in held != nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What happened, newest first")
    }

    /// Brings the moment into view when it stands outside of it.
    private func reveal(_ y: CGFloat) {
        defer { settled = true }
        guard !settled || y < offset + line || y + cut > offset + height - line else { return }
        let to = max(0, y + cut / 2 - height / 2)
        if settled, !still { withAnimation(.panel) { position.scrollTo(y: to) } } else { position.scrollTo(y: to) }
    }

    private var marker: some View {
        HStack(spacing: 0) {
            Text(Format.time(moment)).type(.caption, .semibold).monospacedDigit().foregroundStyle(.accentFg).lineLimit(1).fixedSize()
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(.accent, in: .capsule)
                .scaleEffect(held == nil ? 1 : 1.12, anchor: .leading)
            UnevenRoundedRectangle(cornerRadii: .init(bottomTrailing: 1, topTrailing: 1)).fill(.accent).frame(height: 2)
        }
        .padding(.leading, 16)
        .padding(.trailing, 24)
        .frame(height: cut)
        .overlay(alignment: .leading) {
            Color.clear.frame(width: 132, height: Size.target).contentShape(.rect).gesture(moving)
                #if os(macOS)
                .pointerStyle(held == nil ? .grabIdle : .grabActive)
                #endif
        }
        .animation(.press, value: held == nil)
        .accessibilityElement()
        .accessibilityLabel("The moment")
        .accessibilityValue("\(Format.dayLabel(moment)), \(Format.time(moment))")
        .accessibilityAdjustableAction { choose(moment.addingTimeInterval($0 == .increment ? 60 : -60)) }
        .accessibilityIdentifier("moment-marker")
    }

    private var moving: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("rail"))
            .onChanged { drag in
                let y = pad + CGFloat(timeline.after(moment)) * line
                if held == nil { grabbed = drag.startLocation.y - y }
                // A press alone moves nothing.
                guard held != nil || abs(drag.translation.height) > 3 else { return }
                let top = min(max(drag.location.y - grabbed, pad + line), pad + CGFloat(timeline.lines.count) * line)
                held = top
                choose(timeline.moment(at: Double((top - pad) / line), in: span))
            }
            .onEnded { _ in withAnimation(still ? nil : .panel) { held = nil } }
    }
}

/// One thing that happened, on the rail; or a day's name.
private struct MomentLineView: View {
    let line: MomentTimeline.Line
    let on: Bool
    let lost: Bool
    /// The rail begins at it, or ends.
    let opens: Bool
    let closes: Bool
    let height: CGFloat
    let choose: (Date) -> Void
    @State private var hovered = false

    @ScaledMetric(relativeTo: .caption) private var clock: CGFloat = 60

    var body: some View {
        switch line.kind {
        case .day(let name):
            Text(name).type(.caption, .medium).foregroundStyle(.fgMuted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).frame(height: height)
                .accessibilityAddTraits(.isHeader)
        case .gap:
            Text("Deployments before this are not listed").type(.caption).foregroundStyle(.fgSubtle).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 24 + clock + 32).frame(height: height)
        case .end(let now): told(now ? nil : line.at, now ? "Now" : "The last moment", nil, open: true)
        case .start: told(line.at, "The first moment", nil, open: true)
        case .happening(let h): told(h.at, h.words, h.detail, open: h.kind == .backup, quiet: false)
        }
    }

    private func told(_ at: Date?, _ words: String, _ detail: String?, open: Bool, quiet: Bool = true) -> some View {
        Button { if let moment = line.moment { choose(moment) } } label: {
            HStack(spacing: 12) {
                // To the second, as the moment itself: one of the same minute then stands on the side it belongs to.
                Text(at.map { Format.time($0) } ?? "").type(.caption).monospacedDigit().foregroundStyle(lost ? .fgSubtle : .fgMuted).lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: clock, alignment: .leading)
                ZStack {
                    VStack(spacing: 0) {
                        Rectangle().fill(opens ? AnyShapeStyle(.clear) : AnyShapeStyle(.borderStrong))
                        Rectangle().fill(closes ? AnyShapeStyle(.clear) : AnyShapeStyle(.borderStrong))
                    }
                    .frame(width: 1)
                    Circle().fill(hovered ? .surface2 : .surface).frame(width: 16, height: 16)
                    if open { Circle().strokeBorder(.fgSubtle, lineWidth: 1.5).frame(width: 8, height: 8) } else { Circle().fill(lost ? .fgSubtle : .fg).frame(width: 8, height: 8) }
                }
                .frame(width: 16)
                (Text(words).foregroundStyle(lost || quiet ? .fgSubtle : .fg) + Text(detail.map { "  \($0)" } ?? "").foregroundStyle(lost ? .fgSubtle : .fgMuted))
                    .type(.body).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: height)
            .background { if hovered { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(.surface2) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The lines on their way.
private struct MomentWaiting: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array([48, 96, 256, 48, 208, 144, 240].enumerated()), id: \.offset) { _, width in
                Skeleton(width: CGFloat(width)).padding(.leading, width == 48 ? 0 : 92).frame(height: 40)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}
