import SwiftUI

/// What a preview is made from, and how long it stays awake; saved together, since a backup belongs to
/// its environment.
struct PreviewSettingsDialog: View {
    let project: ProjectModel
    let model: PreviewsModel
    let previews: Previews
    @Environment(\.dismiss) private var dismiss
    @State private var base: UUID?
    @State private var sleep: Int
    @State private var limit: Int
    /// The backup each database starts from; none, and it starts empty (ADR 0087).
    @State private var seeds: [UUID: UUID]
    @State private var databases: [Previews.Database]

    /// How many minutes its apps stay awake without a visit (ADR 0066): 0 is the server's own, 30; -1 is for ever.
    private static let naps = [15, 0, 60, 240]
    private static let limits = [1, 2, 3, 5, 10, 20]

    init(project: ProjectModel, model: PreviewsModel, previews: Previews) {
        self.project = project
        self.model = model
        self.previews = previews
        let settings = previews.settings
        _base = State(initialValue: previews.base?.id)
        _sleep = State(initialValue: settings.sleepMinutes == 30 ? 0 : settings.sleepMinutes ?? 0)
        _limit = State(initialValue: settings.limit ?? 5)
        _seeds = State(initialValue: Dictionary((settings.seeds ?? []).map { ($0.serviceId, $0.backupId) }, uniquingKeysWith: { $1 }))
        _databases = State(initialValue: previews.databases ?? [])
    }

    var body: some View {
        let bases = project.environments.filter { $0.preview == nil }
        DialogFrame("Each Preview") {
            VStack(alignment: .leading, spacing: 20) {
                if bases.count > 1 {
                    FormField("Copied from") {
                        PickerButton("Copied from", selection: Binding { base } set: { next in
                            guard next != base else { return }
                            base = next
                            // A backup is of one environment's database.
                            seeds = [:]
                        }, options: bases.map { (Optional($0.id), $0.name) }, asField: true)
                    }
                }
                if let base {
                    ForEach(databases) { database in
                        DataField(project: project, environment: base, database: database, chosen: $seeds[database.id]).id("\(base) \(database.id)")
                    }
                }
                if databases.contains(where: { seeds[$0.id] != nil }) {
                    Text("The code of every pull request can read this data, except those from forks.").type(.caption).foregroundStyle(.fgSubtle)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, -12)
                }
                HStack(alignment: .top, spacing: 12) {
                    FormField("Sleep after") { PickerButton("Sleep after", selection: $sleep, options: naps, asField: true) }
                    FormField("At most") {
                        PickerButton("At most", selection: $limit, options: Set(Self.limits + [limit]).sorted().map { ($0, "\($0) at once") }, asField: true)
                    }
                }
            }
            .scrollsInDialog()
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Save", .primary) { try await save() }
        }
        .task(id: base) { await readDatabases() }
    }

    /// The choices, with one of its own for a value that was set elsewhere.
    private var naps: [(value: Int, label: String)] {
        let own = sleep > 0 && !Self.naps.contains(sleep) ? [sleep] : []
        return (Self.naps + own).sorted { ($0 == 0 ? 30 : $0) < ($1 == 0 ? 30 : $1) }.map { m in
            let minutes = m == 0 ? 30 : m
            return (m, minutes % 60 == 0 ? Format.plural(minutes / 60, "hour") : Format.plural(minutes, "minute"))
        } + [(-1, "Never")]
    }

    /// The databases of an environment that a preview could start with data.
    private func readDatabases() async {
        guard let base else { return }
        guard base != previews.base?.id else { databases = previews.databases ?? []; return }
        databases = []
        struct Canvas: Decodable, Sendable {
            struct Item: Decodable, Sendable { let service: Service }
            struct Service: Decodable, Sendable { let id: UUID; let name: String; let database: Engine?; let standbyOf: UUID? }
            struct Engine: Decodable, Sendable { let engine: String }
            let services: [Item]
        }
        guard let canvas: Canvas = try? await project.client.get("/projects/\(project.id.uuidString)/canvas", query: ["environment": base.uuidString]), base == self.base else { return }
        // The server knows how to restore every engine but Redis.
        withAnimation(.surface) {
            databases = canvas.services.map(\.service).filter { $0.database.map { $0.engine != "redis" } ?? false && $0.standbyOf == nil }.map { .init(id: $0.id, name: $0.name) }
        }
    }

    private func save() async throws {
        let chosen = databases.compactMap { d in seeds[d.id].map { Previews.Seed(serviceId: d.id, backupId: $0) } }
        // An older installation does not know of backups here, and refuses what it does not know.
        let knows = previews.databases != nil
        try await model.set(.init(enabled: previews.settings.enabled, baseEnvironmentId: base, limit: limit, sleepMinutes: sleep, seeds: knows ? chosen : nil), project)
        dismiss()
    }
}

/// Which backup a database of every preview starts from.
private struct DataField: View {
    let project: ProjectModel
    let environment: UUID
    let database: Previews.Database
    @Binding var chosen: UUID?
    @State private var backups: [Backup]?

    private struct Backup: Decodable, Sendable {
        let id: UUID
        let kind: String
        let status: String
        let createdAt: Date
        let sizeBytes: Int64?
    }

    var body: some View {
        FormField("Data in \(database.name)") { PickerButton("Data in \(database.name)", selection: $chosen, options: options, asField: true) }
            .task {
                let all: [Backup]? = try? await project.client.get("/services/\(database.id.uuidString)/backups", query: ["environment": environment.uuidString])
                backups = all?.filter { $0.kind == "logical" && $0.status == "succeeded" }
            }
    }

    private var options: [(value: UUID?, label: String)] {
        var list: [(value: UUID?, label: String)] = [(nil, backups?.isEmpty == true ? "None, it has no backup yet" : "None")]
        // The chosen one stays a choice while the list is on its way, and when it is gone.
        if let chosen, !(backups ?? []).contains(where: { $0.id == chosen }) {
            let seed = database.seed.flatMap { $0.missing == true ? nil : $0 }
            list.append((chosen, seed?.createdAt.map { named($0, seed?.sizeBytes) } ?? "A backup that is gone"))
        }
        return list + (backups ?? []).map { ($0.id, named($0.createdAt, $0.sizeBytes)) }
    }

    private func named(_ date: Date, _ size: Int64?) -> String {
        size.map { "\(Format.dayTime(date)) · \(Format.bytes(Double($0)))" } ?? Format.dayTime(date)
    }
}
