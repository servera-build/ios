import SwiftUI

/// Who is signed in, the look of the app, the installations it knows, and the way out.
struct AccountMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @State private var leaving = false
    @State private var connecting = false
    @AppStorage("appearance") private var appearance = "automatic"

    private var installation: Installation { model.installation }
    private var name: String { [session.user?.name, installation.userName, session.user?.email].compactMap { $0 }.first { !$0.isEmpty } ?? "Account" }

    var body: some View {
        Menu {
            Section { Button(name) { route.open(settings: .you) } }
            Section {
                Picker("Appearance", selection: look) {
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                    Text("Automatic").tag("automatic")
                }
                #if os(macOS)
                .pickerStyle(.inline)
                #endif
            }
            Section {
                #if os(macOS)
                Button("Keyboard Shortcuts") { route.showingShortcuts = true }
                #endif
                Button("Connect Another Servera…") { connecting = true }
                Button(installation.isDemo ? "Leave Demo" : "Sign Out") { leaving = true }
            }
        } label: {
            Avatar(name: name, address: session.user?.avatar, installation: installation).padding((Size.target - 28) / 2).contentShape(.circle)
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(QuietRound())
        .accessibilityLabel("Account and appearance")
        .accessibilityIdentifier("account")
        #if os(macOS)
        .help(name)
        #endif
        .confirm(installation.isDemo ? "Leave the demo?" : "Sign out of \(installation.title)?", isPresented: $leaving,
                 text: installation.isDemo ? nil : "Your projects keep running.", action: installation.isDemo ? "Leave Demo" : "Sign Out", danger: false) {
            await app.unpair(installation)
        }
        #if os(macOS)
        .sheet(isPresented: $connecting) { ConnectAnother { connecting = false } }
        #else
        .fullScreenCover(isPresented: $connecting) { ConnectAnother { connecting = false } }
        #endif
        #if DEBUG
        .task { if UserDefaults.standard.string(forKey: "show") == "connect" { connecting = true } }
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
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.bg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.fg)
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
