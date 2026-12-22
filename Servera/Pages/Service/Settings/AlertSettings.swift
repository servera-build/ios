import SwiftUI

/// Something to be told about (GET /services/{id}/monitors).
private struct Alert: Decodable, Sendable, Identifiable {
    let id: UUID
    let metric: String
    let comparison: String
    let threshold: Double
    let durationMinutes: Int
    let enabled: Bool
    let state: String?
    let lastValue: Double?
    let stateChangedAt: Date?
    let name: String?

    var isOn: Bool { enabled && state == "alerting" }

    /// What it watches for: "CPU above 80%". The server names a monitor the same way (monitorName).
    var watches: String {
        let n = SettingCheck.plain(threshold), more = "\(comparison == "below" ? "Fewer" : "More") than \(n)"
        return switch metric {
        case "cpu_percent": "CPU \(comparison) \(n)%"
        case "memory_mb": "Memory \(comparison) \(n) MB"
        case "memory_percent": "Memory \(comparison) \(n)%"
        case "restarts": "\(more) \(threshold == 1 ? "restart" : "restarts")"
        case "http_error_rate": "Failed requests \(comparison) \(n)%"
        case "http_p95_ms": "Response time \(comparison) \(n) ms"
        case "http_requests": "\(more) \(threshold == 1 ? "request" : "requests") a minute"
        default: "\(metric) \(comparison) \(n)"
        }
    }

    /// The name someone gave it; not one that only repeats what it watches for ("cpu_percent above 80").
    var givenName: String? {
        guard let name, !name.isEmpty, name != watches, name.wholeMatch(of: /[a-z0-9_]+ (above|below) [\d.e+-]+/) == nil else { return nil }
        return name
    }

    /// For how long: "for 5 min", or "in 30 min" for what is counted over that time.
    var span: String { "\(Metric.isWindowed(metric) ? "in" : "for") \(Format.duration(Double(durationMinutes) * 60))" }

    /// What is wrong now, with what it watches where a name stands over it.
    var note: String? {
        let parts = [givenName == nil ? nil : watches, isOn ? lastValue.map { "\(Metric.words(metric, $0)) now" } : nil,
                     isOn ? stateChangedAt.map { "began \(Format.ago($0))" } : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// What an alert can watch (monitorMetrics in internal/server/alerts.go), in the order it is offered.
private struct Metric {
    let key: String
    let label: String
    var unit: String?
    /// What exactly is measured, where the label could mean two things.
    var hint: String?
    /// What someone who adds one most likely wants to hear about.
    let usual: String
    var usualComparison = "above"
    var most: Double?

    static let all = [
        Metric(key: "cpu_percent", label: "CPU", unit: "%", hint: "Of one processor, all replicas together: two busy ones are 200%.", usual: "80"),
        Metric(key: "memory_percent", label: "Memory in %", unit: "%", hint: "Of its memory limit, or of the server’s memory without one.", usual: "90", most: 100),
        Metric(key: "memory_mb", label: "Memory in MB", unit: "MB", hint: "All replicas together.", usual: ""),
        Metric(key: "restarts", label: "Restarts", usual: "2"),
        Metric(key: "http_error_rate", label: "Failed requests", unit: "%", hint: "Those answered with a 5xx status.", usual: "5", most: 100),
        Metric(key: "http_p95_ms", label: "Response time", unit: "ms", hint: "95 of 100 requests are answered faster.", usual: "1000"),
        Metric(key: "http_requests", label: "Requests a minute", hint: "On average.", usual: "1", usualComparison: "below"),
    ]

    static func of(_ key: String) -> Metric? { all.first { $0.key == key } }

    /// Measured over its minutes; anything else has to stay past the threshold all that time.
    static func isWindowed(_ key: String) -> Bool { key == "restarts" || key.hasPrefix("http_") }

    /// What was measured, in its unit: "93%", "1.3 s".
    static func words(_ key: String, _ value: Double) -> String {
        switch key {
        case "cpu_percent", "memory_percent", "http_error_rate": Format.percent(value)
        case "memory_mb": Format.megabytes(value)
        case "restarts": Format.plural(Int(value.rounded()), "restart")
        case "http_p95_ms": Format.latency(value)
        case "http_requests": "\(Format.count(Int(value.rounded()))) a minute"
        default: SettingCheck.plain(value)
        }
    }
}

private struct AlertList: Decodable, Sendable {
    var monitors: [Alert]
    /// What the server measures, by its name.
    let metrics: JSONValue?
    /// Whether anyone is told. A server that does not know yet says nothing.
    let heard: Bool?
}

/// What someone wants to be told about this service: a number, and when it is too much.
struct AlertSettings: View {
    private struct Edited: Identifiable { let id = UUID(); let alert: Alert? }

    @Environment(ServiceSettings.self) private var settings
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @State private var list: AlertList?
    @State private var failure: String?
    @State private var edited: Edited?

    var body: some View {
        Group {
            if let list {
                Pane {
                    if !list.monitors.isEmpty, list.heard == false { nobodyHears }
                    ForEach(list.monitors) { row($0) }
                    if list.monitors.isEmpty {
                        EmptyRow("No alerts yet") {
                            if settings.canEdit { Button("Add Alert") { edited = Edited(alert: nil) }.buttonStyle(.pill(.primary, .small)) }
                        }
                    } else if settings.canEdit {
                        ActionRow("Add Alert", icon: .plus) { edited = Edited(alert: nil) }
                    }
                }
            } else if let failure {
                PageError(failure) { await load() }
            } else {
                SkeletonRows(1)
            }
        }
        .dialog(item: $edited) { edited in
            if let list {
                AlertDialog(alert: edited.alert, list: list) { saved in
                    put { if let i = $0.firstIndex(where: { $0.id == saved.id }) { $0[i] = saved } else { $0.append(saved) } }
                }
                .environment(settings)
            }
        }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func load() async {
        do { list = try await settings.client.get("\(settings.path)/monitors", query: settings.query); failure = nil } catch is CancellationError {
        } catch { if list == nil, !Task.isCancelled { failure = error.localizedDescription } }
    }

    private func put(_ change: (inout [Alert]) -> Void) {
        withAnimation(.panel) { if list != nil { change(&list!.monitors) } }
    }

    /// An alert that reaches no one looks like one that has nothing to say. Who can change that does it from here.
    private var nobodyHears: some View {
        let admin = settings.session.isAdmin
        return SettingRow("No one is told about these yet", value: admin ? "Add Channel" : settings.isAdmin ? "Add Webhook" : nil, action: admin ? { route.open(settings: .notifications) }
            : settings.isAdmin ? { route.go { $0.leaveService(); $0.projectPlace = .settings; $0.projectPane = .webhooks } } : nil)
    }

    private func row(_ alert: Alert) -> some View {
        let span = alert.enabled ? alert.span : "Paused"
        // On a phone the name needs the whole width.
        return SettingRow(alert.givenName ?? alert.watches, note: wide ? alert.note : [span, alert.note].compactMap { $0 }.joined(separator: " · "), tone: alert.isOn ? .danger : nil,
                          value: wide ? span : nil) {
            if settings.canEdit {
                RowMenu("More for \(alert.givenName ?? alert.watches)") {
                    Button("Edit…") { edited = Edited(alert: alert) }
                    Button(alert.enabled ? "Pause" : "Resume") { attempt { try await pause(alert) } }
                    Divider()
                    Button("Delete", role: .destructive) { attempt { try await delete(alert) } }
                }
            }
        }
    }

    private func attempt(_ work: @escaping @MainActor () async throws -> Void) {
        Task { do { try await work() } catch { toasts.fail(error) } }
    }

    private func pause(_ alert: Alert) async throws {
        let saved: Alert = try await settings.client.call("PATCH", "/monitors/\(alert.id.uuidString)", body: ["enabled": !alert.enabled])
        put { if let i = $0.firstIndex(where: { $0.id == saved.id }) { $0[i] = saved } }
    }

    private func delete(_ alert: Alert) async throws {
        try await settings.client.delete("/monitors/\(alert.id.uuidString)")
        put { $0.removeAll { $0.id == alert.id } }
        let settings = settings
        toasts.show("Alert deleted", action: "Put Back") {
            attempt {
                var body: [String: JSONValue] = ["metric": .string(alert.metric), "comparison": .string(alert.comparison), "threshold": .number(alert.threshold),
                                                 "durationMinutes": .number(Double(alert.durationMinutes)), "enabled": .bool(alert.enabled)]
                if let name = alert.givenName { body["name"] = .string(name) }
                let back: Alert = try await settings.client.call("POST", "\(settings.path)/monitors", query: settings.query, body: body)
                put { $0.append(back) }
            }
        }
    }
}

private struct AlertDialog: View {
    let alert: Alert?
    let list: AlertList
    let saved: (Alert) -> Void
    @State private var metric: String
    @State private var comparison: String
    @State private var threshold: String
    @State private var minutes: String
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    init(alert: Alert?, list: AlertList, saved: @escaping (Alert) -> Void) {
        self.alert = alert
        self.list = list
        self.saved = saved
        let first = Metric.all.first { list.metrics?[$0.key].isNull != true } ?? Metric.all[0]
        _metric = State(initialValue: alert?.metric ?? first.key)
        _comparison = State(initialValue: alert?.comparison ?? first.usualComparison)
        _threshold = State(initialValue: alert.map { SettingCheck.plain($0.threshold) } ?? first.usual)
        _minutes = State(initialValue: "\(alert?.durationMinutes ?? 5)")
    }

    /// A database answers no HTTP requests to count.
    private var offered: [(value: String, label: String)] {
        let all = Metric.all.filter { m in
            m.key == alert?.metric || list.metrics?[m.key].isNull != true && !(settings.isDatabase && m.key.hasPrefix("http_"))
        }.map { (value: $0.key, label: $0.label) }
        return all.contains { $0.value == metric } ? all : [(metric, metric)] + all
    }

    /// What it is now, to choose a number by.
    private var now: String? {
        guard settings.item.deployment?.status == .active else { return nil }
        switch metric {
        case "cpu_percent": return settings.item.cpuPercent.map(Format.percent)
        case "memory_mb": return settings.item.memoryMB.map(Format.megabytes)
        default: return list.monitors.first { $0.metric == metric && $0.enabled }?.lastValue.map { Metric.words(metric, $0) }
        }
    }

    var body: some View {
        let known = Metric.of(metric), check = SettingCheck.amount(upTo: known?.most), checkMinutes = SettingCheck.whole(1...1440)
        SettingForm(alert == nil ? "Add Alert" : "Edit Alert", submit: alert == nil ? "Add" : "Save",
                    ready: !threshold.isEmpty && check(threshold) == nil && checkMinutes(minutes) == nil) {
            let body = JSONValue.object(["metric": .string(metric), "comparison": .string(comparison), "threshold": .number(Double(threshold)),
                                         "durationMinutes": .number(Double(minutes) ?? 5)])
            let answer: Alert = if let alert {
                try await settings.client.call("PATCH", "/monitors/\(alert.id.uuidString)", body: body)
            } else {
                try await settings.client.call("POST", "\(settings.path)/monitors", query: settings.query, body: body)
            }
            saved(answer)
            dismiss()
        } fields: {
            FormField("Watch", hint: known?.hint) {
                PickerButton("Watch", selection: Binding(get: { metric }, set: { next in
                    metric = next
                    // Another number has another scale.
                    threshold = Metric.of(next)?.usual ?? ""
                    comparison = Metric.of(next)?.usualComparison ?? "above"
                }), options: offered, asField: true)
            }
            HStack(alignment: .top, spacing: 12) {
                FormField("Is") { PickerButton("Is", selection: $comparison, options: [("above", "Above"), ("below", "Below")], asField: true) }
                FormInput(label: "Threshold", text: $threshold, unit: known?.unit, hint: now.map { "Now \($0)" }, keys: .number, check: check)
                FormInput(label: Metric.isWindowed(metric) ? "Within" : "For", text: $minutes, prompt: "5", unit: "min", keys: .number, check: checkMinutes)
            }
        }
    }
}
