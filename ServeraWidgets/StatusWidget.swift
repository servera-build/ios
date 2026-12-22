import SwiftUI
import WidgetKit

struct GlanceEntry: TimelineEntry {
    let date: Date
    let glance: Glance
}

struct StatusProvider: TimelineProvider {
    /// iOS may put a new look off for hours. What was seen longer ago than this is not claimed any more.
    private static let holds: TimeInterval = 2 * 3600

    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(date: .now, glance: .sample) }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (GlanceEntry) -> Void) {
        if context.isPreview {
            completion(GlanceEntry(date: .now, glance: .sample))
            return
        }
        Task { completion(GlanceEntry(date: .now, glance: await GlanceLoader.load())) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<GlanceEntry>) -> Void) {
        Task {
            let glance = await GlanceLoader.load(), now = Date.now
            // Sooner while something is wrong; the app also asks for a new one when it changes.
            completion(Timeline(entries: [GlanceEntry(date: now, glance: glance),
                                          GlanceEntry(date: now.addingTimeInterval(Self.holds), glance: glance.stale(since: now))],
                                policy: .after(now.addingTimeInterval(glance.state == .fine ? 1800 : 900))))
        }
    }
}

/// How everything is, as the state control says it.
struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "status", provider: StatusProvider()) { entry in
            StatusInPlace(glance: entry.glance)
                .containerBackground(for: .widget) { Rectangle().fill(.bg) }
        }
        .configurationDisplayName("Status")
        .description("Whether everything is fine, or what needs you.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

private struct StatusInPlace: View {
    let glance: Glance
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var grounded

    var body: some View { StatusView(glance: glance, family: family, grounded: grounded) }
}
