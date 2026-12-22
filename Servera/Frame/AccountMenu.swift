import SwiftUI

extension AppLinks {
    static let guides = URL(string: "https://github.com/servera-build/servera/tree/main/docs/guides")!
}

/// Who is signed in, what is theirs wherever they are, and the way out.
struct AccountMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @AppStorage("appearance") private var appearance = "automatic"

    private var installation: Installation { model.installation }
    private var name: String { [session.user?.name, installation.userName, session.user?.email].compactMap { $0 }.first { !$0.isEmpty } ?? "Account" }

    var body: some View {
        Menu {
            Section { Button(name) { route.open(settings: .you) } }
            // Outside a project the path names these, and is the menu of the others.
            if route.place.project != nil {
                let workspaces = session.workspaces.count > 1, installations = app.installations.count > 1
                if workspaces { Section { WorkspaceChoice() } }
                if installations { Section(workspaces ? "Installations" : "") { InstallationChoice() } }
            }
            Section {
                Picker(selection: look) {
                    Label { Text("Light") } icon: { Icons.sun.image }.tag("light")
                    Label { Text("Dark") } icon: { Icons.moon.image }.tag("dark")
                    Label { Text("Automatic") } icon: { Icons.monitor.image }.tag("automatic")
                } label: {
                    EmptyView()
                }
                .accessibilityLabel("Appearance")
                .pickerStyle(.palette)
            }
            Section {
                #if os(macOS)
                // Help and Support and the Privacy Policy are in the Help menu.
                Button("Keyboard Shortcuts") { route.showingShortcuts = true }
                Link("Guides", destination: AppLinks.guides)
                #else
                Menu("Help") {
                    Link("Guides", destination: AppLinks.guides)
                    Link("Help and Support", destination: AppLinks.support)
                    Link("Privacy Policy", destination: AppLinks.privacy)
                }
                #endif
            }
            Section {
                Button("Connect Another…") { route.dialog = .connect }
                Button(installation.isDemo ? "Leave Demo…" : "Sign Out…") { route.dialog = .signOut }
            }
        } label: {
            Avatar(name: name, address: session.user?.avatar, installation: installation).padding((Size.target - 28) / 2).contentShape(.circle)
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .toggleStyle(.automatic)
        .buttonStyle(QuietRound())
        .accessibilityLabel("Account")
        .accessibilityIdentifier("account")
        #if os(macOS)
        .help(name)
        #endif
    }

    private var look: Binding<String> {
        Binding(get: { appearance }, set: { appearance = $0; Appearance.apply($0) })
    }
}

/// How the app looks: as the device does, or always light or dark.
@MainActor
enum Appearance {
    static func apply(_ name: String = UserDefaults.standard.string(forKey: "appearance") ?? "automatic") {
        #if os(macOS)
        NSApp.appearance = switch name {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
        #else
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = name == "light" ? .light : name == "dark" ? .dark : .unspecified }
        }
        #endif
    }
}

/// A person: their picture, or the first letters of their name.
struct Avatar: View {
    let name: String
    let address: String?
    let installation: Installation
    var size: CGFloat = 28
    @State private var picture: UIImage?

    private var letters: String {
        name.split { " @.".contains($0) }.prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    var body: some View {
        Group {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill()
            } else {
                Text(letters)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.fgMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.surface3)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
        .task(id: address) {
            guard let address, !address.isEmpty else { picture = nil; return }
            if let data = try? await installation.client().data(at: address) { picture = UIImage(data: data) }
        }
    }
}
