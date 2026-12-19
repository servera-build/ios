import SwiftUI

/// The order categories are offered in; an image's other extensions come last, as Other.
private let dbCategories = [
    "AI & search", "Geography", "Time series & analytics", "Graph", "Jobs & partitions", "Monitoring & tuning", "Security",
    "Foreign data", "Languages & development", "Data types", "Other",
]

/// Extensions most databases reach for first: listed before the rest when nothing is searched.
private let dbFeatured = ["vector", "postgis", "pg_cron", "timescaledb", "pg_trgm", "pgcrypto", "uuid-ossp", "pg_stat_statements"]

/// Postgres extensions (ExtensionsSetting, ADR 0027): installed and waiting ones, and every one the
/// image ships in a sheet of their own, by category and searchable. One that loads when PostgreSQL
/// starts is a change to deploy; Servera creates it once the deployment is live.
struct DBExtensionsSetting: View {
    let context: ServiceContext
    @Environment(Session.self) private var session
    @State private var list: Loadable<[DBExtension]> = .loading
    @State private var picking = false
    @State private var added: [String] = []
    @State private var installing: String?
    @State private var removing: DBExtension?
    @State private var toast: Toast?

    var body: some View {
        PaneSection(title: "Extensions",
                    detail: "Features PostgreSQL adds per database: pgvector, PostGIS, pg_cron, TimescaleDB and many more. Servera keeps the ones you install.") {
            if context.dbRunning, session.isAdmin, list.value != nil {
                SmallButton(title: "Add Extension", systemImage: "plus") {
                    added = []
                    picking = true
                }
            }
        } content: {
            if !context.dbRunning {
                Text("Start the database to manage its extensions.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            } else {
                LoadableView(state: list, skeletonRows: 3, retry: load) { all in
                    let mine = all.filter { $0.installed != nil || $0.declared }
                    CardList {
                        ForEach(mine) { e in
                            DBExtensionRow(e: e) {
                                if session.isAdmin, e.name != "plpgsql" {
                                    Button { removing = e } label: {
                                        Label("Remove", systemImage: "trash").font(.ui.footnote.weight(.medium)).labelStyle(.titleAndIcon)
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Theme.fgMuted)
                                }
                            }
                            .contextMenu {
                                if session.isAdmin, e.name != "plpgsql" {
                                    Button("Remove", systemImage: "trash", role: .destructive) { removing = e }
                                }
                            }
                        }
                    }
                }
            }
        }
        .modifier(DBPickerPresentation(isPresented: $picking) {
            if let all = list.value {
                let mine = all.filter { $0.installed != nil || $0.declared }
                DBExtensionPicker(available: all.filter { $0.installed == nil && !$0.declared } + mine.filter { added.contains($0.name) },
                                  total: all.count, installed: Set(mine.map(\.name)), installing: installing) { name in
                    added.append(name)
                    Task { await set(name, install: true) }
                }
            }
        })
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { e in
            Button("Remove", role: .destructive) { Task { await set(e.name, install: false) } }
        } message: { e in
            Text(e.preload
                 ? "Its functions and types leave the database, and it stops loading at start with the next deploy. PostgreSQL refuses if a table still uses it."
                 : "Its functions and types leave the database. PostgreSQL refuses if a table still uses them.")
        }
        .task(id: "\(context.service.id)-\(context.dbRunning)") {
            guard context.dbRunning else { return }
            await load()
        }
        .toast($toast)
    }

    private func load() async {
        do {
            list = .loaded(try await context.client.get("\(context.dbPath)/database/extensions", query: context.query))
        } catch {
            if dbCancelled(error) { return }
            if list.value == nil { list = .failed(error.localizedDescription) }
        }
    }

    private func set(_ name: String, install: Bool) async {
        struct Body: Encodable, Sendable { let name: String; let install: Bool }
        installing = install ? name : nil
        defer { installing = nil }
        do {
            let r: DBActionResult = try await context.client.call("POST", "\(context.dbPath)/database/extensions", query: context.query,
                                                                  body: Body(name: name, install: install))
            removing = nil
            if r.pendingDeploy {
                toast = Toast(text: "\(name): \(r.message)")
                await context.reload()
            } else {
                toast = Toast(text: "\(name) \(install ? "installed" : "removed")")
            }
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// An extension: its name and version, whether it loads at start or waits for a deploy, what it does.
private struct DBExtensionRow<Action: View>: View {
    let e: DBExtension
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(e.name).font(.ui.body.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1).layoutPriority(1)
                    Text(e.installed ?? e.version).font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
                    if e.preload { Text("Loads at start").font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(1) }
                }
                if e.declared, e.installed == nil { Text("Waiting for a deploy").font(.ui.caption.weight(.medium)).foregroundStyle(Theme.change) }
                if let comment = e.comment, !comment.isEmpty {
                    Text(comment).font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            action
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// The extensions a database can add (ExtensionPicker): a search, the categories, and the list. It
/// stays open while extensions install, so several can be added in a row.
private struct DBExtensionPicker: View {
    let available: [DBExtension]
    let total: Int
    let installed: Set<String>
    let installing: String?
    let install: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var category: String?

    var body: some View {
        let query = q.trimmingCharacters(in: .whitespaces).lowercased()
        let found = available.filter {
            query.isEmpty || $0.name.contains(query) || ($0.comment ?? "").lowercased().contains(query) || $0.category.lowercased().contains(query)
        }
        let categories = dbCategories.filter { c in available.contains { $0.category == c } }
        let matches = found.filter { category == nil || $0.category == category }
        let featured = query.isEmpty && category == nil ? dbFeatured.compactMap { n in matches.first { $0.name == n } } : []
        let rest = matches.filter { !featured.contains($0) }.sorted {
            let a = dbCategories.firstIndex(of: $0.category) ?? -1
            let b = dbCategories.firstIndex(of: $1.category) ?? -1
            return a != b ? a < b : $0.name < $1.name
        }
        #if os(macOS)
        macBody(found: found, categories: categories, matches: matches, featured: featured, rest: rest)
        #else
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(total) extensions this image ships. One tap installs one in this database.")
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach([String?.none] + categories.map(Optional.some), id: \.self) { c in
                                let n = c.map { c in found.filter { $0.category == c }.count } ?? found.count
                                Button { category = c } label: {
                                    HStack(spacing: 5) {
                                        Text(c ?? "All")
                                        Text("\(n)").font(.ui.caption2.monospacedDigit()).foregroundStyle(category == c ? Theme.accentFg.opacity(0.7) : Theme.fgSubtle)
                                    }
                                    .font(.ui.footnote.weight(.medium))
                                    .foregroundStyle(category == c ? Theme.accentFg : Theme.fgMuted)
                                    .padding(.horizontal, 12)
                                    .frame(height: 30)
                                    .background(category == c ? Theme.accent : Theme.fg.opacity(0.06), in: .capsule)
                                    .opacity(n == 0 && category != c ? 0.45 : 1)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(category == c ? .isSelected : [])
                            }
                        }
                    }
                    if !featured.isEmpty {
                        group("Popular", featured)
                        group("Everything else", rest)
                    } else if !matches.isEmpty {
                        CardList { ForEach(rest) { row($0) } }
                    } else {
                        DBNote(text: "No extension matches “\(q)”.", center: true)
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .navigationTitle("Add an extension")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find an extension: vector, geo, cron, uuid…")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
        #endif
    }

    private func group(_ title: String, _ items: [DBExtension]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.ui.caption2.weight(.medium)).tracking(0.6).foregroundStyle(Theme.fgSubtle).padding(.horizontal, 4)
            CardList { ForEach(items) { row($0) } }
        }
    }

    private func row(_ e: DBExtension) -> some View {
        DBExtensionRow(e: e) {
            if installed.contains(e.name) {
                Label("Installed", systemImage: "checkmark").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.success)
            } else {
                SmallButton(title: "Install", systemImage: "arrow.down.circle", busy: installing == e.name) { install(e.name) }
                    .disabled(installing != nil && installing != e.name)
                    .opacity(installing != nil && installing != e.name ? 0.4 : 1)
            }
        }
    }
}

/// The picker as a sheet on iPhone, as the dashboard's dialog on the Mac.
private struct DBPickerPresentation<Picker: View>: ViewModifier {
    @Binding var isPresented: Bool
    @ViewBuilder var picker: Picker

    func body(content: Content) -> some View {
        #if os(macOS)
        content.dsDialog(isPresented: $isPresented) { picker }
        #else
        content.sheet(isPresented: $isPresented) { picker }
        #endif
    }
}

#if os(macOS)
extension DBExtensionPicker {
    /// ExtensionPicker in its dialog: the search across the top, the categories down the left with
    /// what each holds of the search, the extensions on the right in one card, Popular first.
    func macBody(found: [DBExtension], categories: [String], matches: [DBExtension], featured: [DBExtension],
                 rest: [DBExtension]) -> some View {
        DSDialog(title: "Add an extension", description: "\(total) extensions this image ships. One click installs one in this database.",
                 size: .xl) {
            VStack(alignment: .leading, spacing: 16) {
                DBExtensionSearch(text: $q)
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach([String?.none] + categories.map(Optional.some), id: \.self) { c in
                                let n = c.map { c in found.filter { $0.category == c }.count } ?? found.count
                                DBCategoryRow(title: c ?? "All", count: n, on: category == c) { category = c }
                                    .opacity(n == 0 && category != c ? 0.45 : 1)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .frame(width: 208)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if !featured.isEmpty {
                                heading("Popular")
                                ForEach(Array(featured.enumerated()), id: \.element.id) { i, e in macRow(e, line: i > 0) }
                                heading("Everything else").dsHairline(.top)
                            }
                            ForEach(Array(rest.enumerated()), id: \.element.id) { i, e in macRow(e, line: i > 0) }
                            if matches.isEmpty {
                                Text("No extension matches “\(q)”.").ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                            }
                        }
                    }
                    .scrollIndicators(.automatic)
                    .frame(maxWidth: .infinity)
                    .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                    .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
                }
                .frame(height: 460)
            }
            // Room above the search for its focus ring, which the dialog's scroll area would cut.
            .padding(.top, 4)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title.uppercased())
            .ds(DS.Text.micro, .medium, tracking: 0.05)
            .foregroundStyle(DS.fgSubtle)
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// ExtensionRow: the name, its version and whether it loads at start, what it does under it;
    /// Install, or Installed once it is.
    private func macRow(_ e: DBExtension, line: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(e.name).ds(DS.Text.lead, .medium).foregroundStyle(DS.fg).lineLimit(1).layoutPriority(1)
                    Text(e.installed ?? e.version).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).lineLimit(1)
                    if e.preload { Text("Loads at start").ds(DS.Text.caption).foregroundStyle(DS.fgMuted).lineLimit(1) }
                }
                if let comment = e.comment, !comment.isEmpty {
                    Text(comment).ds(DS.Text.caption).foregroundStyle(DS.fgMuted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if installed.contains(e.name) {
                HStack(spacing: 6) {
                    DSIcon(.check, size: 14)
                    Text("Installed").ds(DS.Text.caption, .medium)
                }
                .foregroundStyle(DS.success)
                .padding(.horizontal, 8)
            } else {
                DSButton("Install", variant: .outline, size: .sm, icon: .download, loading: installing == e.name) { install(e.name) }
                    .disabled(installing != nil && installing != e.name)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay(alignment: .top) { if line { DS.border.frame(height: 1) } }
    }
}

/// The dialog's search: a tall field on surface-2 with the glass inside, the keyboard in it.
private struct DBExtensionSearch: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            DSIcon(.search, size: 16).foregroundStyle(DS.fgSubtle)
            TextField("", text: $text, prompt: Text("Find an extension: vector, geo, cron, uuid…").foregroundStyle(DS.fgSubtle))
                .textFieldStyle(.plain)
                .ds(DS.Text.lead, leading: .none)
                .foregroundStyle(DS.fg)
                .focused($focused)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        .background {
            if focused {
                RoundedRectangle(cornerRadius: DS.Radius.card + 3, style: .continuous).fill(DS.accentSoft).padding(-3)
            }
        }
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .task {
            try? await Task.sleep(for: .milliseconds(60))
            focused = true
        }
    }
}

/// A category on the left: its name and how many of the search it holds; the chosen one raised.
private struct DBCategoryRow: View {
    let title: String
    let count: Int
    let on: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).ds(DS.Text.body, on ? .medium : .regular).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(count)").ds(DS.Text.micro).monospacedDigit().foregroundStyle(DS.fgSubtle)
            }
            .foregroundStyle(on || hovering ? DS.fg : DS.fgMuted)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(on ? DS.surface3 : hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
#endif
