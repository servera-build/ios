import SwiftUI

/// The menu bar's Servera: how each installation is doing (projects failing, deploys under way),
/// with a way to each failing project and to the app.
struct MacStatusMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var notifier = LiveNotifier.shared

    private var installations: [Installation] { model.installations.filter { !$0.isDemo } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if installations.isEmpty {
                Text("No installation connected")
                    .font(.callout)
                    .foregroundStyle(Theme.fgMuted)
                    .padding(14)
            }
            ForEach(installations) { installation in
                section(installation)
                if installation.id != installations.last?.id { Divider().padding(.horizontal, 10) }
            }
            Divider().padding(.horizontal, 10)
            VStack(alignment: .leading, spacing: 2) {
                menuButton("Open Servera", systemImage: "macwindow") { show(nil) }
                menuButton("Settings…", systemImage: "gearshape") {
                    MacSettingsState.shared.open()
                }
                menuButton("Quit Servera", systemImage: "power") { NSApp.terminate(nil) }
            }
            .padding(6)
        }
        .frame(width: 320)
    }

    @ViewBuilder
    private func section(_ installation: Installation) -> some View {
        let projects = notifier.projects[installation.id]
        let failing = (projects ?? []).filter { $0.failing > 0 }
        let deploying = (projects ?? []).filter { $0.deploying > 0 && $0.failing == 0 }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(projects == nil ? Theme.fgSubtle : failing.isEmpty ? Theme.success : Theme.danger)
                    .frame(width: 8, height: 8)
                Text(installation.title).font(.callout.weight(.semibold)).foregroundStyle(Theme.fg)
                Spacer()
                if let at = notifier.checkedAt[installation.id] {
                    Text(at, style: .relative).font(.caption).foregroundStyle(Theme.fgSubtle)
                }
            }
            Text(installation.local != nil && !MacHome.shared.running ? MacHome.shared.stateLine : statusLine(projects: projects, failing: failing.count, deploying: deploying.count))
                .font(.caption)
                .foregroundStyle(Theme.fgMuted)
            ForEach(failing + deploying) { project in
                Button {
                    show(Destination(installationID: installation.id, projectID: project.id))
                } label: {
                    HStack(spacing: 8) {
                        ProjectLogo(address: project.logo, installation: installation, size: 18)
                        Text(project.name).foregroundStyle(Theme.fg).lineLimit(1)
                        Spacer()
                        if project.failing > 0 {
                            Text("\(project.failing) failing").foregroundStyle(Theme.danger)
                        } else {
                            Text("Deploying").foregroundStyle(Theme.fgMuted)
                        }
                    }
                    .font(.callout)
                    .padding(.vertical, 4)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
    }

    private func statusLine(projects: [ProjectSummary]?, failing: Int, deploying: Int) -> String {
        guard let projects else { return "Checking…" }
        if failing == 0 && deploying == 0 { return "All \(projects.count) projects operational" }
        var parts: [String] = []
        if failing > 0 { parts.append(failing == 1 ? "1 project failing" : "\(failing) projects failing") }
        if deploying > 0 { parts.append("\(deploying) deploying") }
        return parts.joined(separator: " · ")
    }

    private func menuButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        MacMenuRow(title: title, systemImage: systemImage, action: action)
    }

    private func show(_ destination: Destination?) {
        NSApp.activate()
        if !NSApp.windows.contains(where: { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }) {
            openWindow(id: "main")
        }
        if let destination { model.open(destination) }
    }
}

private struct MacMenuRow: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .foregroundStyle(Theme.fg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(hovering ? Theme.surface3 : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// The menu bar icon: the Servera mark, or a warning while a project is failing.
struct MacStatusIcon: View {
    @State private var notifier = LiveNotifier.shared

    private var failing: Bool { notifier.projects.values.contains { $0.contains { $0.failing > 0 } } }

    var body: some View {
        if failing {
            Image(systemName: "exclamationmark.triangle.fill")
        } else {
            Image(nsImage: Self.mark)
        }
    }

    @MainActor static let mark: NSImage = makeMark()

    @MainActor private static func makeMark() -> NSImage {
        let renderer = ImageRenderer(content: Mark().foregroundStyle(.black).frame(width: 16, height: 16))
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage(systemSymbolName: "circle", accessibilityDescription: nil)!
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = true
        return image
    }
}
