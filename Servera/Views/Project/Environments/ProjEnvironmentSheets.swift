import SwiftUI

/// Sync (SyncEnvironmentDialog.tsx, ADR 0057): what differs between another environment and this
/// one, and copying what is chosen into this one. Nothing is deployed: the copies wait for review.
struct ProjSyncEnvironmentSheet: View {
    let context: ProjectContext
    let environments: [ProjEnvironment]
    let target: ProjEnvironment
    @State private var from: UUID?
    @State private var comparison: Loadable<ProjComparison> = .loading
    /// What is chosen, per source: it starts from the server's suggestion for each comparison.
    @State private var chosenBy: [UUID: Set<String>] = [:]
    @State private var busy = false
    @State private var failure: String?
    @State private var copied: Int?
    @Environment(\.dismiss) private var dismiss

    private var sources: [ProjEnvironment] {
        environments.filter { $0.id != target.id && $0.preview == nil } + environments.filter { $0.id != target.id && $0.preview != nil }
    }

    private var chosen: Set<String> {
        if let from, let set = chosenBy[from] { return set }
        return comparison.value.map(Self.suggested) ?? []
    }

    private var empty: Bool { comparison.value.map { $0.services.isEmpty && $0.shared.isEmpty } ?? false }

    var body: some View {
        ProjFormSheet(title: "Sync \(target.name)", detail: "Nothing is deployed until you deploy it here.",
                      action: chosen.isEmpty ? "Copy" : "Copy \(projPlural(chosen.count, "Change"))",
                      enabled: !chosen.isEmpty && comparison.value != nil && !empty, busy: busy, failure: failure, run: submit) {
            if sources.isEmpty {
                ProjEmpty(text: "This project has no other environment to copy from.")
            } else {
                ProjMenuField(label: "From", selection: $from, options: sources.map { (Optional($0.id), $0.label) })
                switch comparison {
                case .loading:
                    OldSkeletonRows(rows: 3)
                case .failed(let reason):
                    Text(reason).font(.ui.subheadline).foregroundStyle(Theme.danger)
                case .loaded(let data):
                    if empty {
                        ProjEmpty(text: "\(target.name) already has the settings and variables of \(sources.first { $0.id == from }?.name ?? "it").")
                    } else {
                        ForEach(data.services, id: \.serviceId) { s in
                            PaneSection(s.name) {
                                CardList {
                                    ForEach(s.settings, id: \.path) { d in
                                        choiceRow(id: Self.settingID(s.serviceId, d.path), title: Text(ProjSetting.label(d.path))) { values(d) }
                                    }
                                    ForEach(s.variables, id: \.key) { v in variableRow(v, id: Self.variableID(s.serviceId, v.key)) }
                                }
                            }
                        }
                        if !data.shared.isEmpty {
                            PaneSection("Shared variables") {
                                CardList {
                                    ForEach(data.shared, id: \.key) { v in variableRow(v, id: Self.sharedID(v.key)) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { if from == nil { from = sources.first?.id } }
        .task(id: from) { await compare() }
        .alert("\(projPlural(copied ?? 0, "change")) copied to \(target.name)", isPresented: Binding(present: $copied)) {
            Button("OK") { dismiss() }
        } message: {
            Text("Review and deploy them from the bar over the canvas.")
        }
    }

    // A chosen item: "s:<serviceId>:<path>", "v:<serviceId>:<key>" or "sh:<key>".
    private static func settingID(_ sid: UUID, _ path: String) -> String { "s:\(sid.uuidString):\(path)" }
    private static func variableID(_ sid: UUID, _ key: String) -> String { "v:\(sid.uuidString):\(key)" }
    private static func sharedID(_ key: String) -> String { "sh:\(key)" }

    /// What is chosen at first: what the server suggests (not the branch, replicas, a changed value…).
    private static func suggested(_ c: ProjComparison) -> Set<String> {
        var out = Set<String>()
        for s in c.services {
            for d in s.settings where d.suggested { out.insert(settingID(s.serviceId, d.path)) }
            for v in s.variables where v.suggested { out.insert(variableID(s.serviceId, v.key)) }
        }
        for v in c.shared where v.suggested { out.insert(sharedID(v.key)) }
        return out
    }

    private func toggle(_ id: String) {
        guard let from else { return }
        var next = chosen
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        chosenBy[from] = next
    }

    private func choiceRow<Change: View>(id: String, title: Text, disabled: Bool = false, @ViewBuilder change: () -> Change) -> some View {
        Button { if !disabled { toggle(id) } } label: {
            HStack(spacing: 12) {
                if disabled {
                    Color.clear.frame(width: 22, height: 22)
                } else {
                    ProjCheck(on: chosen.contains(id))
                }
                title.font(.ui.subheadline).foregroundStyle(disabled ? Theme.fgMuted : Theme.fg).lineLimit(1)
                Spacer(minLength: 8)
                change()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(chosen.contains(id) ? .isSelected : [])
    }

    /// This environment's value, then the one it would get.
    private func values(_ d: ProjComparison.Setting) -> some View {
        let now = ProjSetting.value(d.path, d.to)
        let next = ProjSetting.value(d.path, d.from)
        return HStack(spacing: 5) {
            value(now, next: false)
            Text("→").foregroundStyle(Theme.fgSubtle).accessibilityLabel("to")
            value(next, next: true)
        }
        .font(.ui.caption.monospaced())
        .frame(maxWidth: 200, alignment: .trailing)
    }

    @ViewBuilder
    private func value(_ v: String?, next: Bool) -> some View {
        if let v {
            Text(v).foregroundStyle(next ? Theme.fg : Theme.fgMuted).strikethrough(!next).lineLimit(1).truncationMode(.middle)
        } else {
            Text("not set").font(.ui.caption.italic()).foregroundStyle(Theme.fgSubtle)
        }
    }

    private func variableRow(_ v: ProjComparison.Variable, id: String) -> some View {
        choiceRow(id: id, title: Text(v.key).font(.ui.caption.monospaced()), disabled: v.sealed == true) {
            if v.sealed == true {
                Label("sealed, set it here", systemImage: "lock")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
                    .accessibilityHint("A sealed value is never copied: set it in this environment.")
            } else {
                Text(["added": "added", "changed": "new value", "removed": "removed"][v.change] ?? v.change)
                    .font(.ui.caption)
                    .foregroundStyle(v.change == "removed" ? Theme.danger : v.change == "added" ? Theme.success : Theme.fgMuted)
            }
        }
    }

    private func compare() async {
        guard let from else { return }
        comparison = .loading
        do {
            comparison = .loaded(try await context.client.get("/projects/\(context.project.id.uuidString)/environments/compare",
                                                              query: ["from": from.uuidString, "to": target.id.uuidString]))
        } catch {
            comparison = .failed(error.localizedDescription)
        }
    }

    private struct SyncBody: Encodable, Sendable {
        struct Service: Encodable, Sendable {
            let serviceId: UUID
            let paths: [String]
            let keys: [String]
        }
        let from: UUID
        let to: UUID
        let services: [Service]
        let shared: [String]
    }

    private struct Copied: Decodable, Sendable { let copied: Int }

    private func submit() {
        guard let from, let data = comparison.value, !chosen.isEmpty else { return }
        let set = chosen
        let services = data.services.map { s in
            SyncBody.Service(serviceId: s.serviceId,
                             paths: s.settings.filter { set.contains(Self.settingID(s.serviceId, $0.path)) }.map(\.path),
                             keys: s.variables.filter { set.contains(Self.variableID(s.serviceId, $0.key)) }.map(\.key))
        }.filter { !$0.paths.isEmpty || !$0.keys.isEmpty }
        let shared = data.shared.filter { set.contains(Self.sharedID($0.key)) }.map(\.key)
        Task {
            busy = true
            defer { busy = false }
            do {
                let answer: Copied = try await context.client.call("POST", "/projects/\(context.project.id.uuidString)/environments/sync",
                                                                   body: SyncBody(from: from, to: target.id, services: services, shared: shared))
                copied = answer.copied
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
