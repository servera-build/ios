import SwiftUI

/// General: the service's name, renamed at once.
struct SvcGeneralSettings: View {
    let context: ServiceContext
    @State private var name = ""
    @State private var busy = false
    @Environment(\.svcToast) private var toast

    private var dirty: Bool {
        let n = name.trimmingCharacters(in: .whitespaces)
        return !n.isEmpty && n != context.service.name
    }

    var body: some View {
        SvcSetting("Name", detail: "Shown on the canvas and in logs.", keywords: "rename service") {
            HStack(spacing: 8) {
                SvcTextField(placeholder: "Service name", text: $name)
                    .onSubmit(rename)
                    .accessibilityLabel("Service name")
                if dirty {
                    SmallButton(title: "Rename", primary: true, busy: busy, action: rename)
                }
            }
        }
        .onAppear { name = context.service.name }
        .onChange(of: context.service.name) { name = context.service.name }
    }

    private func rename() {
        guard dirty else { return }
        let new = String(name.trimmingCharacters(in: .whitespaces).prefix(64))
        Task {
            busy = true
            defer { busy = false }
            if await svcRun(toast, success: "Service renamed", {
                try await context.client.patch("/services/\(context.service.id.uuidString)", body: ["name": new])
            }) {
                await context.reload()
            }
        }
    }
}

/// The Danger Zone: deleting the service once its name is typed. A database is backed up first;
/// when that backup fails nothing is deleted, and a second question offers to delete without it.
struct SvcDangerSettings: View {
    let context: ServiceContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var backupFailed: String?
    /// The final backup's failure, asked about once the name sheet has gone.
    @State private var pendingFailure: String?
    @State private var failure: String?

    private var isDatabase: Bool { context.service.kind == "database" }

    var body: some View {
        SvcSetting(title: "Delete service",
                   detail: isDatabase ? "Stops it in every environment after a final backup, and removes it."
                       : "Stops it in every environment and removes it with its deployments and variables.",
                   keywords: "remove destroy") {
            #if os(macOS)
            DSButton("Delete Service", variant: .destructive, size: .sm) { confirming = true }.fixedSize()
            #else
            Button("Delete Service", role: .destructive) { confirming = true }
                .font(.ui.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Theme.danger, in: .rect(cornerRadius: Theme.control))
                .fixedSize()
            #endif
        } content: {
            if let failure { SvcFailure(text: failure) }
        }
        .sheet(isPresented: $confirming, onDismiss: {
            backupFailed = pendingFailure
            pendingFailure = nil
        }) {
            TypeToConfirmSheet(title: "Delete \(context.service.name)?",
                               message: isDatabase ? "A final backup is taken first. Large databases take a while." : "Running deployments stop in every environment.",
                               name: context.service.name, action: "Delete Service") {
                try await delete(skipBackup: false)
            }
        }
        .alert("\(context.service.name) couldn't be backed up", isPresented: Binding(get: { backupFailed != nil }, set: { if !$0 { backupFailed = nil } })) {
            Button("Delete Without Backup", role: .destructive) {
                Task {
                    do {
                        try await delete(skipBackup: true)
                        backupFailed = pendingFailure
                        pendingFailure = nil
                    } catch {
                        failure = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nothing was deleted, and earlier backups are kept. Deleting it now loses every change since its last backup.\n\n\(backupFailed ?? "")")
        }
    }

    private struct DeleteBody: Encodable, Sendable {
        let confirmName: String
        let skipFinalBackup: Bool
    }

    private func delete(skipBackup: Bool) async throws {
        do {
            try await context.client.send("DELETE", "/services/\(context.service.id.uuidString)",
                                          body: DeleteBody(confirmName: context.service.name, skipFinalBackup: skipBackup))
        } catch let error as APIError where error.code == "final_backup_failed" {
            // The name was typed already: the second question does not ask for it again.
            pendingFailure = (error.message ?? "").replacingOccurrences(of: "final backup failed, nothing was deleted: ", with: "")
            return
        }
        SvcEvents.post()
        await context.reload()
        // A phone shows the panel in a sheet: the service is gone, so it closes.
        if sizeClass == .compact { dismiss() }
    }
}
