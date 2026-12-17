import SwiftUI
import WidgetKit

struct GlanceEntry: TimelineEntry {
    let date: Date
    let glance: Glance
}

struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(date: .now, glance: .sample) }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (GlanceEntry) -> Void) {
        if context.isPreview {
            completion(GlanceEntry(date: .now, glance: .sampleIssues))
            return
        }
        Task { completion(GlanceEntry(date: .now, glance: await GlanceLoader.load())) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<GlanceEntry>) -> Void) {
        Task {
            let entry = GlanceEntry(date: .now, glance: await GlanceLoader.load())
            // Sooner while something is wrong; the app also asks for a new one when it changes.
            let next = Calendar.current.date(byAdding: .minute, value: entry.glance.issues.isEmpty ? 30 : 15, to: .now)!
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }
}

/// How the installation the app shows is doing, as the dashboard's status says it: operational,
/// or which projects have a failing service and which servers are offline.
struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "status", provider: StatusProvider()) { entry in
            StatusView(glance: entry.glance)
                .containerBackground(for: .widget) { Theme.bg }
        }
        .configurationDisplayName("Status")
        .description("Failing projects and offline servers of the installation the app shows.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct StatusView: View {
    let glance: Glance
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .systemMedium: medium
            case .accessoryRectangular: rectangular
            case .accessoryCircular: circular
            case .accessoryInline: Text(inline)
            default: small
            }
        }
        .widgetURL(link())
    }

    // MARK: What it says

    private var tone: Color {
        glance.problem != nil ? Theme.fgSubtle : glance.issues.isEmpty ? Theme.success : Theme.danger
    }

    private var headline: String {
        if glance.problem != nil { return "Not reachable" }
        let n = glance.issues.count
        return n == 0 ? "Operational" : "\(n) \(n == 1 ? "issue" : "issues")"
    }

    private var detail: String {
        if let problem = glance.problem { return problem == "Not reachable" ? "Tried just now" : problem }
        if glance.issues.isEmpty || family == .systemMedium { return "\(glance.running) of \(glance.services) running" }
        return glance.issues.map(\.name).joined(separator: ", ")
    }

    private var inline: String {
        glance.problem != nil ? "\(glance.title): not reachable" : "\(glance.title): \(headline.lowercased())"
    }

    private func link(_ issue: Glance.Issue? = nil) -> URL? {
        guard let id = glance.installationID else { return URL(string: "servera://open") }
        var url = "servera://open?installation=\(id.uuidString)"
        if let issue, issue.kind == .project { url += "&project=\(issue.id.uuidString)" }
        return URL(string: url)
    }

    // MARK: Home Screen

    private var header: some View {
        HStack(spacing: 6) {
            Mark().frame(width: 14, height: 14).foregroundStyle(Theme.fg)
            Text(glance.title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Theme.fgMuted)
                .lineLimit(1)
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(tone).frame(width: 8, height: 8)
                Text(headline)
                    .font(.headline)
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            if glance.problem == nil, !glance.issues.isEmpty, family == .systemSmall {
                // One name a line: joined, a separator could start the second.
                let shown = glance.issues.prefix(glance.issues.count > 2 ? 1 : 2)
                ForEach(shown) { issue in
                    Text(issue.name).font(.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
                }
                if glance.issues.count > shown.count {
                    Text("\(glance.issues.count - shown.count) more").font(.caption).foregroundStyle(Theme.fgSubtle)
                }
            } else {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.fgMuted)
                    .lineLimit(2)
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: 8)
            status
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                header
                Spacer(minLength: 8)
                status
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            if !glance.issues.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(glance.issues.prefix(3).enumerated()), id: \.element.id) { index, issue in
                        if index > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                        Link(destination: link(issue) ?? URL(string: "servera://open")!) { row(issue) }
                    }
                    if glance.issues.count > 3 {
                        Text("\(glance.issues.count - 3) more")
                            .font(.caption2)
                            .foregroundStyle(Theme.fgSubtle)
                            .padding(.top, 6)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func row(_ issue: Glance.Issue) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(issue.name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            Text(issue.kind == .server ? "Offline" : "\(issue.failing) failing")
                .font(.caption2)
                .foregroundStyle(Theme.danger)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Lock Screen

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(glance.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text(headline).font(.headline).lineLimit(1)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if glance.problem != nil {
                Image(systemName: "wifi.slash").font(.title3)
            } else if glance.issues.isEmpty {
                Image(systemName: "checkmark").font(.title2.weight(.semibold))
            } else {
                VStack(spacing: -2) {
                    Text("\(glance.issues.count)").font(.title2.weight(.semibold))
                    Text(glance.issues.count == 1 ? "issue" : "issues").font(.system(size: 9))
                }
            }
        }
    }
}
