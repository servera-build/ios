import ActivityKit
import SwiftUI
import WidgetKit

/// A deploy started on the phone, on the Lock Screen and in the Dynamic Island.
struct DeployActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DeployAttributes.self) { context in
            DeployLine(attributes: context.attributes, state: context.state)
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .activityBackgroundTint(Theme.bg)
                .activitySystemActionForegroundColor(Theme.fg)
                .widgetURL(context.attributes.link)
        } dynamicIsland: { context in
            let phase = DeployPhase(context.state.phase)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    DeployLine(attributes: context.attributes, state: context.state)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                }
            } compactLeading: {
                Mark().frame(width: 18, height: 18).foregroundStyle(.white).padding(.leading, 2)
            } compactTrailing: {
                ActivityRing(phase: phase, size: 20).padding(.trailing, 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(phase.sentence(context.attributes.service))
            } minimal: {
                ActivityRing(phase: phase, size: 22)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(phase.sentence(context.attributes.service))
            }
            .widgetURL(context.attributes.link)
        }
    }
}
