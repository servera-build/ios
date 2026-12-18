import PhotosUI
import SwiftUI

/// General (GeneralSection.tsx): the logo, name, description and ID; build logs on GitHub; and the
/// move to another workspace when the person administers one.
struct ProjGeneralSection: View {
    let context: ProjectContext
    let detail: ProjDetail
    let reload: () async -> Void
    @Environment(Session.self) private var session
    @State private var name = ""
    @State private var description = ""
    @State private var saving = false
    @State private var saved = false
    @State private var failure: String?
    @State private var buildLogsBusy = false
    @State private var toast: Toast?

    private var project: ProjProject { detail.project }
    private var dirty: Bool { name.trimmingCharacters(in: .whitespaces) != project.name || description != project.description }

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        VStack(alignment: .leading, spacing: 28) {
            ProjSectionHeader(title: "General",
                              info: "The logo is shown next to the project's name everywhere: the bar, the project switcher, Projects and search. Any image is cropped to a square from its centre.")
            VStack(alignment: .leading, spacing: 14) {
                CardList {
                    FormRow(label: "Logo") {
                        ProjLogoPicker(context: context, logo: project.logo, label: project.name, changed: reload)
                    }
                    FieldRow(label: "Name", text: $name)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Description").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                        ProjInput(text: $description, axis: .vertical)
                            .lineLimit(2...5)
                    }
                    .padding(.horizontal, KitInset.row)
                    .padding(.vertical, 12)
                    ValueRow(label: "Project ID", value: project.id.uuidString.lowercased(), mono: true, copyable: true)
                }
                if let failure { Text(failure).font(.ui.footnote).foregroundStyle(Theme.danger) }
                Button(action: save) {
                    HStack(spacing: 8) {
                        if saving { ProgressView().tint(Theme.accentFg) }
                        if saved { Image(systemName: "checkmark") }
                        Text(saved ? "Saved" : "Save Changes")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!saved && (!dirty || name.trimmingCharacters(in: .whitespaces).isEmpty || saving))
                .sensoryFeedback(.success, trigger: saved) { _, new in new }
            }
            PaneSection("GitHub") {
                CardList {
                    ToggleRow(label: "Build logs on GitHub",
                              detail: "A failed build's last 50 lines in its check, for everyone who can read the repository. Private repositories only.",
                              isOn: Binding(get: { project.githubBuildLogs }, set: { setBuildLogs($0) }), disabled: buildLogsBusy)
                }
            }
            ProjMoveProject(context: context, project: project, reload: reload)
        }
        .toast($toast)
        .onAppear {
            name = project.name
            description = project.description
        }
        .task(id: saved) {
            guard saved else { return }
            try? await Task.sleep(for: .seconds(1.6))
            saved = false
        }
    }

    private struct Update: Encodable, Sendable {
        var name: String?
        var description: String?
        var githubBuildLogs: Bool?
    }

    private func save() {
        Task {
            saving = true
            defer { saving = false }
            do {
                try await context.client.patch("/projects/\(project.id.uuidString)",
                                               body: Update(name: String(name.trimmingCharacters(in: .whitespaces).prefix(80)), description: description))
                failure = nil
                saved = true
                await reload()
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func setBuildLogs(_ on: Bool) {
        Task {
            buildLogsBusy = true
            defer { buildLogsBusy = false }
            do {
                try await context.client.patch("/projects/\(project.id.uuidString)", body: Update(githubBuildLogs: on))
                await reload()
                toast = Toast(text: on ? "Failed builds show their log on GitHub" : "Build logs stay in Servera")
            } catch {
                toast = Toast(text: error.localizedDescription, failed: true)
            }
        }
    }
}

/// A square logo to tap (LogoPicker.tsx): the image or the placeholder, Change and Remove in its
/// menu. Any image is cropped to a 256-pixel square from its centre before it is uploaded.
struct ProjLogoPicker: View {
    let context: ProjectContext
    let logo: String?
    let label: String
    let changed: () async -> Void
    @State private var item: PhotosPickerItem?
    @State private var choosing = false
    @State private var busy = false
    @State private var failure: String?

    /// size-16 on the dashboard; 56 on the iPhone.
    #if os(macOS)
    private static let side: CGFloat = 64
    #else
    private static let side: CGFloat = 56
    #endif

    var body: some View {
        Menu {
            Button(logo == nil ? "Choose Image…" : "Change…", systemImage: "photo") { choosing = true }
            if logo != nil {
                Button("Remove", systemImage: "trash", role: .destructive) { Task { await remove() } }
            }
        } label: {
            ZStack {
                if logo != nil {
                    ProjectLogo(address: logo, installation: context.installation, size: Self.side)
                } else {
                    RoundedRectangle(cornerRadius: Theme.card)
                        .strokeBorder(Theme.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .frame(width: Self.side, height: Self.side)
                        .overlay {
                            #if os(macOS)
                            DSIcon(.imagePlus, size: 20).foregroundStyle(DS.fgSubtle)
                            #else
                            Image(systemName: "photo.badge.plus").font(.ui.title3).foregroundStyle(Theme.fgSubtle)
                            #endif
                        }
                }
                if busy {
                    RoundedRectangle(cornerRadius: Theme.control).fill(Theme.surface.opacity(0.8)).frame(width: Self.side, height: Self.side)
                    ProgressView()
                }
            }
            .contentShape(.rect)
        } primaryAction: {
            choosing = true
        }
        #if os(macOS)
        // The label drawn as it is (a dashed square, or the logo), not as a menu button.
        .menuStyle(.button).toggleStyle(.automatic)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        #endif
        .accessibilityLabel(logo == nil ? "Upload a logo for \(label)" : "Change the logo of \(label)")
        #if os(macOS)
        .imageFileImporter(isPresented: $choosing) { data in Task { await upload(data) } }
        #else
        .photosPicker(isPresented: $choosing, selection: $item, matching: .images)
        .onChange(of: item) {
            guard let item else { return }
            self.item = nil
            Task { await upload(try? await item.loadTransferable(type: Data.self)) }
        }
        #endif
        .alert("Logo not changed", isPresented: Binding(present: $failure)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func upload(_ data: Data?) async {
        busy = true
        defer { busy = false }
        do {
            guard let data, let image = UIImage(data: data),
                  let png = Self.square(image)
            else { throw APIError(status: 0, message: "The image could not be read.") }
            try await context.client.upload("PUT", "/projects/\(context.project.id.uuidString)/logo", data: png, type: "image/png")
            await changed()
        } catch {
            failure = error.localizedDescription
        }
    }

    private func remove() async {
        busy = true
        defer { busy = false }
        do {
            try await context.client.delete("/projects/\(context.project.id.uuidString)/logo")
            await changed()
        } catch {
            failure = error.localizedDescription
        }
    }

    /// The image's centre square, drawn at 256 pixels, as PNG (lib/logo.ts).
    #if os(iOS)
    static func square(_ image: UIImage) -> Data? {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let out: CGFloat = 256
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: out, height: out), format: format)
        let scale = out / side
        let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return renderer.pngData { _ in
            image.draw(in: CGRect(x: (out - drawn.width) / 2, y: (out - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
    }
    #else
    static func square(_ image: NSImage) -> Data? { MacImage.squarePNG(image, side: 256) }
    #endif
}

/// Move to another workspace (ADR 0042): offered once the person administers another workspace.
/// Nothing the project runs changes; only who sees it.
struct ProjMoveProject: View {
    let context: ProjectContext
    let project: ProjProject
    let reload: () async -> Void
    @Environment(Session.self) private var session
    @State private var to: UUID?
    @State private var confirming = false
    @State private var failure: String?

    private var targets: [Session.Workspace] {
        session.workspaces.filter { $0.id != project.workspaceId && ($0.role == "owner" || $0.role == "admin") }
    }

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        if !targets.isEmpty {
            let here = session.workspaces.first { $0.id == project.workspaceId }
            let target = targets.first { $0.id == to }
            PaneSection("Workspace") {
                Text("In \(Text(here?.name ?? "another workspace").fontWeight(.medium).foregroundStyle(Theme.fg)). Moving it changes who can see it; its services, domains and data stay as they are.")
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fgMuted)
                CardList {
                    PickerRow(label: "Move to workspace", selection: $to,
                              options: [(nil, "Choose a workspace…")] + targets.map { (Optional($0.id), $0.name) })
                }
                SmallButton(title: "Move") { confirming = true }
                    .disabled(to == nil)
            }
            .confirmationDialog("Move \(project.name) to \(target?.name ?? "")?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Move") { Task { await move() } }
            } message: {
                Text("Its services, domains, volumes and deployments stay as they are; people in that workspace will see it.")
            }
            .alert("Not moved", isPresented: Binding(present: $failure)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
        }
    }

    private struct Payload: Encodable, Sendable { let workspaceId: UUID }

    private func move() async {
        guard let to else { return }
        do {
            try await context.client.send("POST", "/projects/\(project.id.uuidString)/move", body: Payload(workspaceId: to))
            session.workspaceID = to
            self.to = nil
            await reload()
        } catch {
            failure = error.localizedDescription
        }
    }
}

#if os(macOS)
// MARK: - The Mac's look: GeneralSection.tsx.

extension ProjGeneralSection {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProjSectionHeader(title: "General",
                              info: "The logo is shown next to the project's name everywhere: the bar, the project switcher, Projects and search. Any image is cropped to a square from its centre.")
                .padding(.bottom, 24)
            HStack(alignment: .top, spacing: 24) {
                ProjLogoPicker(context: context, logo: project.logo, label: project.name, changed: reload)
                VStack(alignment: .leading, spacing: 20) {
                    DSField(label: "Name") { DSTextField("", text: $name) }
                    DSField(label: "Description") { DSTextArea(placeholder: "", text: $description, minHeight: 60) }
                    DSField(label: "Project ID") { DSCopyField(project.id.uuidString.lowercased(), label: "Copy project ID") }
                    if let failure { DSErrorState(message: failure) }
                    HStack {
                        Spacer()
                        DSButton(saved ? "Saved" : "Save Changes", variant: .primary, icon: saved ? .check : nil, loading: saving, action: save)
                            .disabled(!saved && (!dirty || name.trimmingCharacters(in: .whitespaces).isEmpty))
                            .keyboardShortcut("s")
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("GitHub").ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg)
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Build logs on GitHub").ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
                        Text("A failed build's last 50 lines in its check, for everyone who can read the repository. Private repositories only.")
                            .ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Toggle("Build logs on GitHub", isOn: Binding(get: { project.githubBuildLogs }, set: { setBuildLogs($0) }))
                        .toggleStyle(.ds).labelsHidden().disabled(buildLogsBusy)
                }
            }
            .padding(.top, 48)
            ProjMoveProject(context: context, project: project, reload: reload)
                .padding(.top, 48)
        }
        .toast($toast)
        .onAppear {
            name = project.name
            description = project.description
        }
        .task(id: saved) {
            guard saved else { return }
            try? await Task.sleep(for: .seconds(1.6))
            saved = false
        }
    }
}

extension ProjMoveProject {
    @ViewBuilder
    var macBody: some View {
        if !targets.isEmpty {
            let here = session.workspaces.first { $0.id == project.workspaceId }
            let target = targets.first { $0.id == to }
            VStack(alignment: .leading, spacing: 12) {
                Text("Workspace").ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg)
                Text("In \(Text(here?.name ?? "another workspace").fontWeight(.medium).foregroundStyle(DS.fg)). Moving it changes who can see it; its services, domains and data stay as they are.")
                    .ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                HStack(spacing: 12) {
                    DSSelect(selection: $to, options: [(value: nil, title: "Choose a workspace…")] + targets.map { (value: Optional($0.id), title: $0.name) })
                        .frame(maxWidth: 320)
                    DSButton("Move") { confirming = true }.disabled(to == nil)
                }
            }
            .dsConfirm(isPresented: $confirming, title: "Move \(project.name) to \(target?.name ?? "")?",
                       description: "Its services, domains, volumes and deployments stay as they are; people in that workspace will see it.",
                       confirmLabel: "Move") { Task { await move() } }
            .alert("Not moved", isPresented: Binding(present: $failure)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
        }
    }
}
#endif
