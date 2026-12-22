import SwiftUI

/// What was added to PostgreSQL (ADR 0027); behind it everything the image has, to install or remove.
struct ExtensionsRow: View {
    let settings: DatabaseSettings
    @State private var open = false
    #if os(macOS)
    /// No higher than the page it lies over.
    @State private var tall: CGFloat = 640
    #endif
    @Environment(\.isWide) private var wide

    var body: some View {
        if let failure = settings.extensionsFailure, settings.running {
            // What the database cannot be asked now, its version has said already.
            if settings.versionFailure == nil {
                Row("Extensions", note: failure, tone: .danger) { WorkButton("Try Again", .secondary, .small) { await settings.loadExtensions() } }
            }
        } else if settings.running, let all = settings.extensions {
            let mine = all.filter(\.chosen), waiting = mine.filter { $0.installed == nil }
            Row("Extensions", note: waiting.isEmpty ? nil : "\(DBExtension.inShort(waiting, wide: true)) \(waiting.count == 1 ? "waits" : "wait") for a deploy", tone: .change, value: DBExtension.inShort(mine, wide: wide), action: { open = true })
                .accessibilityIdentifier("extensions")
                #if os(macOS)
                .dialog(isPresented: $open, size: .large) { [tall] in ExtensionsDialog(settings: settings, all: all).frame(height: tall) }
                .onGeometryChange(for: CGFloat.self) { min(640, ($0.bounds(of: .scrollView)?.height ?? 664) - 24) } action: { tall = $0 }
                #else
                .sheet(isPresented: $open) { ExtensionsDialog(settings: settings, all: all).modifier(TallSheet()) }
                #endif
        } else if settings.running {
            Row("Extensions") { Skeleton(width: 96) }
        } else {
            Row("Extensions", value: "Shown while it runs")
        }
    }
}

private struct ExtensionsDialog: View {
    let settings: DatabaseSettings
    let all: [DBExtension]
    /// Those that were there when it opened are on top; one that is installed now stays where it was.
    @State private var first: Set<String>?
    @State private var text = ""

    var body: some View {
        let shelves = DBExtension.shelves(all, first: first ?? Set(all.filter(\.chosen).map(\.name)), text)
        DialogFrame("Extensions") {
            VStack(spacing: 0) {
                FindField("Search extensions", text: $text).padding(.bottom, 8)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(shelves, id: \.title) { shelf in
                            Text(shelf.title).type(.caption, .medium).foregroundStyle(.fgSubtle).padding(.top, shelf.title == shelves.first?.title ? 12 : 28).padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(shelf.items) { item in
                                if item.name != shelf.items.first?.name { Hairline() }
                                ExtensionLine(settings: settings, item: item)
                            }
                        }
                        if shelves.isEmpty {
                            Text("No extension like “\(text.trimmingCharacters(in: .whitespaces))”").type(.body).foregroundStyle(.fgMuted).frame(maxWidth: .infinity).padding(.vertical, 64)
                        }
                    }
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.never)
                .scrollDismissesKeyboard(.immediately)
            }
            .padding(.bottom, -24)
        }
        .onAppear { if first == nil { first = Set(all.filter(\.chosen).map(\.name)) } }
    }
}

private struct ExtensionLine: View {
    let settings: DatabaseSettings
    let item: DBExtension
    @State private var asking = false
    @State private var working = false
    @State private var installed = false
    @State private var failure: String?
    @Environment(Session.self) private var session

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.name).type(.body, .medium).foregroundStyle(.fg)
                    Text([item.installed ?? item.version, item.preload ? "loads at start" : nil].compactMap { $0 }.joined(separator: " · ")).type(.caption).foregroundStyle(.fgSubtle)
                }
                if item.chosen, item.installed == nil { Text("Waiting for a deploy").type(.caption).foregroundStyle(.change) }
                else if let comment = item.comment, !comment.isEmpty { Text((comment.hasSuffix(".") ? String(comment.dropLast()) : comment).sentence).type(.caption).foregroundStyle(.fgMuted) }
                if let failure { Text(failure).type(.caption).foregroundStyle(.danger).textSelection(.enabled) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if installed {
                HStack(spacing: 6) { DrawnCheck(size: 14); Text("Installed") }.type(.caption, .medium).foregroundStyle(.fgMuted).transition(.opacity)
            } else if session.isWorkspaceAdmin {
                Button { if item.chosen { asking = true } else { Task { await install() } } } label: {
                    HStack(spacing: 6) { if working { Spinner(size: 14) }; Text(item.chosen ? "Remove…" : "Install") }
                }
                .buttonStyle(.pill(.secondary, .small)).disabled(working)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .accessibilityElement(children: .contain)
        .confirm("Remove \(item.name)?", isPresented: $asking,
                 text: "Its functions and types leave the database\(item.preload ? ", and with the next deploy it stops loading at start" : ""). PostgreSQL refuses while a table uses them.", action: "Remove") {
            failure = nil
            do { _ = try await settings.set(item, installed: false) } catch { failure = error.localizedDescription }
        }
    }

    private func install() async {
        guard !working else { return }
        working = true
        failure = nil
        defer { working = false }
        do {
            if try await settings.set(item, installed: true) { return }
            withAnimation(.surface) { installed = true }
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.surface) { installed = false }
        } catch { failure = error.localizedDescription }
    }
}

extension DBExtension {
    /// What some are called by everyone but PostgreSQL.
    private static let also = ["vector": "pgvector", "age": "cypher", "pg_trgm": "trigram fuzzy", "timescaledb": "timescale"]
    /// What most databases reach for first.
    private static let popular = ["vector", "postgis", "pg_cron", "timescaledb", "pg_trgm", "pgcrypto", "uuid-ossp", "pg_stat_statements"]
    /// The order categories are read in; what an image has beyond Servera's comes last, as Other.
    private static let categories = ["AI & search", "Geography", "Time series & analytics", "Graph", "Jobs & partitions", "Monitoring & tuning", "Security", "Foreign data",
                                     "Languages & development", "Data types", "Other"]

    /// Someone chose it, and it is there or comes with the next deploy. Every database has PL/pgSQL,
    /// and it cannot go.
    var chosen: Bool { (installed != nil || declared) && name != "plpgsql" }

    /// "vector and 3 more": whose names are worth the room, the popular ones first.
    static func inShort(_ mine: [DBExtension], wide: Bool) -> String {
        if !wide, mine.count > 1 { return "\(mine.count)" }
        func rank(_ e: DBExtension) -> Int { popular.firstIndex(of: e.name) ?? popular.count }
        let names = mine.sorted { (rank($0), $0.name) < (rank($1), $1.name) }.map(\.name)
        return names.count > 2 ? "\(names[0]) and \(names.count - 1) more" : names.isEmpty ? "None" : names.joined(separator: ", ")
    }

    struct Shelf { let title: String; let items: [DBExtension] }

    /// The list under its headings: those in `first`, then the popular ones, then the rest by
    /// category. A search leaves the popular ones where they belong.
    static func shelves(_ all: [DBExtension], first: Set<String>, _ text: String) -> [Shelf] {
        let wanted = text.trimmingCharacters(in: .whitespaces).lowercased()
        let found = all.filter { e in
            e.name != "plpgsql" && (wanted.isEmpty || [e.name, e.comment ?? "", e.category, also[e.name] ?? ""].contains { $0.lowercased().contains(wanted) })
        }
        let rest = found.filter { !first.contains($0.name) }
        let best = wanted.isEmpty ? popular.compactMap { name in rest.first { $0.name == name } } : []
        // A name that starts with what is typed is most likely the one that is meant.
        func near(_ e: DBExtension) -> Int { !wanted.isEmpty && e.name.hasPrefix(wanted) ? 0 : 1 }
        func ordered(_ some: [DBExtension]) -> [DBExtension] { some.sorted { (near($0), $0.name) < (near($1), $1.name) } }
        let shelves = [Shelf(title: "Installed", items: ordered(found.filter { first.contains($0.name) })), Shelf(title: "Popular", items: best)]
            + categories.map { title in
                Shelf(title: title, items: ordered(rest.filter { e in (categories.contains(e.category) ? e.category : "Other") == title && !best.contains { $0.name == e.name } }))
            }
        return shelves.filter { !$0.items.isEmpty }
    }
}
