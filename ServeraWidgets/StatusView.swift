import SwiftUI
import WidgetKit

/// The status widget's drawing. On the Home Screen: the mark, and the state in words, or what is wrong
/// itself, with a lamp in its colour. On the Lock Screen, where nothing has a colour, words and a check.
struct StatusView: View {
    let glance: Glance
    let family: WidgetFamily
    /// Off where it stands alone in StandBy, read from across a room.
    var grounded = true
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        Group {
            switch family {
            case .systemMedium: listed ? AnyView(list(most: 3, why: glance.needs.count < 3)) : AnyView(medium)
            case .systemLarge: listed ? AnyView(list(most: 5, why: true)) : AnyView(large)
            case .accessoryRectangular: rectangular
            case .accessoryCircular: circular
            case .accessoryInline: Text(verbatim: glance.count == 1 && glance.state == .needs ? glance.headline : "Servera: \(glance.headline)")
            default: small
            }
        }
        // The largest at which every line still fits.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .widgetURL(glance.link)
    }

    /// Several things at once are a list; one alone is said large.
    private var listed: Bool { glance.state == .needs && glance.needs.count > 1 }

    // MARK: Home Screen

    private func top(named: Bool = true, count: Bool = false) -> some View {
        HStack(spacing: 8) {
            Mark().frame(width: 20, height: 20).foregroundStyle(ink(.fg)).widgetAccentable()
            if named { name }
            Spacer(minLength: 0)
            if count {
                Text(glance.headline).scaledFont(13, .medium).monospacedDigit().foregroundStyle(ink(.fgMuted)).fixedSize()
            } else {
                Lamp(tone: glance.word.tone, size: 10)
            }
        }
        .frame(height: 20)
    }

    @ViewBuilder private var name: some View {
        if let name = glance.name { Text(name).scaledFont(12, .medium).foregroundStyle(ink(.fgSubtle)).lineLimit(1).minimumScaleFactor(0.8).truncationMode(.middle) }
    }

    /// Too narrow for the name between the mark and the lamp: it has the line over the words.
    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            top(named: false)
            Spacer(minLength: 6)
            name.padding(.bottom, 2)
            words
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(glance.headline)
                .scaledFont(grounded ? 20 : 26, .semibold)
                .tracking(-0.3)
                .foregroundStyle(ink(.fg))
                .lineLimit(glance.count == 1 ? 2 : 1)
                .minimumScaleFactor(0.75)
            if !glance.lines.isEmpty { lines(glance.lines).scaledFont(13).foregroundStyle(ink(.fgMuted)) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    /// A line for each where they fit; else the first alone, on two: half a sentence says nothing.
    private func lines(_ lines: [String]) -> some View {
        ViewThatFits(in: .horizontal) {
            if lines.count > 1 { VStack(alignment: .leading, spacing: 1) { ForEach(lines, id: \.self) { Text($0).lineLimit(1) } } }
            Text(lines.first ?? "").lineLimit(2)
        }
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 0) {
            top()
            Spacer(minLength: 6)
            HStack(alignment: .bottom, spacing: 16) {
                words
                Spacer(minLength: 0)
                if glance.state == .fine { facts(size: 13) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 0) {
            top()
            Spacer(minLength: 6)
            words
            if glance.state == .fine { facts(size: 15).padding(.top, 14) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func list(most: Int, why: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            top(count: true)
            VStack(alignment: .leading, spacing: why ? family == .systemLarge ? 14 : 8 : 9) {
                ForEach(glance.needs.prefix(most)) { need in Link(destination: glance.link(to: need)) { row(need, why: why) } }
            }
            .padding(.top, family == .systemLarge ? 18 : 12)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func row(_ need: Glance.Need, why: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Lamp(tone: need.broken ? .danger : .warning, size: 8).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1.5 }
            VStack(alignment: .leading, spacing: 1) {
                Text(need.title).scaledFont(15, .medium).foregroundStyle(ink(.fg))
                if why, let line = need.line {
                    // Half a name says nothing: where both do not fit, the reason stands alone.
                    ViewThatFits(in: .horizontal) {
                        Text(line)
                        Text(need.reason ?? line)
                    }
                    .scaledFont(13).foregroundStyle(ink(.fgMuted))
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// What makes "All fine" true.
    private func facts(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: size * 0.4) {
            ForEach(glance.facts.prefix(4), id: \.self) { fact in
                HStack(spacing: size * 0.55) {
                    DSIcon(.check, size: size, stroke: 2.5).foregroundStyle(ink(.success)).widgetAccentable()
                    Text(fact).scaledFont(size).foregroundStyle(ink(.fgMuted)).lineLimit(1)
                }
            }
        }
        .layoutPriority(1)
    }

    // MARK: Lock Screen

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Mark().frame(width: 13, height: 13)
                Text(glance.headline).font(.headline).lineLimit(1).minimumScaleFactor(0.85)
            }
            .widgetAccentable()
            lines(glance.state == .fine ? Array(glance.facts.prefix(2)) : glance.lines).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // Any larger, and the second line loses its verb.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement(children: .combine)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 2) {
                Mark().frame(width: 13, height: 13).opacity(0.7)
                switch glance.state {
                case .fine: DSIcon(.check, size: 22, stroke: 2.75)
                case .needs: Text(verbatim: "\(glance.count)").font(.system(size: 22, weight: .semibold)).minimumScaleFactor(0.7).frame(height: 22)
                case .unknown, .notConnected: DSIcon(.minus, size: 22, stroke: 2.75)
                }
            }
            .widgetAccentable()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Servera: \(glance.headline)")
    }

    // MARK: Colour

    /// A colour of the design; where the system draws in one tint or on glass, only light and less light.
    private func ink(_ ink: Ink) -> AnyShapeStyle {
        guard mode != .fullColor else { return AnyShapeStyle(ink) }
        // As colours: the hierarchical styles take a link's tint.
        return AnyShapeStyle(ink == .fg || ink == .success ? Color.primary : Color.secondary)
    }
}

/// The dot of a state. Where nothing has a colour, all well is a check, a broken thing a full dot and
/// the rest a ring.
struct Lamp: View {
    let tone: Tone
    var size: CGFloat = 8
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        Group {
            if mode == .fullColor {
                Circle().fill(ink)
            } else if tone == .success {
                DSIcon(.check, size: size * 1.6, stroke: 3).foregroundStyle(Color.primary)
            } else if tone == .danger {
                Circle().fill(Color.primary)
            } else {
                Circle().strokeBorder(Color.primary, lineWidth: 2)
            }
        }
        .frame(width: size, height: size)
        .widgetAccentable()
        .accessibilityHidden(true)
    }

    private var ink: Ink {
        switch tone {
        case .success: .success
        case .warning: .warning
        case .danger: .danger
        case .neutral: .fgSubtle
        case .change: .change
        }
    }
}

/// A size of the design that grows with the reader's own text size.
private struct ScaledFont: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View { content.font(.system(size: size * scale, weight: weight)) }
}

extension View {
    func scaledFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View { modifier(ScaledFont(size: size, weight: weight)) }
}
