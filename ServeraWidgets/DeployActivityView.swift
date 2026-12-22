import SwiftUI
import WidgetKit

/// The deploy as its card says it: how far it is, what it is, and under that the step and the time.
struct DeployLine: View {
    let attributes: DeployAttributes
    let state: DeployAttributes.ContentState

    var body: some View {
        let phase = DeployPhase(state.phase)
        HStack(spacing: 14) {
            ActivityRing(phase: phase, size: 40, marked: true)
            VStack(alignment: .leading, spacing: 2) {
                // A long name gives way in its middle; what became of it is always said.
                HStack(spacing: 4) {
                    Text(attributes.service).truncationMode(.middle)
                    Text(phase.said).fixedSize()
                }
                .scaledFont(17, .semibold).tracking(-0.2).foregroundStyle(.fg).lineLimit(1)
                .accessibilityElement(children: .combine)
                if let under { under.monospacedDigit().scaledFont(15).foregroundStyle(.fgMuted).lineLimit(1) }
            }
            .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 42)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// "Building · 0:42" while it works, counting by itself; then "1 min 12 s", or "After 1 min 12 s" where
    /// it stopped.
    private var under: Text? {
        let phase = DeployPhase(state.phase)
        if phase.working {
            let time = Text(attributes.begun ?? state.sinceDate, style: .timer)
            return phase.note.map { Text("\($0) · \(time)") } ?? time
        }
        return (phase.note ?? took).map { Text(verbatim: $0) }
    }

    private var took: String? {
        let phase = DeployPhase(state.phase)
        guard let started = attributes.started, phase.live || phase.failed || phase.held else { return nil }
        let seconds = state.sinceDate.timeIntervalSince(started)
        guard seconds >= 1 else { return nil }
        return (phase.live ? "" : "After ") + Format.duration(seconds.rounded())
    }
}

/// The way from building to live: an amber line that closes round the mark, green with a check when
/// it is live, red where it failed and amber still where it was held back.
struct ActivityRing: View {
    let phase: DeployPhase
    let size: CGFloat
    /// With the mark inside while it works, where there is room for one.
    var marked = false

    var body: some View {
        let line = max(2, size * 0.075)
        ZStack {
            Circle().stroke(.surface3, lineWidth: line)
            Circle().trim(from: 0, to: phase.share).stroke(ink, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
            if let icon {
                DSIcon(icon, size: size * 0.5, stroke: 2.75).foregroundStyle(ink)
            } else if marked {
                Mark().frame(width: size * 0.42, height: size * 0.42).foregroundStyle(.fg)
            }
        }
        .padding(line / 2)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var icon: Icons? {
        if phase.live { return .check }
        return phase.working ? nil : .x
    }

    private var ink: Ink {
        switch phase.word.tone {
        case .success: .success
        case .danger: .danger
        case .warning: .warning
        default: .fgSubtle
        }
    }
}
