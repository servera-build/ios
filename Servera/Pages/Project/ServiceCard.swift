import SwiftUI

/// A service on the map (docs/design.md, "The map"): what it is, one line that matters now, and a
/// dot. The rest is inside, one press closer. The disk it keeps hangs under its card.
struct ServiceCard: View {
    let item: CanvasService
    let installation: Installation
    /// The requests it answered in each minute of the last hour.
    var pulse: [Double]?
    let open: () -> Void
    let openVolume: (UUID) -> Void
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 0) {
            Button(action: open) { card }
                .buttonStyle(CardPress())
                .card("service:\(item.id)")
                .zIndex(1)
                .accessibilityLabel(spoken)
                .accessibilityIdentifier("service-\(item.service.name)")
            if let volume = item.volumes?.first { strip(volume) }
        }
        .frame(width: MapLayout.cardWidth)
        .onHover { hovered = $0 }
        .animation(.surface, value: hovered)
    }

    private var card: some View {
        let word = item.condition.word
        return HStack(spacing: 14) {
            ServiceIcon(item, size: 28).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.service.name).font(.system(size: 16, weight: .semibold)).tracking(-0.16).foregroundStyle(.fg)
                line
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.pending > 0, !word.busy { Dot(.change) } else { Dot(word.tone, busy: word.busy) }
        }
        .padding(.leading, 18)
        .padding(.trailing, 20)
        .frame(width: MapLayout.cardWidth, height: MapLayout.cardHeight)
        .background(alignment: .bottom) {
            if let pulse, item.condition.serves { PulseShape(values: pulse).fill(.fg.opacity(0.07)).frame(height: 16) }
        }
        .background(.surface)
        .clipShape(.rect(cornerRadius: Corner.card, style: .continuous))
        .background { RoundedRectangle(cornerRadius: Corner.card, style: .continuous).fill(.surface).depth(hovered ? .cardHover : .card, radius: Corner.card) }
        .overlay { if word.busy { WorkingLight() } }
        .contentShape(.rect(cornerRadius: Corner.card, style: .continuous))
    }

    /// The one line under its name: trouble before work, work before changes, else where it answers.
    @ViewBuilder
    private var line: some View {
        let word = item.condition.word
        Group {
            if word.busy {
                HStack(spacing: 0) {
                    Text(word.label)
                    if let since = (item.next ?? item.deployment).map({ $0.buildStartedAt ?? $0.createdAt }) { Text(verbatim: " · "); Elapsed(since: since) }
                }
                .foregroundStyle(.warning)
            } else if let words {
                Text(words.text).foregroundStyle(words.ink)
            }
        }
        .font(.system(size: 13))
    }

    private var words: (text: String, ink: Ink)? {
        let state = item.condition, word = state.word
        if word.busy { return nil }
        if word.tone == .danger { return (word.label, .danger) }
        if let note = state.note { return (note.label, note.tone.ink) }
        if let need = item.attention?.first { return (need.title, .warning) }
        if item.pending > 0 { return (Format.plural(item.pending, "change"), .change) }
        if !state.serves { return (word.label, .fgMuted) }
        let domains = item.domains ?? []
        if let domain = domains.primary ?? domains.first { return (domain.address(installation), .fgMuted) }
        return nil
    }

    private var spoken: String {
        let word = item.condition.word.label
        return [item.service.name, word, words.flatMap { $0.text == word ? nil : $0.text }].compactMap { $0 }.joined(separator: ", ")
    }

    private func strip(_ volume: VolumeSummary) -> some View {
        Button { if let id = volume.id { openVolume(id) } } label: {
            HStack(spacing: 8) {
                Icon(.hardDrive, size: 14)
                Text((volume.usedBytes ?? 0) > 0 ? Format.bytes(Double(volume.usedBytes ?? 0)) : volume.name ?? "Volume").font(.system(size: 13)).monospacedDigit()
                Spacer(minLength: 0)
            }
            .foregroundStyle(.fgMuted)
            .padding(.horizontal, 20)
            .frame(height: MapLayout.withVolume - MapLayout.cardHeight)
            .padding(.top, 20)
            .background(.surface2, in: .rect(bottomLeadingRadius: Corner.card, bottomTrailingRadius: Corner.card, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .card("volume:\(volume.id?.uuidString ?? "")")
        .padding(.top, -20)
        .accessibilityLabel("Volume \(volume.name ?? "")")
        .help(volume.mountPath ?? "")
    }
}

/// Minutes and seconds since a moment, counting: "1:42".
struct Elapsed: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let s = max(0, Int(time.date.timeIntervalSince(since)))
            Text(String(format: "%d:%02d", s / 60, s % 60)).monospacedDigit()
        }
    }
}

/// Work under way: an amber light that runs once round the card, again and again.
struct WorkingLight: View {
    var radius: CGFloat = Corner.card
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if still {
            RoundedRectangle(cornerRadius: radius + 1, style: .continuous).stroke(.warning, lineWidth: 2).padding(-1)
        } else {
            // Drawn anew for each frame: an animated gradient eases between two angles, and jumps back.
            TimelineView(.animation) { time in
                let turn = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
                let light = AngularGradient(stops: [.init(color: .clear, location: 0), .init(color: Ink.warning.color(), location: 70 / 360),
                                                    .init(color: .clear, location: 150 / 360), .init(color: .clear, location: 1)],
                                            center: .center, angle: .degrees(turn * 360 - 90))
                RoundedRectangle(cornerRadius: radius + 1, style: .continuous).stroke(light, lineWidth: 2).padding(-1)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The last hour of a service that answers requests: a pale shape along the foot of its card, to
/// feel rather than to read.
struct PulseShape: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        guard values.count > 1 else { return Path() }
        // Three minutes to a point.
        let smooth = values.indices.map { i in (values[max(0, i - 1)] + values[i] + values[min(values.count - 1, i + 1)]) / 3 }
        guard let peak = smooth.max(), peak > 0 else { return Path() }
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for (i, y) in smooth.enumerated() {
            path.addLine(to: CGPoint(x: rect.minX + rect.width * CGFloat(i) / CGFloat(smooth.count - 1), y: rect.maxY - 1 - CGFloat(y / peak) * (rect.height - 3)))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
