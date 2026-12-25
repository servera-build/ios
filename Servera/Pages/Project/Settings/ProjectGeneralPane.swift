import SwiftUI

/// What a project is called and looks like, where it is, what it has (`content`), and its end.
struct ProjectGeneralPane<Content: View>: View {
    let project: ProjectModel
    @ViewBuilder let content: Content
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @State private var moving = false
    @State private var deleting = false
    @State private var recent = false
    @State private var saving = false
    /// How much of it can be put back; nil until that is known.
    @State private var gone: Int?

    private var shelf: AddShelf { .of(project.installation) }

    var body: some View {
        if let details = project.project {
            let admin = session.administers(project)
            // Only the workspaces its admin may put it into.
            let elsewhere = admin ? session.workspaces.filter { $0.id != details.workspaceId && ["owner", "admin"].contains($0.role) } : []
            let here = session.workspaces.first { $0.id == details.workspaceId }
            Groups {
                Pane {
                    if admin { NameRow(project: project, name: details.name) } else { Row("Name", value: details.name) }
                    if admin || details.logo != nil { PictureRow(project: project, logo: details.logo, admin: admin) }
                    if !elsewhere.isEmpty { Row("Workspace", value: here?.name) { moving = true } }
                    // An older installation cannot save one.
                    if admin, shelf.offersTemplates(details.workspaceId) { ActionRow("Save as Template…") { saving = true } }
                }
                content
                // Whole or not at all: nothing in it moves when the count arrives.
                if let gone, gone > 0 || session.owns(project) {
                    Pane {
                        if gone > 0 { Row("Recently Deleted", value: Format.count(gone)) { recent = true } }
                        if session.owns(project) { ActionRow("Delete Project…", danger: true) { deleting = true } }
                    }
                }
            }
            .dialog(isPresented: $moving, size: .small) { MoveProjectDialog(project: project, name: details.name, from: here?.name, to: elsewhere) }
            .dialog(isPresented: $saving, size: .large) { SaveTemplateDialog(project: project, workspace: details.workspaceId, name: details.name) }
            .task(id: admin) {
                if admin, shelf.savesTemplates != true { await shelf.readSaved(details.workspaceId) }
                #if DEBUG
                if UserDefaults.standard.string(forKey: "show") == "save-template" { saving = true }
                #endif
            }
            .dialog(isPresented: $deleting, size: .small) { DeleteProjectDialog(project: project.id, name: details.name) }
            .dialog(isPresented: $recent, size: .large) { RecentlyDeletedDialog(project: project.id) }
            .task(id: recent) {
                let list: DeletedList? = try? await project.client.get("/deleted")
                withAnimation(.press) { gone = list?.items.count { $0.projectId == project.id } ?? 0 }
            }
        }
    }
}

extension Session {
    func role(in project: ProjectModel) -> String? { project.project.flatMap { p in workspaces.first { $0.id == p.workspaceId }?.role } }
    /// Variables and rows are there to open; until the project has come, they stay in the bar.
    func reads(_ project: ProjectModel) -> Bool { role(in: project) != "viewer" }
    /// May change the project's settings.
    func administers(_ project: ProjectModel) -> Bool { ["owner", "admin"].contains(role(in: project)) }
    /// May delete it.
    func owns(_ project: ProjectModel) -> Bool { role(in: project) == "owner" }
    func owns(_ project: ProjectSummary) -> Bool { workspaces.first { $0.id == project.workspaceId }?.role == "owner" }
    /// May change what runs in it.
    func deploys(in project: ProjectModel) -> Bool { role(in: project).map { $0 != "viewer" } ?? false }
}

// MARK: - Its name

/// The name saves when the field is left or Return is pressed, and says so with a check; Escape puts
/// back what it was. What cannot be saved stays in the field with the reason.
private struct NameRow: View {
    let project: ProjectModel
    let name: String
    @Environment(InstallationModel.self) private var model
    @Environment(\.isWide) private var wide
    @State private var draft: String?
    @State private var problem: String?
    @State private var saving = false
    @State private var saved = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Row("Name", stacks: true) {
                field.frame(maxWidth: wide ? 320 : .infinity)
            }
            if let problem {
                Text(problem).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: wide ? 320 : .infinity, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: wide ? .trailing : .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .onChange(of: focused) { if !focused { commit() } }
        #if os(macOS)
        .modifier(LeftByClick(active: focused) { focused = false })
        #endif
        .onDisappear(perform: commit)
    }

    private var field: some View {
        TextField("Name", text: Binding { draft ?? name } set: { text in
            // The field writes back what it shows when it gets the keyboard.
            guard draft != nil || text != name else { return }
            draft = String(text.prefix(80))
            problem = nil
            saved = false
        })
        .textFieldStyle(.plain)
        .type(.body)
        .foregroundStyle(.fg)
        .focused($focused)
        .submitLabel(.done)
        .onSubmit { commit() }
        .onKeyPress(.escape) {
            guard draft != nil else { return .ignored }
            draft = nil
            problem = nil
            return .handled
        }
        #if os(macOS)
        .onExitCommand { (draft, problem) = (nil, nil) }
        #endif
        .padding(.leading, 14)
        .padding(.trailing, 40)
        .frame(height: Size.field)
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .overlay(alignment: .trailing) {
            Group {
                if saving { Spinner(size: 14).foregroundStyle(.fgMuted) } else if saved, draft == nil { DrawnCheck().foregroundStyle(.success).accessibilityLabel("Saved") }
            }
            .padding(.trailing, 14)
        }
        .modifier(FieldGround(focused: focused, wrong: problem != nil))
        .accessibilityIdentifier("project-name")
    }

    private func commit() {
        guard let name = draft?.trimmingCharacters(in: .whitespacesAndNewlines), !saving else { return }
        if name == self.name { draft = nil; return }
        guard !name.isEmpty else { withAnimation(.surface) { problem = "It needs a name." }; return }
        saving = true
        Task {
            do {
                try await project.client.patch("/projects/\(project.id.uuidString)", body: ["name": name])
                async let details: Void = project.load()
                async let list: Void = model.load()
                _ = await (details, list)
                // Unless something else was typed in the meantime.
                if draft?.trimmingCharacters(in: .whitespacesAndNewlines) == name { draft = nil }
                saving = false
                saved = true
                try? await Task.sleep(for: .seconds(1.8))
                withAnimation(.press) { saved = false }
            } catch {
                saving = false
                withAnimation(.surface) { problem = error.said }
            }
        }
    }
}

#if os(macOS)
/// A click anywhere else leaves the field: on a Mac it would keep the keyboard, and nothing be saved.
private struct LeftByClick: ViewModifier {
    let active: Bool
    let leave: () -> Void
    @State private var frame = CGRect.zero
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .onChange(of: active) { if active { watch() } else { stop() } }
            .onDisappear(perform: stop)
    }

    private func watch() {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if let height = event.window?.contentView?.bounds.height,
               !frame.contains(CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)) { leave() }
            return event
        }
    }

    private func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }
}
#endif

// MARK: - Its picture

/// A field that shows it, and chooses another; what went wrong is read under it.
private struct PictureRow: View {
    let project: ProjectModel
    let logo: String?
    let admin: Bool
    @Environment(InstallationModel.self) private var model
    @Environment(\.isWide) private var wide
    @State private var choosing = false
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        if admin {
            VStack(alignment: .leading, spacing: 0) {
                Row("Icon", stacks: true) { field.frame(maxWidth: wide ? 320 : .infinity) }
                if let problem {
                    Text(problem).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: wide ? 320 : .infinity, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: wide ? .trailing : .leading)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                        .transition(.opacity)
                }
            }
            .imagePicker(isPresented: $choosing) { data in
                change {
                    guard let data, let image = UIImage(data: data), let png = Self.square(image) else {
                        throw APIError(status: 0, message: "This image cannot be read. Choose a PNG, JPEG or WebP file.")
                    }
                    try await project.client.upload("PUT", "/projects/\(project.id.uuidString)/logo", data: png, type: "image/png")
                }
            }
        } else {
            Row("Icon") { ProjectLogo(address: logo, installation: project.installation, size: 32) }
        }
    }

    private var field: some View {
        Button { choosing = true } label: {
            HStack(spacing: 10) {
                if working { Spinner(size: 16).foregroundStyle(.fgMuted) } else if logo != nil { ProjectLogo(address: logo, installation: project.installation, size: 20) }
                Text(logo == nil ? "Choose an image" : "Choose another image").type(.body).foregroundStyle(logo == nil ? .fgSubtle : .fg).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 14)
            .padding(.trailing, 40)
            .frame(height: Size.field)
            .contentShape(.rect)
            .modifier(FieldGround(focused: false))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if logo != nil, !working {
                IconButton(.x, "Remove") { change { try await project.client.delete("/projects/\(project.id.uuidString)/logo") } }.padding(.trailing, 4)
            }
        }
        .disabled(working)
        .accessibilityElement(children: .contain)
    }

    private func change(_ work: @escaping @MainActor () async throws -> Void) {
        working = true
        withAnimation(.surface) { problem = nil }
        Task {
            defer { working = false }
            do {
                try await work()
                async let details: Void = project.load()
                async let list: Void = model.load()
                _ = await (details, list)
            } catch { withAnimation(.surface) { problem = error.said } }
        }
    }

    /// The picture's centre square, 256 pixels a side, as PNG.
    private static func square(_ image: UIImage) -> Data? {
        #if os(macOS)
        return MacImage.squarePNG(image, side: 256)
        #else
        let side = min(image.size.width, image.size.height), out: CGFloat = 256
        guard side > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let drawn = CGSize(width: image.size.width * out / side, height: image.size.height * out / side)
        return UIGraphicsImageRenderer(size: CGSize(width: out, height: out), format: format).pngData { _ in
            image.draw(in: CGRect(x: (out - drawn.width) / 2, y: (out - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
        #endif
    }
}

// MARK: - Where it is

/// Moving a project to another workspace (ADR 0042): nothing it runs changes, only who sees it.
private struct MoveProjectDialog: View {
    let project: ProjectModel
    let name: String
    let from: String?
    let to: [Session.Workspace]
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: UUID?

    var body: some View {
        let target = to.first { $0.id == chosen } ?? to.first
        let several = to.count > 1
        DialogFrame(several ? "Move \(name)?" : "Move \(name) to \(target?.name ?? "")?",
                    text: "The people of \(from ?? "this workspace") no longer see it, those of \(several ? "the other workspace" : target?.name ?? "") do. What it runs stays as it is.") {
            if several {
                FormField("To") {
                    PickerButton("To", selection: Binding { target?.id } set: { chosen = $0 }, options: to.map { ($0.id, $0.name) }, asField: true)
                }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Move", .primary) {
                guard let target else { return }
                try await project.client.send("POST", "/projects/\(project.id.uuidString)/move", body: ["workspaceId": target.id.uuidString.lowercased()])
                // The window follows it: where it was, it is no longer on the list.
                session.workspaceID = target.id
                await project.load()
                await model.load()
                dismiss()
            }
        }
    }
}

// MARK: - Its end

extension WayBack {
    static let notBackedUp = "Backing up one of its databases failed, so nothing was deleted yet. "
    static let lost = "Deleted now, every change since its last backup is lost."
}

extension APIError {
    /// Why the last backup failed, where that kept something from being deleted.
    var noFinalBackup: String? {
        code == "final_backup_failed" ? (message ?? "").replacing("final backup failed, nothing was deleted: ", with: "") : nil
    }
}

extension InstallationModel {
    /// What deleting a project, or one of its environments, does to what runs in it: as little as is
    /// true of it.
    func whatStops(in id: UUID, environment: UUID? = nil) -> String {
        let project = projects?.first { $0.id == id }
        let services = environment.map { e in project?.environments?.first { $0.id == e }?.services } ?? project?.services
        if services == 0 { return "" }
        if let shown = project?.preview, !shown.contains(where: { $0.kind == "database" }) { return "Everything in it stops. " }
        return "Running databases are backed up once more, then everything in it stops. "
    }
}

/// Deletes a project, which can be put back for a while (ADR 0100). When a database cannot be backed
/// up first, nothing is deleted, and the dialog says why and offers to go on without that backup.
struct DeleteProjectDialog: View {
    let project: UUID
    let name: String
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var back = WayBack.unknown
    /// What the last backup failed with: it is another question then.
    @State private var failure: String?
    @State private var here = Here()

    var body: some View {
        Group {
            if let failure {
                QuestionFrame("Delete \(name) Without a Backup?", warning: true,
                              text: WayBack.notBackedUp + (back == .none ? WayBack.lost : back.words),
                              details: failure, action: "Delete Without Backup") { try await delete(skipping: true) }
            } else {
                QuestionFrame("Delete \(name)?", text: model.whatStops(in: project) + back.words,
                              action: "Delete", typing: back == .none ? name : nil) { try await delete(skipping: false) }
            }
        }
        .known(to: here)
        .task { back = await model.wayBack() }
    }

    private func delete(skipping: Bool) async throws {
        struct Confirmed: Encodable, Sendable { let confirmName: String; let skipFinalBackup: Bool }
        do {
            try await model.deleting(project) {
                try await model.installation.client().deleteAfterBackup("/projects/\(project.uuidString)", body: Confirmed(confirmName: name, skipFinalBackup: skipping))
            }
        } catch let error as APIError where error.noFinalBackup != nil {
            guard here.on else { toasts.show("\(name) was not deleted: \(error.noFinalBackup ?? "")", tone: .danger); return }
            withAnimation(.panel) { failure = error.noFinalBackup }
            return
        }
        dismiss()
        // Someone who went on to another page meanwhile stays there.
        if route.place.project == project { route.home() }
        model.sayDeleted(project, name: name, keeps: back != .none, toasts: toasts)
        await model.load()
    }
}
