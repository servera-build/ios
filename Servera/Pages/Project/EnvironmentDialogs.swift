import SwiftUI

/// A new environment, empty or as another one is.
struct NewEnvironmentDialog: View {
    let project: ProjectModel
    /// Who asked shows the new one itself; else the window goes to it.
    var made: ((UUID) -> Void)?
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var from: UUID?
    @State private var problem: String?

    init(project: ProjectModel, made: ((UUID) -> Void)? = nil) {
        self.project = project
        self.made = made
        let own = project.environments.filter { $0.preview == nil }
        _from = State(initialValue: (own.first { $0.id == project.environmentID } ?? own.first)?.id)
    }

    var body: some View {
        DialogFrame("New Environment") {
            VStack(alignment: .leading, spacing: 20) {
                FormField("Name", error: problem, wants: trimmed.isEmpty ? "Enter a name" : nil) {
                    Field("Name", text: $name, prompt: "staging", wrong: problem != nil, focusesFirst: true).asIdentifier()
                }
                FormField("Copy from", hint: from == nil ? "The same services, each still to be set up" : "Its services and variables, without data, domains and sealed values") {
                    PickerButton("Copy from", selection: $from,
                                 options: project.environments.filter { $0.preview == nil }.map { (Optional($0.id), $0.name) } + [(nil, "Empty environment")], asField: true)
                }
            }
            .onChange(of: name) { problem = nil }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Create", .primary) { await create() }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private func create() async {
        struct Wanted: Encodable, Sendable { let name: String; let from: UUID? }
        do {
            let new: ProjEnvironment = try await project.client.call("POST", "/projects/\(project.id.uuidString)/environments", body: Wanted(name: String(trimmed.prefix(60)), from: from))
            await project.load()
            dismiss()
            if let made { made(new.id) } else { route.go { $0.environment = new.id } }
        } catch { withAnimation(.surface) { problem = error.said } }
    }
}

struct RenameEnvironmentDialog: View {
    let project: ProjectModel
    let environment: ProjEnvironment
    let renamed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var problem: String?

    var body: some View {
        DialogFrame("Rename \(environment.name)") {
            FormField("Name", error: problem, wants: trimmed.isEmpty ? "Enter a name" : nil) {
                Field("Name", text: $name, wrong: problem != nil, focusesFirst: true).asIdentifier()
            }
            .onChange(of: name) { problem = nil }
            .onAppear { name = environment.name }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Rename", .primary) { await rename() }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private func rename() async {
        guard trimmed != environment.name else { return dismiss() }
        do {
            try await project.client.patch("/projects/\(project.id.uuidString)/environments/\(environment.id.uuidString)", body: ["name": String(trimmed.prefix(60))])
            await project.load()
            dismiss()
            renamed()
        } catch { withAnimation(.surface) { problem = error.said } }
    }
}

/// Deletes an environment, which can be put back for a while (ADR 0100). A preview cannot: its data is
/// a pull request's, and is not backed up (ADR 0041). When a database cannot be backed up first, nothing
/// is deleted: the dialog says why, and offers to go on without that backup.
struct DeleteEnvironmentDialog: View {
    let project: ProjectModel
    let environment: ProjEnvironment
    var deleted: () async -> Void = {}
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss
    @State private var back = WayBack.unknown
    /// What the last backup failed with: it is another question then.
    @State private var failure: String?
    @State private var here = Here()

    var body: some View {
        Group {
            if let failure {
                QuestionFrame("Delete \(environment.name) Without a Backup?", warning: true, text: WayBack.notBackedUp + (back == .none ? WayBack.lost : back.words),
                              details: failure, action: "Delete Without Backup") { try await delete(skipping: true) }
            } else if let preview = environment.preview {
                QuestionFrame("Delete the Preview of #\(preview.number)?",
                              text: "It stops and its data goes, without a backup. The pull request gets a new one when it is reopened.", action: "Delete") { try await delete() }
            } else {
                QuestionFrame("Delete \(environment.name)?", text: model.whatStops(in: project.id, environment: environment.id) + back.words,
                              action: "Delete", typing: back == .none ? environment.name : nil) { try await delete() }
            }
        }
        .known(to: here)
        .task { back = await model.wayBack() }
    }

    private func delete(skipping: Bool = false) async throws {
        struct Confirmed: Encodable, Sendable { let confirmName: String; let skipFinalBackup: Bool }
        do {
            try await model.deleting(environment.id) {
                try await project.client.deleteAfterBackup("/projects/\(project.id.uuidString)/environments/\(environment.id.uuidString)",
                                                           body: Confirmed(confirmName: environment.name, skipFinalBackup: skipping))
            }
        } catch let error as APIError where error.noFinalBackup != nil {
            guard here.on else { toasts.show("\(environment.name) was not deleted: \(error.noFinalBackup ?? "")", tone: .danger); return }
            withAnimation(.panel) { failure = error.noFinalBackup }
            return
        }
        // The window may have it in view behind the settings.
        if route.place.environment == environment.id { route.settle { $0.environment = nil } }
        await project.load()
        await deleted()
        dismiss()
        if environment.preview == nil { model.sayDeleted(environment.id, name: environment.name, keeps: back != .none, toasts: toasts) }
    }
}
