import SwiftUI
import WidgetKit

/// The deploy in one line: how far it is, what it is, and how long it takes or took.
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
                .font(.system(size: 17, weight: .semibold)).tracking(-0.2).foregroundStyle(.fg).lineLimit(1)
                .accessibilityElement(children: .combine)
                if let note = phase.note { Text(note).font(.system(size: 15)).foregroundStyle(.fgMuted).lineLimit(1) }
            }
            .contentTransition(.opacity)
            Spacer(minLength: 0)
            DeployTime(attributes: attributes, state: state)
                .font(.system(size: 17)).monospacedDigit().foregroundStyle(.fgMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 42)
    }
}

/// The time since the deploy began, counting while it runs; then how long it took.
struct DeployTime: View {
    let attributes: DeployAttributes
    let state: DeployAttributes.ContentState

    var body: some View {
        if DeployPhase(state.phase).working {
            // A counting text takes all the width there is. On a dimmed Lock Screen the system shows
            // it coarser ("5 minutes"): one line, whatever it says.
            Text(attributes.begun ?? state.sinceDate, style: .timer)
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 76, alignment: .trailing)
        } else if let took {
            Text(took).lineLimit(1).fixedSize()
        }
    }

    private var took: String? {
        guard let started = attributes.started else { return nil }
        let seconds = state.sinceDate.timeIntervalSince(started)
        return seconds >= 1 ? Format.duration(seconds.rounded()) : nil
    }
}

/// The way from building to live: an amber line that closes round the mark, green with a check when
/// it is live, red where it stopped.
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
