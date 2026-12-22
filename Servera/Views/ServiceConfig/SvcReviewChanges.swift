import SwiftUI

/// Review before deploy (ReviewChangesDialog.tsx, ADR 0056): every change waiting in the
/// environment, service by service, each with what it was and is now and who made it; one can be
/// put back, a service left out of this deploy, and the deploy given a note the history keeps.
struct SvcReviewChangesSheet: View {
    let client: APIClient
    let projectID: UUID
    let environmentID: UUID
    /// Only this service's changes.
    let serviceID: UUID?
    @Binding var toast: Toast?
    let deployed: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var entries: Loadable<[SvcEnvironmentChanges.Entry]> = .loading
    @State private var left: Set<UUID> = []
    @State private var message = ""
    @State private var deploying = false
    @State private var undoing: String?
    @State private var failure: String?
    @FocusState private var noteFocused: Bool

    private var query: [String: String] { ["environment": environmentID.uuidString] }
    private var services: [SvcEnvironmentChanges.Entry] { (entries.value ?? []).filter { serviceID == nil || $0.service.id == serviceID } }
    private var chosen: [SvcEnvironmentChanges.Entry] { services.filter { !left.contains($0.service.id) } }

    private var label: String {
        if chosen.isEmpty || services.count == 1 { return "Deploy" }
        if chosen.count == 1 { return "Deploy \(chosen[0].service.name)" }
        return "Deploy \(chosen.count) Services"
    }

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    private var iosBody: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    switch entries {
                    case .loading:
                        SkeletonBlock().frame(width: 140, height: 16)
                        OldSkeletonRows(rows: 3)
                    case .failed(let reason):
                        SvcFailure(text: reason)
                    case .loaded:
                        if services.isEmpty {
                            Text("Nothing waits for a deploy.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                        }
                        ForEach(services) { entry in group(entry) }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .navigationTitle(serviceID != nil && !services.isEmpty ? "Changes to \(services[0].service.name)" : "Review changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
        .task { await load() }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if let failure { SvcFailure(text: failure).frame(maxWidth: .infinity, alignment: .leading) }
            TextField("What are these changes for? (optional)", text: Binding(get: { message }, set: { message = String($0.prefix(500)) }))
                .focused($noteFocused)
                .submitLabel(.send)
                .onSubmit { Task { await deploy() } }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                .accessibilityLabel("Note")
            Button { Task { await deploy() } } label: {
                Text(deploying ? "Deploying…" : label)
                    .font(.ui.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.change.opacity(chosen.isEmpty || deploying || entries.value == nil ? 0.45 : 1),
                                in: .rect(cornerRadius: Theme.card))
            }
            .buttonStyle(PressableStyle())
            .disabled(chosen.isEmpty || deploying || entries.value == nil)
            .accessibilityIdentifier("review-deploy")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.bar)
    }

    @ViewBuilder
    private func group(_ entry: SvcEnvironmentChanges.Entry) -> some View {
        let c = entry.changes
        let included = !left.contains(entry.service.id)
        let selectable = services.count > 1
        VStack(alignment: .leading, spacing: 8) {
            if selectable || serviceID == nil {
                Button {
                    guard selectable else { return }
                    if left.contains(entry.service.id) { left.remove(entry.service.id) } else { left.insert(entry.service.id) }
                } label: {
                    HStack(spacing: 10) {
                        if selectable {
                            Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                .font(.ui.title3)
                                .foregroundStyle(included ? Theme.accent : Theme.fgSubtle)
                        }
                        Text(entry.service.name).font(.ui.headline).foregroundStyle(Theme.fg).lineLimit(1)
                        Spacer()
                        Text(SvcChangeWords.plural(SvcChangeWords.count(c), "change")).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(!selectable)
                .accessibilityAddTraits(selectable && included ? .isSelected : [])
                .sensoryFeedback(.selection, trigger: included)
            }
            CardList {
                ForEach(c.fieldList, id: \.path) { f in
                    row(title: Text(SvcChangeWords.label(f.path)), change: valueChange(f), by: f.by, at: f.at,
                        busy: undoing == "f:\(entry.id):\(f.path)") {
                        Task { await putBack(entry, paths: [f.path], id: "f:\(entry.id):\(f.path)") }
                    }
                }
                ForEach(c.sections.filter { $0 == "database" || $0 == "backup" }, id: \.self) { s in
                    row(title: Text(SvcChangeWords.sections[s] ?? s), change: Text("changed").foregroundStyle(Theme.fgMuted))
                }
                ForEach(c.ownList, id: \.key) { v in
                    row(title: Text(v.key).font(.ui.footnote.monospaced()), change: word(v), by: v.by, at: v.at,
                        busy: undoing == "v:\(entry.id):\(v.key)",
                        putBack: c.restorable ? { Task { await putBack(entry, keys: [v.key], id: "v:\(entry.id):\(v.key)") } } : nil)
                }
                ForEach(c.sharedList, id: \.key) { v in
                    row(title: Text(v.key).font(.ui.footnote.monospaced()), change: Text("shared, \(word(v))").foregroundStyle(Theme.fgMuted),
                        by: v.by, at: v.at)
                }
            }
        }
        .opacity(included ? 1 : 0.5)
        .animation(.snappy(duration: 0.2), value: included)
    }

    private func row(title: Text, change: Text, by: String? = nil, at: Date? = nil, busy: Bool = false,
                     putBack: (() -> Void)? = nil) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                title.font(.ui.subheadline).foregroundStyle(Theme.fg).lineLimit(1)
                if let by {
                    Text("\(by)\(at.map { " · \(relativeTime($0))" } ?? "")").font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            change.font(.ui.footnote).lineLimit(1).truncationMode(.middle)
            Group {
                if let putBack {
                    Button(action: putBack) {
                        Group {
                            if busy { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.uturn.backward").font(.ui.footnote) }
                        }
                        .foregroundStyle(Theme.fgMuted)
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityLabel("Put back")
                } else {
                    Color.clear.frame(width: 32, height: 32)
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(minHeight: 52)
        .contextMenu {
            if let putBack { Button("Put Back", systemImage: "arrow.uturn.backward", action: putBack) }
        }
    }

    /// "1 → 3": the running value struck through, then the saved one; one not set says so.
    private func valueChange(_ f: SvcSettingChange) -> Text {
        func show(_ v: String?, now: Bool) -> Text {
            guard let v else { return Text("not set").italic().foregroundStyle(Theme.fgSubtle) }
            return now ? Text(v).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg)
                : Text(v).font(.ui.caption.monospaced()).strikethrough().foregroundStyle(Theme.fgMuted)
        }
        return Text("\(show(SvcChangeWords.value(f.path, f.from), now: false)) \(Text("→").foregroundStyle(Theme.fgSubtle)) \(show(SvcChangeWords.value(f.path, f.to), now: true))")
    }

    private func word(_ v: SvcVariableChange) -> Text {
        Text(v.change).foregroundStyle(v.change == "removed" ? Theme.danger : v.change == "added" ? Theme.success : Theme.fgMuted)
    }

    private func load() async {
        do {
            let data: SvcEnvironmentChanges = try await client.get("/projects/\(projectID.uuidString)/changes", query: query)
            entries = .loaded(data.services ?? [])
        } catch {
            if entries.value == nil { entries = .failed(error.localizedDescription) }
        }
    }

    private func putBack(_ entry: SvcEnvironmentChanges.Entry, keys: [String]? = nil, paths: [String]? = nil, id: String) async {
        undoing = id
        defer { undoing = nil }
        do {
            try await client.send("POST", "/services/\(entry.service.id.uuidString)/changes/discard", query: query,
                                  body: SvcDiscardRequest(keys: keys, paths: paths))
            failure = nil
        } catch {
            failure = error.localizedDescription
            return
        }
        await load()
        SvcEvents.post()
        // Everything put back: nothing left to review.
        if services.isEmpty {
            await deployed()
            dismiss()
        }
    }

    private func deploy() async {
        guard !chosen.isEmpty, !deploying else { return }
        let list = chosen
        deploying = true
        defer { deploying = false }
        do {
            let note = message.trimmingCharacters(in: .whitespaces)
            let res: SvcDeployChangesResponse = try await client.call(
                "POST", "/projects/\(projectID.uuidString)/changes/deploy", query: query,
                body: SvcDeployChangesRequest(services: list.map(\.service.id), message: note.isEmpty ? nil : note))
            toast = svcDeployToast(res, names: list.map(\.service.name))
            SvcEvents.post()
            await deployed()
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

#if os(macOS)
/// The Mac's review (ReviewChangesDialog.tsx): the title and its close, the services as groups
/// with a checkbox each, their changes as hairline rows (put back on hover), the note, and Cancel
/// and Deploy in the change's blue at the foot, as the Edit as Text dialog has them.
extension SvcReviewChangesSheet {
    var macBody: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(serviceID != nil && !services.isEmpty ? "Changes to \(services[0].service.name)" : "Review changes")
                    .ds(DS.Text.title, .semibold).foregroundStyle(DS.fg)
                Spacer(minLength: 8)
                DSIconButton(.x, label: "Close", size: .sm, iconSize: 18) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    switch entries {
                    case .loading:
                        DSMarkLoader(size: 32, minHeight: 240)
                    case .failed(let reason):
                        DSErrorState(message: reason, retry: { Task { await load() } })
                    case .loaded:
                        if services.isEmpty {
                            Text("Nothing waits for a deploy.").ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                        }
                        ForEach(services) { entry in macGroup(entry) }
                    }
                }
                .padding(.horizontal, 28).padding(.top, 12).padding(.bottom, 20)
            }
            .scrollIndicators(.automatic)
            VStack(alignment: .leading, spacing: 8) {
                if let failure {
                    Text(failure).ds(DS.Text.caption).foregroundStyle(DS.danger).fixedSize(horizontal: false, vertical: true)
                }
                DSTextField("What are these changes for? (optional)",
                            text: Binding(get: { message }, set: { message = String($0.prefix(500)) })) {
                    Task { await deploy() }
                }
                .accessibilityLabel("Note")
            }
            .padding(.horizontal, 28).padding(.bottom, 18)
            HStack(spacing: 10) {
                if !chosen.isEmpty, chosen.count < services.count {
                    Text("\(services.count - chosen.count) left out of this deploy").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
                }
                Spacer(minLength: 8)
                DSButton("Cancel", variant: .ghost) { dismiss() }
                Button { Task { await deploy() } } label: {
                    Text(deploying ? "Deploying…" : label)
                        .ds(DS.Text.body, .semibold, leading: .none)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: DS.Control.field)
                        .background(DS.change.opacity(chosen.isEmpty || deploying || entries.value == nil ? 0.5 : 1),
                                    in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(chosen.isEmpty || deploying || entries.value == nil)
                .help("Deploy (⌘↩)")
                .accessibilityIdentifier("review-deploy")
            }
            .padding(.horizontal, 28).padding(.vertical, 16)
            .dsHairline(.top)
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 480, idealHeight: 720)
        .background(DS.surface)
        .task { await load() }
    }

    @ViewBuilder
    private func macGroup(_ entry: SvcEnvironmentChanges.Entry) -> some View {
        let c = entry.changes
        let included = !left.contains(entry.service.id)
        let selectable = services.count > 1
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard selectable else { return }
                if left.contains(entry.service.id) { left.remove(entry.service.id) } else { left.insert(entry.service.id) }
            } label: {
                HStack(spacing: 12) {
                    if selectable { DSCheckboxMark(checked: included) }
                    Text(entry.service.name).ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(SvcChangeWords.plural(SvcChangeWords.count(c), "change")).ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                }
                .frame(minHeight: 40)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!selectable)
            .accessibilityAddTraits(selectable && included ? .isSelected : [])
            .padding(.bottom, 4)
            .dsHairline(.bottom)
            VStack(spacing: 0) {
                ForEach(c.fieldList, id: \.path) { f in
                    SvcReviewRow(title: Text(SvcChangeWords.label(f.path)), change: valueChange(f), by: f.by, at: f.at,
                                 busy: undoing == "f:\(entry.id):\(f.path)") {
                        Task { await putBack(entry, paths: [f.path], id: "f:\(entry.id):\(f.path)") }
                    }
                }
                ForEach(c.sections.filter { $0 == "database" || $0 == "backup" }, id: \.self) { s in
                    SvcReviewRow(title: Text(SvcChangeWords.sections[s] ?? s), change: Text("changed").foregroundStyle(DS.fgMuted))
                }
                ForEach(c.ownList, id: \.key) { v in
                    SvcReviewRow(title: Text(v.key).font(.system(size: DS.Text.body, design: .monospaced)), change: word(v), by: v.by, at: v.at,
                                 busy: undoing == "v:\(entry.id):\(v.key)",
                                 putBack: c.restorable ? { Task { await putBack(entry, keys: [v.key], id: "v:\(entry.id):\(v.key)") } } : nil)
                }
                ForEach(c.sharedList, id: \.key) { v in
                    SvcReviewRow(title: Text(v.key).font(.system(size: DS.Text.body, design: .monospaced)),
                                 change: Text("\(Text("shared").foregroundStyle(DS.fgMuted)), \(word(v))"), by: v.by, at: v.at)
                }
            }
        }
        .opacity(included ? 1 : 0.45)
        .animation(.snappy(duration: 0.2), value: included)
    }
}

/// One change in the review: its name over who made it and when, what changed on the right, and
/// Put Back on hover when it can be.
private struct SvcReviewRow: View {
    let title: Text
    let change: Text
    var by: String?
    var at: Date?
    var busy = false
    var putBack: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                title.ds(DS.Text.body).foregroundStyle(DS.fg).lineLimit(1)
                if let by {
                    Text("\(by)\(at.map { " · \(relativeTime($0))" } ?? "")").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            change.ds(DS.Text.body).lineLimit(1).truncationMode(.middle)
            ZStack {
                if let putBack {
                    DSIconButton(.undo2, label: "Put back", size: .sm, iconSize: 14, action: putBack)
                        .opacity(hovering || busy ? 1 : 0)
                        .disabled(busy)
                }
            }
            .frame(width: 28)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .dsHairline(.bottom)
        .contextMenu {
            if let putBack { Button("Put Back", systemImage: "arrow.uturn.backward", action: putBack) }
        }
    }
}
#endif
