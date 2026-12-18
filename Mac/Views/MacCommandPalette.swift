import SwiftUI

/// The dashboard's command palette (CommandPalette.tsx, ⌘K): add an app, a database or a bucket,
/// or go to a service. Type to narrow it, arrows to move, Return to run, Esc to close. ⌘N opens it
/// with only the ways to add.
struct MacCommandPalette: View {
    let context: ProjectContext
    let commands: MacProjectCommands
    let addOnly: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var services: [ProjCanvas.Item] = []
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    struct Entry: Identifiable {
        let id: String
        let section: String
        let title: String
        let detail: String?
        let icon: String
        let run: () -> Void
    }

    private var entries: [Entry] {
        var list: [Entry] = [
            Entry(id: "repo", section: "Add", title: "From a Git Repository", detail: "Builds every push", icon: "arrow.triangle.branch") { commands.add(.repo) },
            Entry(id: "image", section: "Add", title: "From a Container Image", detail: "Any registry", icon: "shippingbox") { commands.add(.image) },
            Entry(id: "function", section: "Add", title: "A Function", detail: "Code written here, no repository", icon: "curlybraces") { commands.add(.function) },
            Entry(id: "cron", section: "Add", title: "A Cron Job", detail: "A repository or image on a schedule", icon: "clock") { commands.add(.cron) },
            Entry(id: "database", section: "Add", title: "Database", detail: "PostgreSQL, MySQL, Redis, MongoDB…", icon: "cylinder") { commands.add(.database) },
            Entry(id: "template", section: "Add", title: "Template", detail: "Apps with their databases, ready to run", icon: "square.stack.3d.up") { commands.add(.template) },
            Entry(id: "bucket", section: "Add", title: "Bucket", detail: "S3-compatible object storage", icon: "archivebox") { commands.add(.bucket) },
        ]
        if !addOnly {
            list += services.map { item in
                Entry(id: item.id.uuidString, section: "Go to Service", title: item.service.name, detail: item.service.kind.capitalized,
                      icon: item.service.kind == "database" ? "cylinder" : item.service.kind == "bucket" ? "archivebox" : "app") {
                    model.open(Destination(installationID: context.installation.id, projectID: context.project.id,
                                           environmentID: context.environmentID, serviceID: item.id))
                }
            }
            list += MacProjectSection.allCases.map { section in
                Entry(id: "section-\(section.rawValue)", section: "Project", title: section.rawValue, detail: nil, icon: section.icon) {
                    commands.section = section
                }
            }
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return list }
        return list.filter { $0.title.localizedCaseInsensitiveContains(q) || ($0.detail ?? "").localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        let shown = entries
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgSubtle)
                TextField(addOnly ? "Add to \(context.project.name)…" : "Add an app, database or bucket, or go to a service…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { run(shown) }
                    .onKeyPress(.downArrow) { highlighted = min(highlighted + 1, max(shown.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { highlighted = max(highlighted - 1, 0); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            Rectangle().fill(Theme.border).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        let sections = shown.map(\.section).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                        ForEach(sections, id: \.self) { section in
                            Text(section)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.fgSubtle)
                                .padding(.horizontal, 16)
                                .padding(.top, 12)
                                .padding(.bottom, 4)
                            ForEach(shown.filter { $0.section == section }) { entry in
                                let index = shown.firstIndex { $0.id == entry.id } ?? 0
                                row(entry, highlighted: index == highlighted)
                                    .id(entry.id)
                                    .onTapGesture { highlighted = index; run(shown) }
                                    .onHover { if $0 { highlighted = index } }
                            }
                        }
                        if shown.isEmpty {
                            Text("Nothing matches “\(query)”.")
                                .font(.callout)
                                .foregroundStyle(Theme.fgMuted)
                                .padding(16)
                        }
                    }
                    .padding(.bottom, 8)
                }
                .onChange(of: highlighted) { if shown.indices.contains(highlighted) { proxy.scrollTo(shown[highlighted].id) } }
            }
        }
        .frame(width: 560, height: 420)
        .background(Theme.surface)
        .onChange(of: query) { highlighted = 0 }
        .onAppear { focused = true }
        .task { services = (try? await context.client.projCanvas(context))?.services ?? [] }
    }

    private func row(_ entry: Entry, highlighted: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.icon)
                .font(.body)
                .foregroundStyle(Theme.fgMuted)
                .frame(width: 22)
            Text(entry.title)
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.fg)
            if let detail = entry.detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(Theme.fgSubtle)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if highlighted {
                Image(systemName: "return").font(.caption).foregroundStyle(Theme.fgSubtle)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(highlighted ? Theme.surface3 : .clear, in: .rect(cornerRadius: 8))
        .padding(.horizontal, 6)
        .contentShape(.rect)
    }

    private func run(_ shown: [Entry]) {
        guard shown.indices.contains(highlighted) else { return }
        let entry = shown[highlighted]
        dismiss()
        // The palette's sheet closes first: a form it opens is a sheet of its own.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { entry.run() }
    }
}
