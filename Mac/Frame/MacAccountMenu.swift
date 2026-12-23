import SwiftUI

/// The person, at the end of the bar. Their menu hangs under them as the list of what needs someone
/// hangs under its dot: the system's own cannot show which look is chosen.
struct AccountMenu: View {
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route

    var body: some View {
        let name = MacPerson(session, model.installation).name
        Button { route.showingAccount.toggle() } label: {
            Avatar(name: name, address: session.user?.avatar, installation: model.installation)
                .padding((Size.target - 28) / 2)
                .background { if route.showingAccount { Circle().fill(.surface2) } }
                .contentShape(.circle)
        }
        .buttonStyle(QuietRound())
        .disabled(route.covered)
        .help(route.showingAccount ? "" : name)
        .accessibilityLabel("Account")
        .accessibilityIdentifier("account")
    }
}

/// Who is signed in, as their name and their address, each said once.
@MainActor
private struct MacPerson {
    let name: String
    let address: String?

    init(_ session: Session, _ installation: Installation) {
        name = [session.user?.name, installation.userName, session.user?.email].compactMap { $0 }.first { !$0.isEmpty } ?? "Account"
        address = session.user?.email == name ? nil : session.user?.email
    }
}

/// What is theirs wherever they are, and the way out.
struct MacAccountLayer: View {
    @Environment(AppModel.self) private var app
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(\.openURL) private var openURL
    @State private var updater = MacUpdater.shared

    var body: some View {
        FloatLayer(alignment: .topTrailing, inset: EdgeInsets(top: 4, leading: 12, bottom: 12, trailing: 8), close: close) {
            MacMenuScroll { rows }
                .frame(width: 264)
                .modifier(MacMenuKeys(close: close))
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            part { person }
            // Outside a project the path names these, and is the menu of the others.
            if route.place.project != nil { others }
            MacLook().padding(6)
            Hairline()
            part {
                if let version = updater.offer?.version { MacMenuRow("Update to \(version)…") { choose { updater.open() } } }
                // Help and Support and the Privacy Policy are in the Help menu.
                MacMenuRow("Keyboard Shortcuts", keys: "⌘/") { choose { route.showingShortcuts = true } }
                MacMenuRow("Guides", icon: .arrowUpRight) { choose { openURL(AppLinks.guides) } }
            }
            Hairline()
            part {
                MacMenuRow("Connect Another…") { choose { route.dialog = .connect } }
                MacMenuRow(model.installation.isDemo ? "Leave Demo…" : "Sign Out…") { choose { route.dialog = .signOut } }
            }
        }
    }

    private var person: some View {
        let who = MacPerson(session, model.installation)
        return MacMenuButton(id: "you") { choose { route.open(settings: .you) } } label: {
            HStack(spacing: 12) {
                Avatar(name: who.name, address: session.user?.avatar, installation: model.installation, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(who.name).type(.body, .semibold).foregroundStyle(.fg)
                    if let address = who.address { Text(address).type(.caption).foregroundStyle(.fgMuted) }
                }
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var others: some View {
        if session.workspaces.count > 1 {
            Hairline()
            part {
                ForEach(session.workspaces) { workspace in
                    let here = workspace.id == session.workspace?.id
                    MacMenuRow(workspace.name, id: workspace.id.uuidString, icon: here ? .check : nil) {
                        choose {
                            guard !here else { return }
                            session.workspaceID = workspace.id
                            route.home()
                        }
                    }
                }
            }
        }
        if app.installations.count > 1 {
            Hairline()
            part {
                ForEach(app.installations) { other in
                    let here = other.id == model.installation.id
                    MacMenuRow(other.title, id: other.id.uuidString, icon: here ? .check : nil) { choose { if !here { app.select(other.id) } } }
                }
            }
        }
        if session.workspaces.count > 1 || app.installations.count > 1 { Hairline().padding(.bottom, 6) }
    }

    private func part(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) { rows() }.padding(6)
    }

    private func close() { route.showingAccount = false }

    private func choose(_ then: () -> Void) {
        close()
        then()
    }
}

/// Light, dark, or as the Mac is: the menu stays open, so that all three can be seen.
private struct MacLook: View {
    @AppStorage("appearance") private var appearance = "automatic"
    @Environment(MacMenuCursor.self) private var cursor
    @Namespace private var space

    private static let id = "look"

    private static let looks: [(name: String, says: String, icon: Icons)] = [("light", "Light", .sun), ("dark", "Dark", .moon), ("automatic", "Automatic", .monitor)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.looks, id: \.name) { look in
                let on = look.name == appearance
                Button { choose(look.name) } label: {
                    Icon(look.icon, size: 16)
                        .foregroundStyle(on ? .fg : .fgMuted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background { if on { Capsule().fill(.segment).depth(.raised, radius: 16).matchedGeometryEffect(id: "thumb", in: space) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help(look.says)
                .accessibilityLabel(look.says)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(.surface2, in: .capsule)
        // Lit by the arrows: left and right choose.
        .overlay { if cursor.at == Self.id { Capsule().strokeBorder(.fgSubtle, lineWidth: 1) } }
        .preference(key: MacMenuOrder.self, value: [Self.id])
        .id(Self.id)
        .onAppear { cursor.turns[Self.id] = turn }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Appearance")
    }

    private func choose(_ look: String) {
        withAnimation(.surface) { appearance = look }
        Appearance.apply(look)
    }

    private func turn(_ by: Int) {
        let at = Self.looks.firstIndex { $0.name == UserDefaults.standard.string(forKey: "appearance") } ?? Self.looks.count - 1
        choose(Self.looks[min(max(at + by, 0), Self.looks.count - 1)].name)
    }
}
