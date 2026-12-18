import PhotosUI
import SwiftUI

/// Settings → Workspace → General (WorkspaceSection.tsx): the workspace's logo and name, who is in
/// it, and deleting it.
struct SetWorkspacePane: View {
    let workspace: Session.Workspace
    @Environment(Session.self) private var session
    @State private var members: SetMembers?
    @State private var projects: [SetProject]?
    @State private var toast: Toast?

    var body: some View {
        SetPaneBody(pane: .workspace) {
            CardList {
                SetLogoRow(workspace: workspace, toast: $toast)
                SetNameRow(workspace: workspace)
            }
            SetSection("Workspace management") {
                CardList {
                    membersRow
                    if workspace.role == "owner" {
                        SetDeleteWorkspaceRow(workspace: workspace, projects: projects, toast: $toast)
                    }
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .toast($toast)
    }

    private var membersRow: some View {
        NavigationLink(value: SetPane.members) {
            #if os(macOS)
            // WorkspaceSection.tsx's MembersRow: a setting row with 32-point initials and a chevron.
            FormRow(label: "Members", detail: membersLine) {
                HStack(spacing: 12) {
                    HStack(spacing: -8) {
                        ForEach((members?.members ?? []).prefix(4)) { m in
                            SetInitials(name: m.name.isEmpty ? m.email : m.name, size: 32)
                                .overlay(Circle().strokeBorder(DS.bg, lineWidth: 2))
                        }
                    }
                    DSIcon(.chevronRight, size: 16).foregroundStyle(DS.fgSubtle)
                }
            }
            .contentShape(.rect)
            #else
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Members").font(.ui.subheadline).foregroundStyle(Theme.fg)
                    Text(membersLine).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
                Spacer(minLength: 8)
                HStack(spacing: -8) {
                    ForEach((members?.members ?? []).prefix(4)) { m in
                        SetInitials(name: m.name.isEmpty ? m.email : m.name, size: 28)
                            .overlay(Circle().strokeBorder(Theme.bg, lineWidth: 2))
                    }
                }
                Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
            }
            .padding(.horizontal, KitInset.row)
            .padding(.vertical, 12)
            .frame(minHeight: 52)
            .contentShape(.rect)
            #endif
        }
        .buttonStyle(.plain)
    }

    /// "Only you have access.", "3 members, 1 invitation waiting."
    private var membersLine: String {
        guard let members else { return " " }
        let invites = members.invites?.count ?? 0
        if members.members.count <= 1 {
            return "Only you have access" + (invites > 0 ? "; \(invites) \(invites == 1 ? "invitation is" : "invitations are") waiting." : ".")
        }
        return "\(members.members.count) members" + (invites > 0 ? ", \(setCount(invites, "invitation", "invitations")) waiting." : ".")
    }

    private func load() async {
        async let m: SetMembers? = try? session.client.get("/workspaces/\(workspace.id.uuidString)/members")
        async let p: [SetProject]? = try? session.client.get("/projects")
        let (loadedMembers, loadedProjects) = await (m, p)
        if let loadedMembers { members = loadedMembers }
        if let loadedProjects { projects = loadedProjects }
    }
}

/// The logo, as the bar shows it, with Upload (or Replace and Remove).
private struct SetLogoRow: View {
    let workspace: Session.Workspace
    @Binding var toast: Toast?
    @Environment(Session.self) private var session
    @State private var picked: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var uploading = false
    @State private var removing = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        let pick = workspace.logo == nil ? "Upload Logo" : "Replace Logo"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                logo
                    .overlay {
                        PhotosPicker(selection: $picked, matching: .images) { Color.clear.contentShape(.rect) }
                            .accessibilityLabel(workspace.logo == nil ? "Upload a logo" : "Replace the logo")
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Workspace logo").font(.ui.subheadline).foregroundStyle(Theme.fg)
                    Text("PNG, JPEG or WebP, cropped to a square. Shown next to the name in the bar.")
                        .font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                PhotosPicker(selection: $picked, matching: .images) {
                    Text(pick)
                        .font(.ui.subheadline.weight(.medium))
                        .foregroundStyle(Theme.fg)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
                        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                }
                .disabled(uploading)
                if workspace.logo != nil {
                    Button("Remove") { Task { await remove() } }
                        .font(.ui.subheadline.weight(.medium))
                        .foregroundStyle(Theme.fgMuted)
                        .padding(.horizontal, 8)
                        .disabled(removing)
                }
            }
            .padding(.leading, 78)
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, KitInset.settingRow)
        .task(id: workspace.logo) {
            guard let address = workspace.logo, !address.isEmpty else { image = nil; return }
            if let data = try? await session.client.data(at: address) { image = UIImage(data: data) }
        }
        .onChange(of: picked) {
            guard let picked else { return }
            Task { await upload(picked) }
        }
    }

    private var logo: some View {
        ZStack {
            if let image, workspace.logo != nil {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: Theme.card)
                    .strokeBorder(Theme.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .overlay {
                        #if os(macOS)
                        DSIcon(.imagePlus, size: 20).foregroundStyle(DS.fgSubtle)
                        #else
                        Image(systemName: "photo.badge.plus").font(.ui.title3).foregroundStyle(Theme.fgSubtle)
                        #endif
                    }
            }
            if uploading {
                Theme.surface.opacity(0.8)
                ProgressView()
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(.rect(cornerRadius: Theme.card))
        .overlay { if image != nil, workspace.logo != nil { RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1) } }
    }

    /// The picture's centre as a 256-pixel square PNG: what the server keeps as the logo.
    private func upload(_ item: PhotosPickerItem) async {
        uploading = true
        defer { uploading = false; picked = nil }
        guard let data = try? await item.loadTransferable(type: Data.self), let source = UIImage(data: data),
              let png = Self.square(source) else {
            toast = Toast(text: "This image cannot be read. Choose a PNG, JPEG or WebP file.", failed: true)
            return
        }
        do {
            try await session.client.upload("PUT", "/workspaces/\(workspace.id.uuidString)/logo", data: png, type: "image/png")
            image = UIImage(data: png)
            await session.load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func remove() async {
        removing = true
        defer { removing = false }
        do {
            try await session.client.delete("/workspaces/\(workspace.id.uuidString)/logo")
            await session.load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    #if os(iOS)
    static func square(_ image: UIImage) -> Data? {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format)
        let scale = 256 / side
        let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return renderer.pngData { _ in
            image.draw(in: CGRect(x: (256 - drawn.width) / 2, y: (256 - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
    }
    #else
    static func square(_ image: NSImage) -> Data? { MacImage.squarePNG(image, side: 256) }
    #endif
}

/// The name, saved when Return is pressed or the field is left, with a check when it is.
private struct SetNameRow: View {
    let workspace: Session.Workspace
    @Environment(Session.self) private var session
    @State private var name: String
    @State private var saving = false
    @State private var saved = false
    @State private var failure: String?
    @FocusState private var focused: Bool

    init(workspace: Session.Workspace) {
        self.workspace = workspace
        _name = State(initialValue: workspace.name)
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
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Workspace name").font(.ui.subheadline).foregroundStyle(Theme.fg)
                Text("Shown in the workspace switcher and to everyone in it.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
            }
            HStack {
                TextField("Workspace name", text: $name)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { Task { await commit() } }
                    .onChange(of: name) { if name.count > 60 { name = String(name.prefix(60)) } }
                if saving { ProgressView().controlSize(.small) }
                if saved {
                    Image(systemName: "checkmark").foregroundStyle(Theme.success).transition(.scale.combined(with: .opacity))
                        .accessibilityLabel("Saved")
                }
            }
            .font(.ui.body)
            .foregroundStyle(Theme.fg)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Theme.field, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
            if let failure { Text(failure).font(.ui.caption).foregroundStyle(Theme.danger) }
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, KitInset.settingRow)
        .onChange(of: focused) { if !focused { Task { await commit() } } }
        .sensoryFeedback(.success, trigger: saved) { _, new in new }
        .animation(.snappy, value: saved)
    }

    private func commit() async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { name = workspace.name; return }
        guard trimmed != workspace.name, !saving else { return }
        saving = true
        failure = nil
        defer { saving = false }
        do {
            struct Body: Encodable { let name: String }
            try await session.client.patch("/workspaces/\(workspace.id.uuidString)", body: Body(name: trimmed))
            await session.load()
            saved = true
            try? await Task.sleep(for: .seconds(1.8))
            saved = false
        } catch {
            name = workspace.name
            failure = error.localizedDescription
        }
    }
}

/// Deleting the workspace: what stands in the way, if anything, and the name typed to confirm.
private struct SetDeleteWorkspaceRow: View {
    let workspace: Session.Workspace
    let projects: [SetProject]?
    @Binding var toast: Toast?
    @Environment(Session.self) private var session
    @State private var why = false
    @State private var confirming = false

    private var count: Int { (projects ?? []).filter { $0.workspaceId == workspace.id }.count }
    private var last: Bool { session.workspaces.count <= 1 }
    private var blocked: String? {
        last ? "This is your only workspace." : count > 0 ? "It has \(setCount(count, "project", "projects"))." : nil
    }

    var body: some View {
        FormRow(label: "Delete workspace", detail: blocked ?? "It has no projects. Its members lose it from their lists.") {
            if blocked != nil {
                Button { why = true } label: {
                    HStack(spacing: 3) {
                        Text("View requirements")
                        Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold))
                    }
                    .font(.ui.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fg)
                }
                .buttonStyle(.plain)
            } else {
                Button("Delete Workspace…", role: .destructive) { confirming = true }
                    .font(.ui.subheadline.weight(.medium))
                    .disabled(projects == nil)
            }
        }
        .sheet(isPresented: $why) { requirements }
        .sheet(isPresented: $confirming) {
            TypeToConfirmSheet(title: "Delete \(workspace.name)?", message: "Its members lose it from their lists. It cannot be undone.",
                               name: workspace.name, action: "Delete Workspace") {
                try await session.client.delete("/workspaces/\(workspace.id.uuidString)")
                if let next = session.workspaces.first(where: { $0.id != workspace.id }) { session.workspaceID = next.id }
                await session.load()
                toast = Toast(text: "\(workspace.name) deleted")
            }
        }
    }

    private var requirements: some View {
        SetSheet(title: "Before deleting this workspace", cancel: "Done") {
            VStack(alignment: .leading, spacing: 16) {
                requirement(done: !last, "Another workspace to stay in: create one from the workspace menu in the bar.")
                requirement(done: count == 0, "No projects in it: move each to another workspace (the project's Settings → General) or delete it."
                            + (count > 0 ? " It has \(count) now." : ""))
            }
        }
        .presentationDetents([.medium])
    }

    private func requirement(done: Bool, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                if done {
                    Circle().fill(Theme.success)
                    Image(systemName: "checkmark").font(.ui.caption2.weight(.heavy)).foregroundStyle(Theme.bg)
                } else {
                    Circle().strokeBorder(Theme.borderStrong, lineWidth: 1.5)
                }
            }
            .frame(width: 20, height: 20)
            .accessibilityLabel(done ? "Done" : "Not yet")
            Text(text).font(.ui.subheadline).foregroundStyle(Theme.fg).fixedSize(horizontal: false, vertical: true)
        }
    }
}

#if os(macOS)
// The dashboard's setting rows (Pane.tsx's SettingRow): what it is on the left, its control on the right.

extension SetLogoRow {
    var macBody: some View {
        HStack(spacing: 24) {
            logo
                .overlay {
                    PhotosPicker(selection: $picked, matching: .images) { Color.clear.contentShape(.rect) }
                        .accessibilityLabel(workspace.logo == nil ? "Upload a logo" : "Replace the logo")
                }
            VStack(alignment: .leading, spacing: 4) {
                Text("Workspace logo").ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
                Text("PNG, JPEG or WebP, cropped to a square. Shown next to the name in the bar.")
                    .ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                if workspace.logo != nil {
                    DSButton("Remove", variant: .ghost, loading: removing) { Task { await remove() } }
                }
                PhotosPicker(selection: $picked, matching: .images) {
                    Text(workspace.logo == nil ? "Upload Logo" : "Replace Logo")
                }
                .buttonStyle(.ds(.outline, loading: uploading))
            }
            .fixedSize()
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, 24)
        .task(id: workspace.logo) {
            guard let address = workspace.logo, !address.isEmpty else { image = nil; return }
            if let data = try? await session.client.data(at: address) { image = UIImage(data: data) }
        }
        .onChange(of: picked) {
            guard let picked else { return }
            Task { await upload(picked) }
        }
    }
}

extension SetNameRow {
    var macBody: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Workspace name").ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
                Text("Shown in the workspace switcher and to everyone in it.").ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                if let failure { Text(failure).ds(DS.Text.xs).foregroundStyle(DS.danger) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DSTextField("Workspace name", text: $name, onSubmit: { Task { await commit() } })
                .focused($focused)
                .overlay(alignment: .trailing) {
                    Group {
                        if saving { DSSpinner(size: 14) }
                        else if saved { DSIcon(.check, size: 16).foregroundStyle(DS.success).accessibilityLabel("Saved") }
                    }
                    .padding(.trailing, 12)
                }
                .frame(width: 320)
                .onChange(of: name) { if name.count > 60 { name = String(name.prefix(60)) } }
                .onChange(of: focused) { if !focused { Task { await commit() } } }
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, 24)
    }
}
#endif
