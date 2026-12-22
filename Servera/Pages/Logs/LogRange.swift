import SwiftUI

/// What the lines cover, in words, and the way to change it: one of the usual spans back from now, or
/// one set by day and time. A chosen one can be left with one press.
struct LogRangeButton: View {
    let span: LogSpan
    let chosen: Bool
    /// Nothing: as far back as it needs to go.
    let change: (LogSpan?) -> Void
    @State private var custom = false
    @Environment(\.isWide) private var wide

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                ForEach(span.offered, id: \.span) { preset in
                    Toggle(preset.name, isOn: Binding { preset.span.back == span.back } set: { _ in change(preset.span) })
                }
                Toggle("Custom…", isOn: Binding { chosen && span.back == nil } set: { _ in custom = true })
            } label: {
                HStack(spacing: 6) {
                    Text(span.name()).monospacedDigit().lineLimit(1)
                    if !chosen { Icon(.chevronDown, size: 16).foregroundStyle(.fgMuted) }
                }
                .type(.body, .medium).foregroundStyle(.fg)
                .padding(.leading, 16).padding(.trailing, chosen ? 2 : 12)
                .frame(height: 36)
                .contentShape(.rect)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button).toggleStyle(.automatic)
            .buttonStyle(.plain)
            .accessibilityLabel("Range")
            .accessibilityValue(span.name())
            .accessibilityIdentifier("logs-range")
            if chosen {
                Button { change(nil) } label: { Icon(.x, size: 16).foregroundStyle(.fgMuted).frame(width: 30, height: 36).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .padding(.trailing, 4)
                    .accessibilityLabel("Clear Range")
            }
        }
        .background(.surface2, in: .capsule)
        .fixedSize()
        .modifier(CustomSpan(open: $custom, wide: wide, span: span) { change($0) })
    }
}

private struct CustomSpan: ViewModifier {
    @Binding var open: Bool
    let wide: Bool
    let span: LogSpan
    let done: (LogSpan) -> Void

    func body(content: Content) -> some View {
        if wide {
            content.popover(isPresented: $open, arrowEdge: .bottom) { LogSpanForm(span: span, done: finish).padding(16).frame(width: 296).onOver() }
        } else {
            content.dialog(isPresented: $open, size: .small) { DialogFrame("Range") { LogSpanForm(span: span, done: finish) } }
        }
    }

    private func finish(_ span: LogSpan) {
        open = false
        done(span)
    }
}

/// Two times, each a day and a clock. The first day pressed is taken whole; a later one ends the span.
/// One that ends now goes on with the time.
struct LogSpanForm: View {
    let done: (LogSpan) -> Void
    @State private var now: Date
    @State private var from: Date
    @State private var until: Date
    @State private var month: Date
    @State private var first = true

    private static let calendar: Calendar = {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }()
    private var calendar: Calendar { Self.calendar }

    init(span: LogSpan, done: @escaping (LogSpan) -> Void) {
        self.done = done
        let now = Date.now, until = span.end ?? now
        _now = State(initialValue: now)
        _from = State(initialValue: span.back.map { Date(timeIntervalSince1970: ((now.timeIntervalSince1970 - $0) / 60).rounded(.down) * 60) } ?? span.start())
        _until = State(initialValue: until)
        _month = State(initialValue: Self.calendar.dateInterval(of: .month, for: until)?.start ?? until)
    }

    private var start: Date { calendar.startOfDay(for: from) }
    /// A span that ends at midnight ends with the day before.
    private var last: Date { calendar.startOfDay(for: until - 0.001) }
    private var next: Date { calendar.date(byAdding: .month, value: 1, to: month) ?? month }

    private var cells: [Date?] {
        let lead = (calendar.component(.weekday, from: month) + 5) % 7
        let days = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        return Array(repeating: nil, count: lead) + (0..<days).map { calendar.date(byAdding: .day, value: $0, to: month) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(month.formatted(Date.FormatStyle(locale: Format.locale).month(.wide).year())).type(.body, .semibold).foregroundStyle(.fg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                IconButton(.chevronLeft, "Previous Month") { month = calendar.date(byAdding: .month, value: -1, to: month) ?? month }
                IconButton(.chevronRight, "Next Month") { month = next }.disabled(next > now)
            }
            .padding(.leading, 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                ForEach(["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"], id: \.self) { Text($0).type(.micro).foregroundStyle(.fgSubtle).frame(height: 28) }
                ForEach(Array(cells.enumerated()), id: \.offset) { i, day in
                    if let day { cell(day, i) } else { Color.clear.frame(height: tall) }
                }
            }
            VStack(spacing: 8) {
                Moment(label: "From", day: start, at: from) { from = LogSpan.at($0, of: start) }
                Moment(label: "Until", day: last, at: until) { until = LogSpan.at($0, of: last) }
            }
            .padding(.top, 12)
            Button("Show") { done(LogSpan(from: LogSpan.text(from), until: until == now ? nil : LogSpan.text(until))) }
                .buttonStyle(.pill(.primary, Size.target > 40 ? .tall : .regular, fill: true))
                .keyboardShortcut(.defaultAction)
                .disabled(from >= until)
                .padding(.top, 16)
        }
    }

    private var tall: CGFloat { Size.target > 40 ? 40 : 32 }

    private func cell(_ day: Date, _ i: Int) -> some View {
        let (isFirst, isLast) = (day == start, day == last)
        let inside = day >= start && day <= last
        return Button { press(day) } label: {
            Text(verbatim: "\(calendar.component(.day, from: day))").type(.caption, isFirst || isLast ? .medium : .regular).monospacedDigit()
                .foregroundStyle(isFirst || isLast ? .accentFg : .fg)
                .frame(width: tall, height: tall)
                .background { if isFirst || isLast { Circle().fill(.accent) } }
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(day > now)
        .opacity(day > now ? 0.3 : 1)
        .background {
            // The band runs from the middle of the first day to the middle of the last, under their discs.
            if inside, start != last {
                let opens = i % 7 == 0 ? tall / 2 : 0, closes = i % 7 == 6 ? tall / 2 : 0
                HStack(spacing: 0) {
                    Rectangle().fill(.surface3).opacity(isFirst ? 0 : 1)
                    Rectangle().fill(.surface3).opacity(isLast ? 0 : 1)
                }
                .clipShape(.rect(topLeadingRadius: opens, bottomLeadingRadius: opens, bottomTrailingRadius: closes, topTrailingRadius: closes))
            }
        }
        .accessibilityLabel(Format.date(day))
        .accessibilityAddTraits(inside ? .isSelected : [])
    }

    private func press(_ day: Date) {
        if first || day < start { from = day; first = false } else { first = true }
        until = min(LogSpan.at(1440, of: day), now)
    }

    /// One end of the span: its day as chosen above, and its time as it is typed.
    private struct Moment: View {
        let label: String
        let day: Date
        let at: Date
        let change: (Int) -> Void
        @State private var text = ""
        @FocusState private var focused: Bool

        private var said: String { at > day && LogSpan.at(1440, of: day) == at ? "24:00" : Format.time(at, seconds: false) }

        var body: some View {
            HStack(spacing: 8) {
                Text(label).foregroundStyle(.fgMuted).frame(width: 48, alignment: .leading)
                Text(Format.shortDate(day)).foregroundStyle(.fg).frame(maxWidth: .infinity, alignment: .leading)
                TextField("", text: $text)
                    .textFieldStyle(.plain).multilineTextAlignment(.center).monospacedDigit().foregroundStyle(.fg)
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    #endif
                    .focused($focused)
                    .frame(width: 76, height: 36)
                    .modifier(FieldGround(focused: focused, wrong: focused && LogSpan.clock(text) == nil))
                    .accessibilityLabel("\(label), time")
            }
            .type(.body)
            .padding(.leading, 4)
            .onChange(of: said, initial: true) { if !focused { text = said } }
            .onChange(of: focused) { if !focused { text = said } }
            .onChange(of: text) { if focused, let minute = LogSpan.clock(text) { change(minute) } }
        }
    }
}
