import SwiftUI

/// What was deleted and can still be put back: of one project, or of all of them.
struct RecentlyDeletedDialog: View {
    var project: UUID?
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @State private var items: [DeletedList.Item]?
    @State private var failure: String?
    @State private var ending: DeletedList.Item?

    var body: some View {
        Group {
            if let ending {
                QuestionFrame("Delete \(ending.name) for Good?", text: "Its data is removed from the servers now, and nothing brings it back. Backups stay where they are.",
                              action: "Delete for Good", typing: ending.name) {
                    try await model.installation.client().delete("/deleted/\(ending.id.uuidString)")
                    await load()
                    self.ending = nil
                }
            } else {
                DialogFrame("Recently Deleted") {
                    if let items, !items.isEmpty {
                        Pane { ForEach(items) { row($0) } }.scrollsInDialog()
                    } else if items != nil || failure != nil {
                        Text(failure ?? "Nothing to put back").type(.body).foregroundStyle(.fgMuted).padding(.bottom, 8)
                    } else {
                        Spinner().foregroundStyle(.fgMuted).frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                } footer: {}
            }
        }
        .task { await load() }
    }

    private func row(_ item: DeletedList.Item) -> some View {
        let icon: Icons = switch item.kind {
        case "project": .folder
        case "environment": .layers
        case "volume": .hardDrive
        default: .box
        }
        let by = item.deletedBy.map { item.byToken == true ? " with \($0)'s token" : " by \($0)" } ?? ""
        let facts = [item.kind == "project" || project != nil ? nil : item.project, "\(Format.ago(item.deletedAt))\(by)", "until \(Format.shortDate(item.keptUntil))"]
        return Row(item.name, lead: Icon(icon).foregroundStyle(.fgMuted), note: facts.compactMap(\.self).joined(separator: " · ")) {
            WorkButton("Put Back", .secondary, .small) {
                await model.putBack(item.id, name: item.name, toasts: toasts)
                await load()
            }
            RowMenu("More for \(item.name)") {
                Button("Delete for Good…", role: .destructive) { withAnimation(.panel) { ending = item } }
            }
        }
    }

    private func load() async {
        do {
            let list: DeletedList = try await model.installation.client().get("/deleted")
            withAnimation(items == nil ? nil : .panel) { items = list.items.filter { project == nil || $0.projectId == project } }
            failure = nil
        } catch { if items == nil { failure = error.localizedDescription } }
    }
}
