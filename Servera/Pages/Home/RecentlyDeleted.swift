import SwiftUI

/// What was deleted and is still kept (docs/design.md, "Deleting"): each with its way back.
struct RecentlyDeletedDialog: View {
    /// Only what was deleted in this one.
    var project: UUID?
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var ending: DeletedList.Item?
    /// The one that is on its way back.
    @State private var returning: UUID?
    @State private var asked = false

    var body: some View {
        let items = self.items
        DialogFrame("Recently Deleted") {
            if !items.isEmpty {
                let rows = VStack(spacing: 0) {
                    ForEach(items) { item in
                        DeletedRow(item: item, named: project == nil, returning: returning == item.id, locked: returning != nil, putBack: { putBack(item) }, end: { ending = item })
                    }
                }
                #if os(macOS)
                // A sheet on a Mac does not scroll by itself.
                UpTo(height: 410) { ScrollView { rows.padding(.bottom, 18) }.scrollBounceBehavior(.basedOnSize) }.padding(.top, -6).padding(.bottom, -24)
                #else
                rows.padding(.vertical, -6)
                #endif
            } else if asked, model.deleted == nil, let failure = model.deletedFailure {
                PageError(failure) { await model.loadDeleted() }
            } else if asked {
                Text("Nothing to put back").type(.body).foregroundStyle(.fgMuted)
            } else {
                Spinner().foregroundStyle(.fgSubtle).frame(height: Size.row)
            }
        }
        .task { await model.loadDeleted(); asked = true }
        .dialog(item: $ending, size: .small) { item in
            QuestionFrame("Delete \(item.name) for good?", text: "Its data is removed now and cannot be brought back. Backups stay.",
                          action: "Delete for Good", typing: item.name) {
                try await model.installation.client().delete("/deleted/\(item.id.uuidString)")
                ending = nil
                toasts.show("\(item.name) is gone for good", tone: .neutral)
                await model.loadDeleted()
                leaveWhenEmpty()
            }
        }
    }

    private var items: [DeletedList.Item] { (model.deleted?.items ?? []).filter { project == nil || $0.projectId == project } }

    private func putBack(_ item: DeletedList.Item) {
        returning = item.id
        Task {
            await model.putBack(item.id, name: item.name, toasts: toasts)
            returning = nil
            leaveWhenEmpty()
        }
    }

    /// With the last one gone from it, the list has nothing left to do.
    private func leaveWhenEmpty() { if model.deleted != nil, items.isEmpty { dismiss() } }
}

private struct DeletedRow: View {
    let item: DeletedList.Item
    /// Says which project it was in.
    let named: Bool
    let returning: Bool
    let locked: Bool
    let putBack: () -> Void
    let end: () -> Void
    @Environment(\.isWide) private var wide

    private static let day: TimeInterval = 86400

    /// When it goes is worth a word only once it is near.
    private var left: String? {
        let left = item.keptUntil.timeIntervalSinceNow
        return left < 3 * Self.day ? left < Self.day ? "Last day" : "\(Format.plural(Int(left / Self.day), "day")) left" : nil
    }

    private var icon: (Icons, String) {
        switch item.kind {
        case "project": (.folderKanban, "Project")
        case "environment": (.layers, "Environment")
        case "volume": (.hardDrive, "Volume")
        default: (.box, "Service")
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Icon(icon.0, size: 20).foregroundStyle(.fgMuted).accessibilityHidden(false).accessibilityLabel(icon.1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.name).type(.body, .medium).foregroundStyle(.fg).layoutPriority(1)
                    if named, item.kind != "project", wide || left == nil { Text(item.project).type(.caption).foregroundStyle(.fgSubtle) }
                }
                .lineLimit(1)
                if !wide { soon }
            }
            Spacer(minLength: 0)
            if wide { soon }
            Button(action: putBack) {
                HStack(spacing: 6) {
                    if returning { Spinner(size: 14) }
                    Text("Put Back")
                }
            }
            .buttonStyle(.pill(.secondary, .small))
            .environment(\.isWorking, returning)
            .disabled(locked)
            .accessibilityLabel("Put Back \(item.name)")
            RowMenu("More for \(item.name)") {
                Section {
                    Text("Deleted \(Format.ago(item.deletedAt))\(item.by)")
                    Text("\((item.bytes ?? 0) > 0 ? "\(Format.bytes(item.bytes.map(Double.init))), kept" : "Kept") until \(Format.shortDate(item.keptUntil))")
                }
                Button("Delete for Good…", role: .destructive, action: end)
            }
            .disabled(locked)
        }
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var soon: some View {
        if let left { Text(left).type(.caption).foregroundStyle(.warning).lineLimit(1).fixedSize() }
    }
}

/// Says when someone else, or an agent holding a token, deletes something while a window is open.
struct DeletedNews: ViewModifier {
    @Environment(InstallationModel.self) private var model
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(Route.self) private var route
    /// The notes that offer to put something back.
    @State private var notes: [UUID: UUID] = [:]

    func body(content: Content) -> some View {
        content.onChange(of: model.deleted) { before, now in
            // What was there when the window opened is no news.
            guard let before, let now else { return }
            for (item, note) in notes where !now.items.contains(where: { $0.id == item }) {
                toasts.remove(note)
                notes[item] = nil
            }
            // The list itself is open.
            if route.dialog == .deleted { return }
            for item in now.items where !before.items.contains(where: { $0.id == item.id }) && (item.byToken == true || item.deletedBy != session.user?.name) {
                toasts.show("\(item.name) was deleted\(item.by)", tone: .neutral, action: "Put Back") {
                    Task { await model.putBack(item.id, name: item.name, toasts: toasts) }
                }
                notes[item.id] = toasts.notes.last?.id
            }
        }
    }
}
