import SwiftUI

/// A database's backup schedule (UTC) and how many days backups are kept.
struct SvcBackupScheduleSettings: View {
    @Binding var draft: JSONValue
    @State private var custom = false
    @State private var started = false

    var body: some View {
        let schedule = draft["backup.schedule"].string ?? ""
        SvcSetting("Schedule",
                   detail: "How often backups are taken (UTC). More often means less to lose; frequent backups are thinned after two days to one a day.",
                   keywords: "backup cron schedule hourly daily") {
            #if os(macOS)
            // The frequency and how long to keep, side by side (a 9rem column for the days).
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    DSSelect(selection: frequency(schedule), options: svcBackupPresets.map { ($0.id, $0.label) } + [("custom", "Custom (cron)")])
                        .accessibilityLabel("Backup frequency")
                    if custom {
                        SvcTextField(placeholder: "17 3 * * *", text: $draft.text("backup.schedule"), mono: true)
                            .accessibilityLabel("Backup schedule")
                    }
                }
                SvcTextField(placeholder: "14", text: $draft.integer("backup.retentionDays"), trailing: "days")
                    .frame(width: 144)
                    .accessibilityLabel("Retention in days")
            }
            #else
            CardList {
                PickerRow(label: "Frequency", selection: Binding(get: { custom ? "custom" : svcBackupPreset(schedule) }, set: { id in
                    if id == "custom" {
                        custom = true
                    } else {
                        custom = false
                        draft["backup.schedule"] = .text(svcBackupPresets.first { $0.id == id }?.cron ?? "")
                    }
                }), options: svcBackupPresets.map { ($0.id, $0.label) } + [("custom", "Custom (cron)")])
                if custom {
                    SvcTextField(placeholder: "17 3 * * *", text: $draft.text("backup.schedule"), mono: true)
                        .accessibilityLabel("Backup schedule")
                        .padding(12)
                }
                FormRow(label: "Keep for") {
                    SvcTextField(placeholder: "14", text: $draft.integer("backup.retentionDays"), keyboard: .numberPad, trailing: "days")
                        .frame(width: 120)
                        .accessibilityLabel("Retention in days")
                }
            }
            #endif
        }
        .onAppear {
            guard !started else { return }
            started = true
            custom = svcBackupPreset(schedule) == "custom"
        }
    }

    private func frequency(_ schedule: String) -> Binding<String> {
        Binding(get: { custom ? "custom" : svcBackupPreset(schedule) }, set: { id in
            if id == "custom" {
                custom = true
            } else {
                custom = false
                draft["backup.schedule"] = .text(svcBackupPresets.first { $0.id == id }?.cron ?? "")
            }
        })
    }
}

/// Threshold alerts for a service, delivered through the project's webhooks.
struct SvcMonitorsSection: View {
    let context: ServiceContext
    @Environment(\.svcToast) private var toast
    @State private var data: Loadable<SvcMonitors> = .loading
    @State private var adding = false
    @State private var metric = "cpu_percent"
    @State private var comparison = "above"
    @State private var threshold = ""
    @State private var minutes = "5"
    @State private var busy = false
    @State private var failure: String?

    private static let units = [
        "cpu_percent": "% CPU", "memory_mb": "MB", "memory_percent": "% of memory", "restarts": "restarts",
        "http_error_rate": "% 5xx", "http_p95_ms": "ms p95", "http_requests": "req/min",
    ]

    var body: some View {
        SvcSetting("Monitors", detail: "Notify the project's webhooks when a metric crosses a threshold.",
                   keywords: "alert threshold cpu memory error rate notify webhook") {
            switch data {
            case .loading:
                SkeletonBlock(radius: Theme.card).frame(height: 44)
            case .failed(let reason):
                SvcFailure(text: reason)
            case .loaded(let d):
                #if os(macOS)
                macLoaded(d)
                #else
                if !d.monitors.isEmpty {
                    CardList {
                        ForEach(d.monitors) { m in row(m) }
                    }
                }
                if adding { form(d.metrics) } else {
                    SmallButton(title: "Monitor", systemImage: "plus") { adding = true }
                }
                #endif
            }
        }
        .task(id: context.service.id) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func row(_ m: SvcMonitor) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "bell").font(.ui.footnote).foregroundStyle(Theme.fgMuted)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(Self.units[m.metric] ?? m.metric) \(m.comparison == "below" ? "<" : ">") \(formatted(m.threshold))\(Text(" for \(m.durationMinutes)m").foregroundStyle(Theme.fgSubtle))")
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(m.state)
                        .font(.ui.caption.weight(.medium))
                        .foregroundStyle(m.state == "alerting" ? Theme.danger : Theme.success)
                    if let last = m.lastValue {
                        Text("now \(String(format: "%.1f", last))").font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fgSubtle)
                    }
                }
            }
            Spacer(minLength: 6)
            Toggle("Enabled", isOn: Binding(get: { m.enabled }, set: { on in Task { await toggle(m, on) } }))
                .labelsHidden()
                .tint(Theme.success)
            Button { Task { await delete(m) } } label: {
                Image(systemName: "trash").font(.ui.footnote).foregroundStyle(Theme.fgMuted).frame(width: 34, height: 34).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete monitor")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .contextMenu {
            Button("Delete Monitor", systemImage: "trash", role: .destructive) { Task { await delete(m) } }
        }
    }

    private func formatted(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }

    private func form(_ metrics: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PickerRow(label: "Metric", selection: $metric, options: metrics.keys.sorted().map { ($0, $0) })
            PickerRow(label: "When", selection: $comparison, options: [("above", "above"), ("below", "below")])
            HStack(spacing: 12) {
                SvcLabeledField(label: Self.units[metric] ?? "Threshold", text: $threshold, placeholder: "", keyboard: .decimalPad)
                SvcLabeledField(label: "For (min)", text: $minutes, placeholder: "5")
            }
            .padding(.horizontal, KitInset.row)
            .padding(.top, 6)
            if let description = metrics[metric] {
                Text(description).font(.ui.caption).foregroundStyle(Theme.fgSubtle).padding(.horizontal, KitInset.row).padding(.top, 6)
            }
            if let failure { SvcFailure(text: failure).padding(.horizontal, KitInset.row).padding(.top, 6) }
            HStack(spacing: 8) {
                Spacer()
                SmallButton(title: "Cancel") { adding = false }
                SmallButton(title: "Add Monitor", primary: true, busy: busy) { Task { await create() } }
                    .disabled(Double(threshold) == nil)
                    .opacity(Double(threshold) == nil ? 0.45 : 1)
            }
            .padding(12)
        }
        .padding(.top, 4)
        .svcCard(padding: 0)
    }

    #if os(macOS)
    /// MonitorsSection: the monitors in one card, a hairline between them; the form as one row of
    /// four fields (metric, when, threshold, minutes), what the metric measures under it.
    @ViewBuilder
    private func macLoaded(_ d: SvcMonitors) -> some View {
        if !d.monitors.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(d.monitors.enumerated()), id: \.element.id) { i, m in
                    macRow(m).overlay(alignment: .top) { if i > 0 { DS.border.frame(height: 1) } }
                }
            }
            .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
            .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
        }
        if adding {
            macForm(d.metrics)
        } else {
            DSButton("Monitor", variant: .outline, size: .sm, icon: .plus) { adding = true }
        }
    }

    private func macRow(_ m: SvcMonitor) -> some View {
        HStack(spacing: 8) {
            DSIcon(.bellRing, size: 14).foregroundStyle(DS.fgMuted)
            Text("\(Self.units[m.metric] ?? m.metric) \(m.comparison == "below" ? "<" : ">") \(formatted(m.threshold))\(Text(" for \(m.durationMinutes)m").foregroundStyle(DS.fgSubtle))")
                .ds(DS.Text.body)
                .foregroundStyle(DS.fg)
                .lineLimit(1)
            DSBadge(m.state, tone: m.state == "alerting" ? .danger : .success)
            if let last = m.lastValue {
                Text("now \(String(format: "%.1f", last))").ds(DS.Text.caption).monospacedDigit().foregroundStyle(DS.fgSubtle)
            }
            Spacer(minLength: 8)
            Toggle("Enabled", isOn: Binding(get: { m.enabled }, set: { on in Task { await toggle(m, on) } }))
                .toggleStyle(.ds)
                .labelsHidden()
            DSIconButton(.trash, label: "Delete monitor", size: .sm, iconSize: 14) { Task { await delete(m) } }
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 10)
        .contextMenu {
            Button("Delete Monitor", role: .destructive) { Task { await delete(m) } }
        }
    }

    private func macForm(_ metrics: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // grid-cols-[1.4fr_0.8fr_0.8fr_0.8fr]
            SvcColumns(weights: [1.4, 0.8, 0.8, 0.8], spacing: 8) {
                macField("Metric") { DSSelect(selection: $metric, options: metrics.keys.sorted().map { ($0, $0) }) }
                macField("When") { DSSelect(selection: $comparison, options: [("above", "above"), ("below", "below")]) }
                macField(Self.units[metric] ?? "Threshold") { SvcTextField(placeholder: "", text: $threshold) }
                macField("For (min)") { SvcTextField(placeholder: "5", text: $minutes) }
            }
            if let description = metrics[metric] {
                Text(description).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
            }
            if let failure { SvcFailure(text: failure) }
            HStack(spacing: 8) {
                Spacer()
                DSButton("Cancel", variant: .ghost, size: .sm) { adding = false }
                    .keyboardShortcut(.cancelAction)
                DSButton("Add Monitor", variant: .primary, size: .sm, loading: busy) { Task { await create() } }
                    .disabled(Double(threshold) == nil)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
    }

    /// Field.tsx: the label over the control.
    private func macField<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted).lineLimit(1)
            control()
        }
    }
    #endif

    private func load() async {
        do {
            data = .loaded(try await context.client.get("/services/\(context.service.id.uuidString)/monitors", query: context.query))
        } catch {
            if data.value == nil { data = .failed(error.localizedDescription) }
        }
    }

    private func create() async {
        guard let value = Double(threshold) else { return }
        busy = true
        defer { busy = false }
        do {
            let _: SvcMonitor = try await context.client.call("POST", "/services/\(context.service.id.uuidString)/monitors", query: context.query,
                                                              body: SvcCreateMonitor(metric: metric, comparison: comparison, threshold: value,
                                                                                     durationMinutes: Int(minutes).flatMap { $0 > 0 ? $0 : nil } ?? 5))
            failure = nil
            adding = false
            threshold = ""
            await load()
        } catch {
            failure = error.localizedDescription
        }
    }

    private struct Enabled: Encodable, Sendable { let enabled: Bool }

    private func toggle(_ m: SvcMonitor, _ on: Bool) async {
        if await svcRun(toast, { try await context.client.patch("/monitors/\(m.id.uuidString)", body: Enabled(enabled: on)) }) {
            await load()
        }
    }

    private func delete(_ m: SvcMonitor) async {
        if await svcRun(toast, { try await context.client.delete("/monitors/\(m.id.uuidString)") }) {
            await load()
        }
    }
}

#if os(macOS)
/// Columns sharing the width by weight, as a CSS grid of fr columns; each as tall as it needs,
/// lined up at the bottom.
struct SvcColumns: Layout {
    let weights: [CGFloat]
    var spacing: CGFloat = 8

    private func widths(_ total: CGFloat, count: Int) -> [CGFloat] {
        let w = (0..<count).map { $0 < weights.count ? weights[$0] : 1 }
        let room = max(0, total - spacing * CGFloat(max(0, count - 1)))
        let sum = w.reduce(0, +)
        return w.map { room * $0 / sum }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 600
        let ws = widths(total, count: subviews.count)
        let height = zip(subviews, ws).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, w) in zip(subviews, widths(bounds.width, count: subviews.count)) {
            let h = view.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
            view.place(at: CGPoint(x: x, y: bounds.maxY - h), proposal: ProposedViewSize(width: w, height: h))
            x += w + spacing
        }
    }
}
#endif
