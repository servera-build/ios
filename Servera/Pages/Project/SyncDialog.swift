import SwiftUI

/// Sync (ADR 0057): what differs between another environment and the one in view, and copying what is
/// chosen into this one. Nothing is deployed: the copies wait here, like any edit.
struct SyncDialog: View {
    let project: ProjectModel
    /// Kept while it is open; it starts with the first.
    @State private var picked: UUID?
    @State private var parts: [SyncPart]?
    /// The environment `parts` was read from.
    @State private var read: UUID?
    @State private var failure: String?
    @State private var refused: String?
    /// The choice starts from the server's suggestion, and is kept for each environment copied from.
    @State private var chosenBy: [UUID: Set<String>] = [:]
    @Environment(\.dismiss) private var dismiss
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    /// The project's own environments, then its previews.
    private var sources: [ProjEnvironment] {
        let others = project.environments.filter { $0.id != project.environmentID }
        return others.filter { $0.preview == nil } + others.filter { $0.preview != nil }
    }

    private var source: ProjEnvironment? { sources.first { $0.id == picked } ?? sources.first }
    private var may: Bool { session.role != "viewer" }

    var body: some View {
        let all = parts ?? [], chosen = source.flatMap { chosenBy[$0.id] } ?? SyncPart.suggested(all)
        let count = all.reduce(0) { $0 + $1.taken(chosen).count }
        let reading = read != source?.id
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                title.frame(minHeight: 28)
                Spacer(minLength: 0)
                IconButton(.x, "Close", size: 20) { dismiss() }.keyboardShortcut(.cancelAction).padding(.top, -6).padding(.trailing, -8)
            }
            .padding(.bottom, 20)
            DialogScroll { content(all, chosen: chosen, reading: reading) }
            if may, !all.isEmpty {
                if let refused { Text(refused).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).padding(.top, 16) }
                DialogActions {
                    Text("Nothing is deployed yet").type(.caption).foregroundStyle(.fgMuted).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                    Button("Cancel") { dismiss() }.dialogButton()
                    WorkButton("Copy \(count == 0 ? "Changes" : Format.plural(count, "Change"))", .primary) { await copy(all, chosen) }
                        .dialogButton()
                        .keyboardShortcut(.defaultAction)
                        .disabled(count == 0 || reading)
                }
                .padding(.top, 24)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: source?.id) { await compare() }
    }

    // MARK: Parts

    /// The title says where it is copied from. With more than one to choose from, pressing it shows them.
    private var title: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) { words; from }
            VStack(alignment: .leading, spacing: 2) { words; from }
        }
    }

    private var words: some View {
        Text("Sync \(project.environment?.short ?? "")\(source == nil ? "" : " from")").type(.title, .semibold).foregroundStyle(.fg).lineLimit(1).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var from: some View {
        if let source {
            if sources.count == 1 { Text(source.short).type(.title, .semibold).foregroundStyle(.fg).lineLimit(1) } else {
                Menu {
                    Picker("Copy from", selection: Binding(get: { source.id }, set: { picked = $0 })) { ForEach(sources) { Text($0.label).tag($0.id) } }
                        .pickerStyle(.inline).labelsHidden()
                } label: {
                    HStack(spacing: 4) {
                        Text(source.short).type(.title, .semibold).foregroundStyle(.fg).lineLimit(1)
                        Icon(.chevronDown, size: 16).foregroundStyle(.fgSubtle)
                    }
                    .padding(.horizontal, 6)
                    .contentShape(.rect)
                }
                .menuIndicator(.hidden)
                .menuStyle(.button)
                .buttonStyle(NamePress())
                .padding(.horizontal, -6)
                .fixedSize()
                .accessibilityLabel("Copy from \(source.label)")
            }
        }
    }

    private struct NamePress: ButtonStyle {
        @State private var hovered = false
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: Corner.xs, style: .continuous).fill(.surface2).opacity(hovered || configuration.isPressed ? 1 : 0))
                .onHover { hovered = $0 }
        }
    }

    @ViewBuilder
    private func content(_ all: [SyncPart], chosen: Set<String>, reading: Bool) -> some View {
        if source == nil {
            Text("There is no other environment to copy from.").type(.body).foregroundStyle(.fgMuted)
        } else if let failure {
            PageError(failure) { self.failure = nil; await compare() }
        } else if parts == nil {
            SkeletonRows(4)
        } else {
            Group {
                if all.isEmpty { Text("There is nothing to copy.").type(.body).foregroundStyle(.fgMuted).frame(maxWidth: .infinity, alignment: .leading) } else {
                    VStack(alignment: .leading, spacing: 28) {
                        ForEach(all) { part in SyncPartView(part: part, chosen: chosen, choose: may ? { next in source.map { chosenBy[$0.id] = next } } : nil) }
                    }
                }
            }
            // The list stays, dimmed, while the one of another environment is read.
            .opacity(reading ? 0.4 : 1)
            .allowsHitTesting(!reading)
            .animation(.surface, value: reading)
        }
    }

    // MARK: Doing

    private func compare() async {
        guard let source, let to = project.environmentID else { return }
        do {
            let answer: SyncComparison = try await project.client.get("/projects/\(project.id.uuidString.lowercased())/environments/compare", query: ["from": source.id.uuidString.lowercased(), "to": to.uuidString.lowercased()])
            guard source.id == self.source?.id else { return }
            parts = SyncPart.of(answer)
            read = source.id
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { failure = error.localizedDescription }
    }

    private func copy(_ all: [SyncPart], _ chosen: Set<String>) async {
        struct Service: Encodable, Sendable { let serviceId: UUID, paths: [String], keys: [String] }
        struct Body: Encodable, Sendable { let from: UUID, to: UUID, services: [Service], shared: [String] }
        struct Answer: Decodable, Sendable { let copied: Int }
        guard let source, let to = project.environment else { return }
        refused = nil
        let taken = all.map { (part: $0, rows: $0.taken(chosen)) }.filter { !$0.rows.isEmpty }
        let body = Body(from: source.id, to: to.id,
                        services: taken.compactMap { t in t.part.service.map { Service(serviceId: $0, paths: t.rows.compactMap(\.path), keys: t.rows.compactMap(\.key)) } },
                        shared: taken.filter { $0.part.service == nil }.flatMap { $0.rows.compactMap(\.key) })
        do {
            let answer: Answer = try await project.client.call("POST", "/projects/\(project.id.uuidString.lowercased())/environments/sync", body: body)
            dismiss()
            await project.loadServices()
            // On the map the copies show by themselves, as what waits for a deploy; anywhere else it is said.
            if route.place.projectPlace != .services || route.place.service != nil {
                let id = to.id, back = route
                toasts.show("\(Format.plural(answer.copied, "change")) copied to \(to.short)", action: "Show") { back.open(project: project.id, environment: id) }
            }
        } catch {
            let changed = (error as? APIError)?.status == 409
            withAnimation(.surface) { refused = changed ? "Something changed meanwhile. Look at the list again." : error.localizedDescription }
            // Something no longer differs: the list is read again.
            await compare()
        }
    }
}

private extension ProjEnvironment {
    /// In a sentence: a preview by its pull request's number.
    var short: String { preview.map { "#\($0.number)" } ?? name }
}

// MARK: - A service and what differs in it

private struct SyncPartView: View {
    let part: SyncPart
    let chosen: Set<String>
    /// Without it the list can only be read.
    let choose: ((Set<String>) -> Void)?

    var body: some View {
        let mine = part.rows.filter { !$0.sealed }, taken = part.taken(chosen).count
        VStack(alignment: .leading, spacing: 0) {
            if let choose, !mine.isEmpty {
                Button { choose(taken == mine.count ? chosen.subtracting(mine.map(\.id)) : chosen.union(mine.map(\.id))) } label: {
                    HStack(spacing: 12) {
                        TakeMark(on: taken == mine.count, mixed: taken > 0 && taken < mine.count)
                        name
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isToggle)
                .accessibilityValue(taken == 0 ? "Off" : taken == mine.count ? "On" : "Mixed")
            } else { name.padding(.leading, inset) }
            VStack(spacing: 0) {
                ForEach(part.rows) { row in
                    if row.id != part.rows.first?.id { Hairline() }
                    line(row)
                }
            }
            .padding(.leading, inset)
        }
        .animation(.surface, value: chosen)
    }

    private var inset: CGFloat { choose == nil ? 0 : 32 }

    private var name: some View {
        Text(part.name).type(.lead, .semibold).foregroundStyle(.fg).lineLimit(1).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
    }

    @ViewBuilder
    private func line(_ row: SyncRow) -> some View {
        if let choose, !row.sealed {
            let on = chosen.contains(row.id)
            Button { choose(chosen.symmetricDifference([row.id])) } label: {
                HStack(alignment: .top, spacing: 12) {
                    TakeMark(on: on, mixed: false).padding(.top, 12)
                    says(row)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(on ? "On" : "Off")
            .sensoryFeedback(.selection, trigger: on)
        } else {
            says(row).padding(.leading, inset)
        }
    }

    /// What it is, and what copying does to it; under each other where they are long.
    private func says(_ row: SyncRow) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                title(row).fixedSize()
                Spacer(minLength: 0)
                value(row).fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) { title(row); value(row) }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: Size.target, alignment: .leading)
        .multilineTextAlignment(.leading)
    }

    private func title(_ row: SyncRow) -> some View {
        Text(row.name).type(row.key == nil ? .body : .caption, mono: row.key != nil).foregroundStyle(row.sealed ? .fgMuted : .fg)
    }

    /// "1 → 3": what this environment has, then what it would get.
    @ViewBuilder
    private func value(_ row: SyncRow) -> some View {
        if let word = row.word { Text(word).type(row.sealed ? .caption : .body).foregroundStyle(.fgMuted) } else {
            let mono = row.code
            Text("\(Text("\(row.now ?? "Not set") → ").foregroundStyle(.fgMuted))\(Text(row.next ?? "Not set").foregroundStyle(row.next == nil ? .fgMuted : .fg))")
                .type(mono ? .caption : .body, mono: mono)
        }
    }
}

// MARK: - What the server compared

/// GET /projects/{id}/environments/compare
private struct SyncComparison: Decodable, Sendable {
    struct Setting: Decodable, Sendable { let path: String; let from: JSONValue?; let to: JSONValue?; let suggested: Bool }
    struct Variable: Decodable, Sendable { let key: String; let change: String; let sealed: Bool?; let suggested: Bool }
    struct Service: Decodable, Sendable { let serviceId: UUID; let name: String; let settings: [Setting]; let variables: [Variable] }
    let services: [Service]
    let shared: [Variable]
}

private struct SyncRow: Identifiable {
    let id: String
    let name: String
    /// What the server calls it: a setting's path or a variable's key.
    var path: String?
    var key: String?
    /// What copying does, where there are no values to show: variables are secrets.
    var word: String?
    var now: String?
    var next: String?
    var code = false
    /// Its value cannot be read, so it cannot be copied either.
    var sealed = false
    let suggested: Bool
}

/// One service, or the variables all of them share.
private struct SyncPart: Identifiable {
    let service: UUID?
    let name: String
    let rows: [SyncRow]
    var id: String { service?.uuidString ?? "shared" }

    func taken(_ chosen: Set<String>) -> [SyncRow] { rows.filter { !$0.sealed && chosen.contains($0.id) } }

    static func suggested(_ parts: [SyncPart]) -> Set<String> { Set(parts.flatMap(\.rows).filter { $0.suggested && !$0.sealed }.map(\.id)) }

    static func of(_ c: SyncComparison) -> [SyncPart] {
        func variables(_ id: String, _ list: [SyncComparison.Variable]) -> [SyncRow] {
            list.map { v in
                let sealed = v.sealed == true
                let word = ["added": "Added", "changed": "Edited", "removed": "Removed"][v.change] ?? v.change
                return SyncRow(id: "\(id)/key/\(v.key)", name: v.key, key: v.key, word: sealed ? "Sealed, add it by hand" : word, sealed: sealed, suggested: v.suggested)
            }
        }
        let services = c.services.map { s in
            let id = s.serviceId.uuidString
            return SyncPart(service: s.serviceId, name: s.name, rows: s.settings.map { d in
                // A function's code is known here by its fingerprint only.
                d.path == "source.bundle" ? SyncRow(id: "\(id)/path/\(d.path)", name: SettingWords.label(d.path), path: d.path, word: "Edited", suggested: d.suggested)
                    : SyncRow(id: "\(id)/path/\(d.path)", name: SettingWords.label(d.path), path: d.path, now: SettingWords.value(d.path, d.to), next: SettingWords.value(d.path, d.from),
                              code: SettingWords.code.contains(d.path), suggested: d.suggested)
            } + variables(id, s.variables))
        }
        return (services + [SyncPart(service: nil, name: "Shared Variables", rows: variables("shared", c.shared))]).filter { !$0.rows.isEmpty }
    }
}

/// A setting's path and its value, as the dashboard's lib/changes.ts says them.
private enum SettingWords {
    static func label(_ path: String) -> String { labels[path] ?? path }

    private static let labels = [
        "source.type": "Source", "source.repo": "Repository", "source.branch": "Branch", "source.rootDir": "Root directory", "source.watchPaths": "Watch paths",
        "source.autoDeploy": "Deploy on push", "source.waitForCI": "Wait for checks", "source.image": "Image", "build.builder": "Builder",
        "build.dockerfilePath": "Dockerfile path", "build.buildCommand": "Build command", "build.staticDir": "Directory to serve", "build.spaFallback": "Single-page app",
        "deploy.startCommand": "Start command", "deploy.user": "User", "deploy.workingDir": "Working directory", "deploy.shmSizeMB": "Shared memory",
        "deploy.preDeployCommand": "Pre-deploy command", "deploy.healthcheckPath": "Health check path", "deploy.healthcheckTimeout": "Health check timeout",
        "deploy.healthcheckCommand": "Health check command", "deploy.liveness": "Keep checking", "deploy.restartPolicy": "Restart policy",
        "deploy.maxRestarts": "Maximum restarts", "deploy.replicas": "Replicas", "deploy.cronSchedule": "Cron schedule", "deploy.resources.cpus": "CPU limit",
        "deploy.resources.memoryMB": "Memory limit", "deploy.drainSeconds": "Draining", "deploy.overlapSeconds": "Overlap", "networking.port": "Port",
        "networking.aliases": "Private names", "source.runtime": "Runtime", "source.runtimeVersion": "Runtime version", "source.mode": "Runs", "source.bundle": "Code",
        "deploy.scale.minInstances": "Always running", "deploy.scale.maxInstances": "At most", "deploy.scale.concurrency": "Requests per instance",
        "deploy.scale.pauseAfterSeconds": "Pause after", "deploy.scale.stopAfterSeconds": "Stop after", "deploy.scale.timeoutSeconds": "Request timeout",
    ]
    private static let units = [
        "deploy.shmSizeMB": " MB", "deploy.healthcheckTimeout": " s", "deploy.drainSeconds": " s", "deploy.overlapSeconds": " s", "deploy.resources.memoryMB": " MB",
        "deploy.resources.cpus": " vCPU", "deploy.scale.pauseAfterSeconds": " s", "deploy.scale.stopAfterSeconds": " s", "deploy.scale.timeoutSeconds": " s",
    ]
    /// Commands, paths and images: read character by character.
    static let code: Set = [
        "source.rootDir", "source.watchPaths", "source.image", "build.dockerfilePath", "build.buildCommand", "build.staticDir", "deploy.startCommand", "deploy.workingDir",
        "deploy.preDeployCommand", "deploy.healthcheckPath", "deploy.healthcheckCommand", "deploy.cronSchedule",
    ]
    /// The server sends an unset one as null, which for them means off.
    private static let switches: Set = ["source.autoDeploy", "source.waitForCI", "build.spaFallback", "deploy.liveness"]

    /// Nil when it is not set.
    static func value(_ path: String, _ value: JSONValue?) -> String? {
        if switches.contains(path) { return value == .bool(true) ? "on" : "off" }
        switch value ?? .null {
        case .null: return nil
        case .string(let s): return s.isEmpty ? nil : s
        case .bool(let b): return b ? "on" : "off"
        case .number(let n): return (n == n.rounded() ? String(Int(n)) : String(n)) + (units[path] ?? "")
        case .array(let a): return a.isEmpty ? nil : a.map { $0.string ?? "\($0)" }.joined(separator: ", ")
        case .object: return (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) }
        }
    }
}
