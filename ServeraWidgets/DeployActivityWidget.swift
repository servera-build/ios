import ActivityKit
import SwiftUI
import WidgetKit

/// A deploy started on the phone, on the Lock Screen and in the Dynamic Island: the service, the
/// phase, how long it has been in it, and the way from building to live.
struct DeployActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DeployAttributes.self) { context in
            DeployLockScreen(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Theme.bg)
                .activitySystemActionForegroundColor(Theme.fg)
                .widgetURL(context.attributes.link)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Mark().frame(width: 16, height: 16)
                        Text(context.attributes.service).font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    DeployElapsed(state: state).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        DeployStatusLine(state: state)
                        DeploySteps(phase: state.phase)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Mark().frame(width: 16, height: 16)
            } compactTrailing: {
                Text(DeployPhase.label(state.phase))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DeployTone.of(state.phase))
                    .lineLimit(1)
            } minimal: {
                Circle().fill(DeployTone.of(state.phase)).frame(width: 10, height: 10)
            }
            .widgetURL(context.attributes.link)
            .keylineTint(DeployTone.of(state.phase))
        }
    }
}

enum DeployTone {
    static func of(_ phase: String) -> Color {
        if DeployPhase.failed(phase) { return Theme.danger }
        if phase == "active" { return Theme.success }
        if DeployPhase.inProgress(phase) { return Theme.warning }
        return Theme.fgSubtle
    }
}

struct DeployLockScreen: View {
    let attributes: DeployAttributes
    let state: DeployAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Mark().frame(width: 16, height: 16).foregroundStyle(Theme.fg)
                Text(attributes.service)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                Text(attributes.installation)
                    .font(.caption)
                    .foregroundStyle(Theme.fgSubtle)
                    .lineLimit(1)
                Spacer(minLength: 8)
                DeployElapsed(state: state).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.fgMuted)
            }
            DeployStatusLine(state: state)
            DeploySteps(phase: state.phase)
        }
        .padding(16)
    }
}

/// How long the deploy has been in its phase, counting while it runs.
struct DeployElapsed: View {
    let state: DeployAttributes.ContentState

    var body: some View {
        if DeployPhase.inProgress(state.phase) {
            // On a dimmed Lock Screen the system shows it coarser ("5 minutes"): one line, whatever it says.
            Text(state.sinceDate, style: .timer)
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 96, alignment: .trailing)
        } else {
            Text(state.sinceDate, style: .time)
        }
    }
}

struct DeployStatusLine: View {
    let state: DeployAttributes.ContentState

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(DeployTone.of(state.phase)).frame(width: 8, height: 8)
            Text(DeployPhase.label(state.phase))
                .font(.headline)
                .foregroundStyle(Theme.fg)
        }
    }
}

/// Build, start, live: done steps filled, the current one in its tone.
struct DeploySteps: View {
    let phase: String

    var body: some View {
        let step = DeployPhase.step(phase)
        let failed = DeployPhase.failed(phase)
        HStack(spacing: 6) {
            ForEach(1...3, id: \.self) { i in
                Capsule()
                    .fill(fill(i, step: step, failed: failed))
                    .frame(height: 4)
            }
        }
        .accessibilityHidden(true)
    }

    private func fill(_ i: Int, step: Int, failed: Bool) -> Color {
        if failed { return i == 1 || i <= step ? Theme.danger : Theme.surface3 }
        if step == 3 { return Theme.success }
        if i < step { return Theme.fg }
        if i == step { return Theme.warning }
        return Theme.surface3
    }
}
