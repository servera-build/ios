import SwiftUI

/// The panel's Variables, as the dashboard has them (VariablesTab.tsx, VariablesEditor.tsx): the
/// warnings, the list by name with values hidden until asked, references shown as what they point
/// at, what changed since the running deployment, an add row that takes a pasted .env file, and
/// the whole list as text. Every save waits for the next deploy, which the canvas then shows.
struct VariablesTab: View {
    let context: ServiceContext
    @State private var state: Loadable<SvcVariables> = .loading
    @State private var changed: [String: String] = [:]
    @State private var references = SvcReferenceSet()
    @State private var saving = false
    @State private var toast: Toast?
    @State private var filter = ""
    @State private var searching = false
    @State private var raw = false
    @State private var providedOpen = false
    @State private var adding = false

    private var path: String { "/services/\(context.service.id.uuidString)" }

    var body: some View {
        ScrollView {
            LoadableView(state: state, retry: load) { data in
                content(data)
            }
            .padding(20)
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load() }
        .task(id: context.service.id) { await load() }
        .sheet(isPresented: $adding) {
            let existing = Set(state.value?.variables.map(\.key) ?? [])
            SvcVariableSheet(purpose: .new(existing: existing), references: references) { set in
                await add(set, existing: existing)
            }
        }
        .sheet(isPresented: $raw) {
            if let data = state.value {
                SvcRawVariablesSheet(variables: data.variables, references: references) { patch in
                    await apply(patch)
                }
            }
        }
        .toast($toast)
    }

    @ViewBuilder
    private func content(_ data: SvcVariables) -> some View {
        let sorted = data.variables.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let visible = q.isEmpty ? sorted : sorted.filter { $0.key.lowercased().contains(q) }
        let removed = changed.filter { $0.value == "removed" && (q.isEmpty || $0.key.lowercased().contains(q)) }.keys.sorted()
        VStack(alignment: .leading, spacing: 24) {
            if let warnings = data.warnings, !warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.ui.footnote)
                            .foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                header(count: data.variables.count)
                if data.variables.isEmpty {
                    Text("Configuration and secrets, encrypted at rest and injected at deploy.")
                        .font(.ui.footnote)
                        .foregroundStyle(Theme.fgSubtle)
                }
                if !visible.isEmpty || !removed.isEmpty || (visible.isEmpty && !data.variables.isEmpty) {
                    CardList {
                        ForEach(visible) { variable in
                            SvcVariableRow(variable: variable, resolved: data.resolved?[variable.key],
                                           fromSealed: !variable.isSealed && (data.sealed ?? []).contains(variable.key),
                                           change: changed[variable.key], references: references, saving: saving,
                                           patch: { await apply($0) })
                        }
                        ForEach(removed, id: \.self) { key in
                            HStack(spacing: 10) {
                                Text(key).font(.ui.subheadline.monospaced()).strikethrough().foregroundStyle(Theme.fgSubtle).lineLimit(1)
                                Spacer(minLength: 8)
                                SvcChangeTag(change: "removed")
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 48)
                            .accessibilityHint("The running deployment still has it")
                        }
                        if visible.isEmpty, !data.variables.isEmpty, removed.isEmpty {
                            EmptyRow(text: "No variables match “\(filter)”")
                        }
                    }
                }
            }
            if let provided = data.provided, !provided.isEmpty, let resolved = data.resolved {
                SvcProvidedVariables(names: provided, values: resolved, filter: q, slug: context.service.slug, open: $providedOpen)
            }
        }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 8) {
            if searching || !filter.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.ui.footnote).foregroundStyle(Theme.fgSubtle)
                    TextField("Filter variables", text: $filter)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                    Button {
                        filter = ""
                        searching = false
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.fgSubtle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear filter")
                }
                .font(.ui.subheadline)
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
            } else {
                HStack(spacing: 6) {
                    Text("Variables").font(.ui.headline).foregroundStyle(Theme.fg)
                    if count > 0 { Text("\(count)").font(.ui.subheadline).foregroundStyle(Theme.fgSubtle) }
                    SvcInfoButton(text: "Injected into the service at deploy time. Type $ in a value to reference another variable: its own as ${{NAME}}, another service's as ${{service.NAME}}, a shared one as ${{shared.NAME}}.")
                }
                Spacer(minLength: 8)
                if count > 8 {
                    Button {
                        searching = true
                    } label: {
                        Image(systemName: "magnifyingglass").font(.ui.subheadline).foregroundStyle(Theme.fgMuted).frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Search variables")
                }
            }
            SmallButton(title: "Edit as Text", systemImage: "doc.plaintext") { raw = true }
            Button { adding = true } label: {
                Image(systemName: "plus")
                    .font(.ui.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accentFg)
                    .frame(width: 36, height: 36)
                    .background(Theme.fg, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New Variable")
            .accessibilityIdentifier("variable-new")
        }
    }

    private func load() async {
        do {
            let data: SvcVariables = try await context.client.get("\(path)/variables", query: context.query)
            state = .loaded(data)
        } catch {
            if state.value == nil { state = .failed(error.localizedDescription) }
        }
        await loadChanges()
        if let refs: SvcReferences = try? await context.client.get("/projects/\(context.projectID.uuidString)/references", query: context.query) {
            references = SvcReferenceSet(refs: refs, selfID: context.service.id)
        }
    }

    private func loadChanges() async {
        guard let d = context.item.deployment, d.status != .removed else { changed = [:]; return }
        if let c: SvcServiceChanges = try? await context.client.get("\(path)/changes", query: context.query) {
            changed = Dictionary(c.ownList.map { ($0.key, $0.change) }, uniquingKeysWith: { $1 })
        }
    }

    private func add(_ set: [String: String], existing: Set<String>) async -> Bool {
        let ok = await apply(SvcVariablesPatch(set: set))
        if ok {
            if set.count > 1 {
                let updated = set.keys.filter { existing.contains($0) }.count
                toast = Toast(text: "\(set.count - updated) added\(updated > 0 ? ", \(updated) updated" : "")")
            }
        }
        return ok
    }

    /// Saves a change to the variables; it waits for the next deploy, which the canvas shows.
    @discardableResult
    private func apply(_ patch: SvcVariablesPatch) async -> Bool {
        saving = true
        defer { saving = false }
        do {
            try await context.client.send("PATCH", "\(path)/variables", query: context.query, body: patch)
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
            return false
        }
        await load()
        SvcEvents.post()
        await context.reload()
        return true
    }
}
