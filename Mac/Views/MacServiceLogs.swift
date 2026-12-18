import SwiftUI

/// The panel's Logs on the Mac (LogsTab.tsx): what the service prints, and, for an app with a
/// domain, what it is asked: its HTTP requests through the edge.
struct MacServiceLogs: View {
    let context: ServiceContext
    @State private var view = "output"

    private var hasHTTP: Bool { context.service.kind != "database" && !(context.item.domains ?? []).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if hasHTTP {
                Picker("Log kind", selection: $view) {
                    Text("Output").tag("output")
                    Text("HTTP").tag("http")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            if view == "http", hasHTTP {
                MacHTTPLog(context: context)
            } else {
                LogsTab(context: context)
            }
        }
    }
}

/// The last 200 requests (GET /services/:id/http-logs): time, method, path, status and duration,
/// the user agent on hover, filtered by path, method or status, refreshed every five seconds.
struct MacHTTPLog: View {
    let context: ServiceContext
    @State private var entries: [Entry]?
    @State private var failure: String?
    @State private var filter = ""

    struct Entry: Decodable, Sendable {
        let ts: Date
        let host: String?
        let method: String
        let path: String
        let status: Int
        let durationMs: Double
        let userAgent: String?
    }

    private struct Answer: Decodable, Sendable { let entries: [Entry] }

    private var rows: [Entry] {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return entries ?? [] }
        return (entries ?? []).filter { "\($0.method) \($0.path) \($0.status) \($0.host ?? "")".lowercased().contains(needle) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgSubtle)
                TextField("Filter by path, method or status", text: $filter)
                    .foregroundStyle(Theme.fg)
            }
            .font(.subheadline)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))

            Group {
                if let entries {
                    let rows = self.rows
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                            Section {
                                ForEach(Array(rows.enumerated()), id: \.offset) { _, e in row(e) }
                                if rows.isEmpty {
                                    Text(filter.isEmpty || entries.isEmpty ? "No requests yet." : "No requests match “\(filter)”.")
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.fgMuted)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 48)
                                }
                            } header: {
                                header
                            }
                        }
                    }
                } else if let failure {
                    ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", { Task { await load() } }))
                } else {
                    SkeletonRows(rows: 6).padding(12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.bgSubtle, in: .rect(cornerRadius: Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))

            Text(rows.isEmpty ? "Refreshes every 5 s" : "Latest \(rows.count) \(rows.count == 1 ? "request" : "requests") · refreshes every 5 s")
                .font(.caption)
                .foregroundStyle(Theme.fgMuted)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .task(id: context.service.id) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Time").frame(width: 64, alignment: .leading)
            Text("Method").frame(width: 54, alignment: .leading)
            Text("Path").frame(maxWidth: .infinity, alignment: .leading)
            Text("Status").frame(width: 44, alignment: .trailing)
            Text("Duration").frame(width: 70, alignment: .trailing)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(Theme.fgSubtle)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Theme.bgSubtle.opacity(0.95))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private func row(_ e: Entry) -> some View {
        HStack(spacing: 10) {
            Text(Clock.time(e.ts, seconds: true)).foregroundStyle(Theme.fgSubtle).frame(width: 64, alignment: .leading)
            Text(e.method).foregroundStyle(Theme.fgMuted).frame(width: 54, alignment: .leading)
            Text(e.path).foregroundStyle(Theme.fg).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Text("\(e.status)")
                .foregroundStyle(e.status >= 500 ? Theme.danger : e.status >= 400 ? Theme.warning : Theme.success)
                .frame(width: 44, alignment: .trailing)
            Text("\(e.durationMs.formatted(.number.precision(.fractionLength(0...1)))) ms")
                .foregroundStyle(Theme.fgMuted)
                .frame(width: 70, alignment: .trailing)
        }
        .font(.caption.monospaced())
        .monospacedDigit()
        .padding(.horizontal, 12)
        .frame(height: 24)
        .help(e.userAgent ?? "")
    }

    private func load() async {
        do {
            let answer: Answer = try await context.client.get("/services/\(context.service.id.uuidString)/http-logs",
                                                              query: context.query.merging(["limit": "200"]) { $1 })
            entries = answer.entries
            failure = nil
        } catch is CancellationError {
        } catch {
            if entries == nil { failure = error.localizedDescription }
        }
    }
}

/// Where a deployment in flight is (Steps in DeploymentsTab.tsx): the steps it goes through, the
/// current one in full colour.
struct MacDeploySteps: View {
    let deployment: Deployment

    var body: some View {
        let steps = deployment.status == .waiting ? ["Waiting for CI", "Building", "Deploying"] : ["Queued", "Building", "Deploying"]
        let current = deployment.status == .deploying ? 2 : deployment.status == .building ? 1 : 0
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                if index > 0 {
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.fgSubtle)
                }
                Text(step)
                    .fontWeight(index == current ? .medium : .regular)
                    .foregroundStyle(index < current ? Theme.fgMuted : index == current ? Theme.fg : Theme.fgSubtle)
            }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}
