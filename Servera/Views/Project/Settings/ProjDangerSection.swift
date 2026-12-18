import SwiftUI

/// What cannot be undone (DangerSection.tsx): removing services one by one, or the whole project.
/// A database is backed up first; when that backup fails nothing is deleted, and the person may
/// then delete without it, knowingly.
struct ProjDangerSection: View {
    let context: ProjectContext
    let project: ProjProject
    @Environment(AppModel.self) private var model
    @State private var services: Loadable<[ProjCanvas.Item]> = .loading
    @State private var removing: ProjCanvas.Item?
    @State private var deletingProject = false
    /// The project is gone: the screen closes once the confirmation has.
    @State private var gone = false
    /// Why the final backup failed, for the second question: delete without it?
    @State private var backupFailed: BackupFailure?

    struct BackupFailure: Identifiable {
        let id = UUID()
        let name: String
        let serviceID: UUID?
        let reason: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ProjSectionHeader(title: "Danger Zone")
            PaneSection("Services") {
                LoadableView(state: services, skeletonRows: 2, retry: load) { list in
                    CardList {
                        ForEach(list) { s in
                            HStack(spacing: 14) {
                                s.icon
                                Text(s.service.name).font(.ui.body.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                                Spacer(minLength: 8)
                                Button("Delete", role: .destructive) { removing = s }
                                    .font(.ui.subheadline.weight(.medium))
                                    .foregroundStyle(Theme.danger)
                                    .accessibilityLabel("Delete \(s.service.name)")
                            }
                            .padding(.horizontal, KitInset.row)
                            .frame(minHeight: 60)
                        }
                        if list.isEmpty { EmptyRow(text: "No services") }
                    }
                }
            }
            PaneSection("Project") {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Delete \(Text(project.name).fontWeight(.semibold)) with every service and its data in every environment.")
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fg)
                    Button("Delete Project", role: .destructive) { deletingProject = true }
                        .font(.ui.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, KitInset.row)
                        .frame(height: 40)
                        .background(Theme.danger, in: .rect(cornerRadius: Theme.control))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Theme.danger.opacity(0.07), in: .rect(cornerRadius: Theme.card))
                .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.danger.opacity(0.25), lineWidth: 1))
            }
        }
        .task { await load() }
        .sheet(item: $removing) { s in
            TypeToConfirmSheet(title: "Delete \(s.service.name)?",
                               message: s.service.kind == "database" ? "A final backup is taken first. Large databases take a while."
                                   : "Running deployments stop in every environment.",
                               name: s.service.name, action: "Delete Service") {
                try await deleteService(s.id, name: s.service.name, skipBackup: false)
            }
        }
        .sheet(isPresented: $deletingProject, onDismiss: { if gone { leave() } }) {
            TypeToConfirmSheet(title: "Delete \(project.name)?",
                               message: "Running databases are backed up first. This cannot be undone from the dashboard.",
                               name: project.name, action: "Delete Project") {
                try await deleteProject(skipBackup: false)
            }
        }
        .alert(backupFailed.map { $0.serviceID == nil ? "A database couldn't be backed up" : "\($0.name) couldn't be backed up" } ?? "",
               isPresented: Binding(present: $backupFailed), presenting: backupFailed) { f in
            Button("Cancel", role: .cancel) {}
            Button("Delete Without Backup", role: .destructive) {
                Task {
                    if let id = f.serviceID {
                        try? await deleteService(id, name: f.name, skipBackup: true)
                    } else {
                        try? await deleteProject(skipBackup: true)
                        if gone { leave() }
                    }
                }
            }
        } message: { f in
            Text("Nothing was deleted, and earlier backups are kept. \(f.serviceID == nil ? "Deleting the project now loses every change since that database's last backup." : "Deleting it now loses every change since its last backup.")\n\n\(f.reason)")
        }
    }

    /// Back to the installation's projects: the project is gone.
    private func leave() {
        model.open(Destination(installationID: context.installation.id))
    }

    private func load() async {
        do {
            services = .loaded(try await context.client.projCanvas(context).services)
        } catch {
            services = .failed(error.localizedDescription)
        }
    }

    private struct Confirm: Encodable, Sendable {
        let confirmName: String
        let skipFinalBackup: Bool
    }

    /// The reason a final backup failed, when that is why nothing was deleted.
    private static func backupFailure(_ error: Error) -> String? {
        guard let e = error as? APIError, e.code == "final_backup_failed" else { return nil }
        return (e.message ?? "").replacingOccurrences(of: "final backup failed, nothing was deleted: ", with: "")
    }

    private func deleteService(_ id: UUID, name: String, skipBackup: Bool) async throws {
        do {
            try await context.client.send("DELETE", "/services/\(id.uuidString)", body: Confirm(confirmName: name, skipFinalBackup: skipBackup))
            await load()
        } catch {
            guard let reason = Self.backupFailure(error) else { throw error }
            backupFailed = BackupFailure(name: name, serviceID: id, reason: reason)
        }
    }

    private func deleteProject(skipBackup: Bool) async throws {
        do {
            try await context.client.send("DELETE", "/projects/\(project.id.uuidString)", body: Confirm(confirmName: project.name, skipFinalBackup: skipBackup))
            // Back to the projects, once the confirmation has closed.
            gone = true
        } catch {
            guard let reason = Self.backupFailure(error) else { throw error }
            backupFailed = BackupFailure(name: project.name, serviceID: nil, reason: reason)
        }
    }
}
