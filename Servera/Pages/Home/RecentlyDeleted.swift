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
    @State private var pressed = Date.distantPast
    @State private var asked = false

    var body: some View {
        let items = self.items
        DialogFrame("Recently Deleted") {
            if !items.isEmpty {
                let rows = VStack(spacing: 0) {
                    ForEach(items) { item in
                        DeletedRow(item: item, named: project == nil, twin: twin(item), returning: returning == item.id, locked: returning != nil, putBack: { putBack(item) }, end: { ending = item })
                    }
                }
                #if os(macOS)
                // A sheet on a Mac does not scroll by itself.
                UpTo(height: 410) { ScrollView { rows.padding(.bottom, 18) }.scrollBounceBehavior(.basedOnSize) }.padding(.top, -6).padding(.bottom, -24)
                #else
                rows.padding(.vertical, -6)
                #endif
            } else if asked, model.deleted == nil, let failure = model.deletedFailure {
                PageError(failure, title: "What was deleted could not be read") { await model.loadDeleted() }
            } else if asked {
                Text("Nothing to put back").type(.body).foregroundStyle(.fgMuted)
            } else {
                Spinner().foregroundStyle(.fgSubtle).frame(height: Size.row)
            }
        }
        .task { await model.loadDeleted(); asked = true }
        .dialog(item: $ending, size: .small) { item in
            QuestionFrame("Delete \(item.name) for Good?", text: "Its data is removed now and cannot be brought back. Backups stay.",
                          action: "Delete for Good", typing: item.name) {
                try await model.installation.client().delete("/deleted/\(item.id.uuidString)")
                ending = nil
                await model.loadDeleted()
                leaveWhenEmpty()
            }
        }
    }

    private var items: [DeletedList.Item] { (model.deleted?.items ?? []).filter { project == nil || $0.projectId == project } }

    private func twin(_ item: DeletedList.Item) -> Bool { item.hasTwin(in: items) }

    private func putBack(_ item: DeletedList.Item) {
        // The next one takes the place of the one put back: the second half of a double click is not for it.
        guard Date.now.timeIntervalSince(pressed) > Motion.doubleClick else { return }
        pressed = .now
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
    /// Another one has the same name and as long to go: when it was deleted tells them apart.
    let twin: Bool
    let returning: Bool
    let locked: Bool
    let putBack: () -> Void
    let end: () -> Void
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var text

    private var days: Int { item.daysLeft() }
    private var left: Text {
        Text(days <= 1 ? "Last day" : "\(Format.plural(days, "day")) left").foregroundStyle(days <= 3 ? .warning : .fgSubtle)
    }

    /// What is cut is at the end, so what tells it apart goes first.
    private var place: String { [twin ? Format.dayTime(item.deletedAt).replacing(" ", with: "\u{A0}") : nil, named && item.kind != "project" ? item.project : nil].compactMap(\.self).joined(separator: ", ") }

    private var icon: (Icons, String) {
        switch item.kind {
        case "project": (.folderKanban, "Project")
        case "environment": (.layers, "Environment")
        case "volume": (.hardDrive, "Volume")
        default: (.box, "Service")
        }
    }

    var body: some View {
        // Letters made large have a line of their own, and what one does about it stands under them.
        let large = text.isAccessibilitySize
        (large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))) {
            HStack(spacing: 12) {
                mark
                if wide {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        name.layoutPriority(1)
                        if !place.isEmpty { Text(place).type(.caption).foregroundStyle(.fgSubtle) }
                    }
                } else {
                    // The name has the line to itself.
                    VStack(alignment: .leading, spacing: 2) {
                        name
                        Text("\(left)\(Text(verbatim: place.isEmpty ? "" : ", \(place)").foregroundStyle(.fgSubtle))").type(.caption)
                            .lineLimit(large ? 3 : twin ? 2 : 1)
                    }
                }
                Spacer(minLength: 0)
            }
            .lineLimit(large ? 3 : 1)
            HStack(spacing: 12) {
                if wide { left.type(.caption).lineLimit(1).fixedSize().help("Deleted \(Format.dateTime(item.deletedAt))") }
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
            .padding(.leading, large ? 36 : 0)
        }
        .padding(.vertical, large ? 10 : twin && !wide ? 8 : 0)
        .frame(minHeight: wide ? Size.row : 60)
        .accessibilityElement(children: .contain)
    }

    private var mark: some View {
        Group {
            if let mark = item.mark {
                ServiceIcon(kind: mark.kind, template: mark.template, icon: mark.icon, sourceType: nil, repo: nil, image: nil, size: 20)
            } else {
                Icon(icon.0, size: 20).foregroundStyle(.fgMuted)
            }
        }
        .frame(width: 24)
        .accessibilityHidden(false)
        .accessibilityLabel(icon.1)
    }

    private var name: some View { Text(item.name).type(.body, .medium).foregroundStyle(.fg) }
}

/// Says when someone else, or an agent holding a token, deletes something while a window is open: on
/// the list of projects, and in the project it was in.
struct DeletedNews: ViewModifier {
    @Environment(InstallationModel.self) private var model
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(Route.self) private var route
    /// When the newest thing seen so far was deleted: what lay in something that came back is listed again,
    /// but is old.
    @State private var seen = Date.distantPast
    /// The notes that offer to put something back.
    @State private var notes: [UUID: UUID] = [:]

    func body(content: Content) -> some View {
        content.onChange(of: model.deleted) { before, now in
            let last = max(seen, before?.items.map(\.deletedAt).max() ?? .distantPast)
            seen = max(last, now?.items.map(\.deletedAt).max() ?? .distantPast)
            // What was there when the window opened is no news.
            guard before != nil, let now else { return }
            for (item, note) in notes where !now.items.contains(where: { $0.id == item }) {
                toasts.remove(note)
                notes[item] = nil
            }
            // The list itself is open.
            if route.dialog == .deleted { return }
            for item in now.items where item.deletedAt > last && !model.own.contains(item.id) && concerns(item) && (item.byToken == true || item.deletedBy != session.user?.name) {
                let what = item.kind == "project" ? item.name : "\(item.name) in \(item.project)"
                notes[item.id] = toasts.show("\(what) was deleted\(item.by)", tone: .neutral, news: true, action: "Put Back") {
                    Task { await model.putBack(item.id, name: item.name, toasts: toasts) }
                }
            }
        }
    }

    private func concerns(_ item: DeletedList.Item) -> Bool {
        let place = route.place
        return place.page == nil && (place.distance == 0 ? place.home == .projects : place.project == item.projectId)
    }
}
