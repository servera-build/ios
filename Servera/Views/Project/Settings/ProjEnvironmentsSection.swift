import SwiftUI

/// The project's environments (EnvironmentsSection.tsx): add one, rename one, delete one (never the last).
struct ProjEnvironmentsSection: View {
    let context: ProjectContext
    let environments: [ProjEnvironment]
    let reload: () async -> Void
    @State private var creating = false
    @State private var renaming: ProjEnvironment?
    @State private var name = ""
    @State private var deleting: ProjEnvironment?
    @State private var fresh: UUID?
    @State private var failure: String?
    #if os(macOS)
    /// The environment renamed in its row, as the dashboard renames it: a name is all it takes.
    @State private var editing: UUID?
    @State private var saving = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ProjSectionHeader(title: "Environments",
                              info: "Separate copies of the project, each with its own services, variables, databases, buckets and domains.") {
                ProjNewButton(title: "New Environment") { creating = true }
            }
            CardList {
                ForEach(environments) { e in row(e) }
            }
        }
        .sheet(isPresented: $creating) {
            ProjNewEnvironmentSheet(context: context, environments: environments, defaultFrom: context.environmentID) { id in
                fresh = id
                Task { await reload() }
            }
        }
        .alert("Rename \(renaming?.name ?? "")", isPresented: Binding(present: $renaming), presenting: renaming) { e in
            TextField("Name", text: $name)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await rename(e) } }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .sheet(item: $deleting) { e in
            TypeToConfirmSheet(
                title: "Delete \(e.name)?",
                message: e.preview.map { "Its deployments stop and its data is removed, without a backup. Pull request #\($0.number) gets no new preview until it is reopened." }
                    ?? "Its deployments stop and its volumes, variables and domains are removed. Running databases are backed up first.",
                name: e.name, action: "Delete Environment") {
                    struct Payload: Encodable, Sendable { let confirmName: String }
                    try await context.client.send("DELETE", "/projects/\(context.project.id.uuidString)/environments/\(e.id.uuidString)",
                                                  body: Payload(confirmName: e.name))
                    await reload()
                }
        }
        .alert("Not renamed", isPresented: Binding(present: $failure)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    @ViewBuilder
    private func row(_ e: ProjEnvironment) -> some View {
        #if os(macOS)
        if editing == e.id {
            editRow(e)
        } else {
            viewRow(e)
        }
        #else
        viewRow(e)
        #endif
    }

    #if os(macOS)
    /// The name in a field with ✓ and ×: Return saves, Escape leaves it as it was.
    private func editRow(_ e: ProjEnvironment) -> some View {
        let save = {
            guard !name.trimmingCharacters(in: .whitespaces).isEmpty, !saving else { return }
            Task {
                saving = true
                if await rename(e) { editing = nil }
                saving = false
            }
        }
        return HStack(spacing: 8) {
            DSTextField("Name", text: $name, autofocus: true, onSubmit: save)
                .frame(maxWidth: 320)
            DSIconButton(.check, label: "Save", size: .sm, iconSize: 16, action: save)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
            DSIconButton(.x, label: "Cancel", size: .sm, iconSize: 16) { editing = nil }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, KitInset.row)
        .frame(minHeight: 60)
        .onExitCommand { editing = nil }
    }
    #endif

    private func viewRow(_ e: ProjEnvironment) -> some View {
        let last = environments.count <= 1
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(e.name).font(.ui.body.weight(.medium)).foregroundStyle(Theme.fg)
                    if e.id == context.environmentID { ProjTag(text: "In view") }
                }
                Text("\(e.preview.map { "Preview of pull request #\($0.number), \($0.title) · " } ?? "")Created \(projRelative(e.createdAt))")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgSubtle)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            #if os(macOS)
            DSIconButton(.pencil, label: "Rename \(e.name)", size: .sm, iconSize: 16) { startRename(e) }
            DSIconButton(.trash, label: last ? "A project keeps at least one environment" : "Delete \(e.name)", size: .sm, iconSize: 16) {
                deleting = e
            }
            .disabled(last)
            #else
            Menu {
                Button("Rename…", systemImage: "pencil") { startRename(e) }
                Button("Delete…", systemImage: "trash", role: .destructive) { deleting = e }
                    .disabled(last)
            } label: {
                Image(systemName: "ellipsis").font(.ui.body).foregroundStyle(Theme.fgMuted).frame(width: 32, height: 32).contentShape(.rect)
            }
            .accessibilityLabel("\(e.name) actions")
            #endif
        }
        .padding(.horizontal, KitInset.row)
        .frame(minHeight: 60)
        .background(fresh == e.id ? Theme.success.opacity(0.08) : .clear)
        .animation(.easeOut(duration: 1.2), value: fresh)
        .contextMenu {
            Button("Rename…", systemImage: "pencil") { startRename(e) }
            Button(last ? "A project keeps at least one environment" : "Delete…", systemImage: "trash", role: .destructive) { deleting = e }
                .disabled(last)
        }
        .task(id: fresh) {
            guard fresh == e.id else { return }
            try? await Task.sleep(for: .seconds(2))
            fresh = nil
        }
    }

    private func startRename(_ e: ProjEnvironment) {
        name = e.name
        #if os(macOS)
        editing = e.id
        #else
        renaming = e
        #endif
    }

    @discardableResult
    private func rename(_ e: ProjEnvironment) async -> Bool {
        struct Payload: Encodable, Sendable { let name: String }
        let trimmed = String(name.trimmingCharacters(in: .whitespaces).prefix(60))
        guard !trimmed.isEmpty else { return false }
        if trimmed == e.name { return true }
        do {
            try await context.client.patch("/projects/\(context.project.id.uuidString)/environments/\(e.id.uuidString)", body: Payload(name: trimmed))
            fresh = e.id
            await reload()
            return true
        } catch {
            failure = error.localizedDescription
            return false
        }
    }
}
