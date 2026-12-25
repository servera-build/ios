import SwiftUI

/// Search (docs/design.md, "Search"): every project, service, volume, server, page and setting, and what
/// can be done to them. One field and one list, the first row ready. Over a laptop's page it floats
/// near the top and is as high whatever is typed; on a phone it is a sheet of its own.
struct SearchDialog: View {
    let close: (SearchLine.Lead?) -> Void
    @Environment(AppModel.self) private var app
    @Environment(InstallationModel.self) private var model
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var letters
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @AppStorage("appearance") private var appearance = "automatic"
    @State private var text = ""
    @State private var servers: [SearchServer] = SearchServer.known
    @State private var visits: [SearchVisit] = []
    @State private var choice = SearchChoice()
    @State private var scrolled = false
    @FocusState private var focused: Bool

    /// As many rows as the list shows.
    static let rows = 9

    var body: some View {
        let found = found
        let _ = (choice.lines, choice.ready) = (found.lines, found.ready)
        VStack(spacing: 0) {
            field
            Hairline().opacity(scrolled ? 1 : 0)
            SearchRows(found: found, choice: choice, waiting: waiting(found), typed: !text.allSatisfy(\.isWhitespace), scrolled: $scrolled, choose: choose)
        }
        .onAppear {
            visits = SearchVisit.read(model.installation.id)
            focused = true
            #if os(macOS)
            // Over a page that keeps the keyboard, the first ask can come before the field is in the window.
            Task { focused = false; focused = true }
            #endif
        }
        .task { await readServers() }
        .task(id: found.ask) { await read(found.ask) }
    }

    private var field: some View {
        HStack(spacing: 14) {
            Icon(.search, size: 20).foregroundStyle(.fgSubtle)
            TextField("Search", text: $text, prompt: Text("Search").foregroundStyle(.fgSubtle))
                .textFieldStyle(.plain)
                .type(.title)
                .foregroundStyle(.fg)
                .focused($focused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .submitLabel(.go)
                #endif
                .onSubmit {
                    // With nothing to open yet, one goes on typing.
                    if choice.current == nil || choice.current?.leads == .does(.again) { focused = true }
                    choose(choice.current)
                }
                .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .escape], phases: [.down, .repeat]) { press in key(press) }
                #if os(macOS)
                // A field of the Mac keeps Escape to itself, and says it this way.
                .onExitCommand { close(nil) }
                .background { Color.clear.modifier(OpensInWindow { choose(choice.current, window: true) }) }
                #endif
                .accessibilityIdentifier("search-field")
            #if os(iOS)
            if !wide { IconButton(.x, "Close", size: 20) { close(nil) }.padding(.trailing, -12) }
            #endif
        }
        .padding(.horizontal, 20)
        .padding(.top, letters.isAccessibilitySize ? 12 : 0)
        .frame(minHeight: 64)
        .onChange(of: text) { choice.reset() }
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        switch press.key {
        case .upArrow: choice.step(-1)
        case .downArrow: choice.step(1)
        case .pageUp: choice.step(-Self.rows, round: false)
        case .pageDown: choice.step(Self.rows, round: false)
        case .escape: close(nil)
        default: return .ignored
        }
        return .handled
    }

    // MARK: What it finds

    private var world: SearchWorld {
        var w = SearchWorld(installation: model.installation)
        w.admin = session.isAdmin
        w.role = session.workspace?.role
        w.twoStep = session.user?.twoStep == true
        w.projects = model.projects ?? []
        w.servers = session.isAdmin ? servers.map { ($0.id, $0.name) } : []
        w.buildServer = servers.contains { $0.buildServer == true }
        w.workspaces = session.workspaces
        w.workspace = session.workspace?.id
        w.installations = app.installations.filter { $0.id != model.installation.id }.map { ($0.id, $0.title) }
        w.panes = SettingsPane.open(to: session)
        w.appearance = appearance
        w.visits = visits
        #if os(macOS)
        w.mac = true
        #endif
        w.at = route.place
        if let id = route.place.project {
            let project = model.open(id)
            w.environments = project.environments
            w.services = project.services ?? []
            w.addsBuildServers = project.addsBuildServers
            if let summary = model.project(id), w.at.environment == SearchIndex.opening(summary)?.id { w.at.environment = nil }
        }
        w.doings = { [model, session] at in
            let project = model.open(at.project)
            guard let item = project.item(at.service) else { return project.services == nil && project.failure == nil && !project.gone ? nil : [] }
            let role = session.workspaces.first { $0.id == model.project(at.project)?.workspaceId }?.role
            return ServiceAction.of(item, admin: role == "owner" || role == "admin", viewer: role == "viewer", running: project.runs(item)).map { .init(action: $0, label: $0.label(item)) }
        }
        return w
    }

    private var found: SearchIndex.Found {
        let again = model.projects == nil && model.failure != nil
            ? [SearchLine(id: "again", name: "Projects could not be loaded", place: "Try Again", icon: .icon(.rotateCw), leads: .does(.again))] : []
        // Without the projects it would be a list that moves once they are there.
        if text.allSatisfy(\.isWhitespace), model.projects == nil, again.isEmpty { return .init() }
        let index = SearchIndex(world)
        if !text.allSatisfy(\.isWhitespace) {
            var found = index.find(text)
            found.lines += again
            return found
        }
        var found = index.beginning(rows: Self.rows - again.count)
        found.lines = again + found.lines
        found.ready = found.ready || !again.isEmpty
        return found
    }

    /// Something that may still bring lines is on its way.
    private func waiting(_ found: SearchIndex.Found) -> Bool {
        model.projects == nil && model.failure == nil
            || found.ask.contains { let project = model.open($0.project); return project.services == nil && project.failure == nil && !project.gone }
    }

    private func readServers() async {
        guard let fresh: [SearchServer] = try? await model.installation.client().get("/nodes") else { return }
        SearchServer.known = fresh
        if fresh != servers { servers = fresh }
    }

    /// The projects of the services that are asked about, to know what can be done to them.
    private func read(_ asked: [SearchService]) async {
        for id in Set(asked.map(\.project)) where id != route.place.project {
            let project = model.open(id)
            project.wanted = nil
            await project.load()
        }
    }

    // MARK: Choosing

    private func choose(_ line: SearchLine?, window: Bool = false) {
        guard let line else { return }
        if line.leads == .does(.again) { Task { await model.load() }; return }
        #if os(macOS)
        if window, let place = line.target {
            close(nil)
            openWindow(id: "place", value: WindowPlace(installation: model.installation.id, place: place))
            return
        }
        #endif
        close(line.leads)
    }
}

/// A server, as far as Search needs one.
private struct SearchServer: Decodable, Sendable, Equatable {
    let id: UUID
    let name: String
    let buildServer: Bool?
    /// Those of the last time, so that the list does not move once they are read again.
    @MainActor static var known: [SearchServer] = []
}

/// Which row is chosen: by the arrows, or by a pointer that moves.
@MainActor
@Observable
final class SearchChoice {
    private var chosen: String?
    @ObservationIgnored var lines: [SearchLine] = []
    /// The first one may be taken before anyone chose.
    @ObservationIgnored var ready = true
    /// Set by the keys: the list then brings the row into view.
    private(set) var stepped = 0
    @ObservationIgnored private var pointer: CGPoint?

    var current: SearchLine? { lines.first { $0.id == chosen } ?? (ready ? lines.first : nil) }

    func reset() { if chosen != nil { chosen = nil } }

    func step(_ by: Int, round: Bool = true) {
        guard !lines.isEmpty else { return }
        // With none chosen the first step down is to the first one.
        let at = lines.firstIndex { $0.id == current?.id } ?? (by > 0 ? -1 : 0), next = at + by
        chosen = lines[round ? (next + lines.count) % lines.count : min(max(next, 0), lines.count - 1)].id
        stepped += 1
    }

    /// The list that slides under a resting pointer chooses nothing.
    func point(_ line: String, at point: CGPoint) {
        defer { pointer = point }
        if let pointer, pointer != point, chosen != line { chosen = line }
    }
}

private struct SearchRows: View {
    let found: SearchIndex.Found
    let choice: SearchChoice
    let waiting: Bool
    let typed: Bool
    @Binding var scrolled: Bool
    let choose: (SearchLine, Bool) -> Void
    @Environment(\.isWide) private var wide
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(found.lines) { line in
                        if line.id == found.doings { Hairline().padding(.horizontal, 10).padding(.vertical, 4) }
                        SearchRow(line: line, choice: choice, shows: wide || typed) { choose(line, $0) }.id(line.id)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .accessibilityLabel("Results")
            .overlay {
                if found.lines.isEmpty, !waiting {
                    Text("Nothing found").type(.body).foregroundStyle(.fgMuted)
                        // On a phone under what was typed, where the first row was.
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: wide ? .center : .topLeading)
                        .padding(wide ? EdgeInsets() : EdgeInsets(top: 14, leading: 54, bottom: 0, trailing: 20))
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.never)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 0.5 } action: { scrolled = $1 }
            .onChange(of: choice.stepped) { if let id = choice.current?.id { reader.scrollTo(id) } }
            .onChange(of: found.lines.first?.id) { if let id = found.lines.first?.id { reader.scrollTo(id, anchor: .top) } }
        }
        // What is chosen is read ahead, so that it is there on Enter.
        .task(id: choice.current?.target?.project) {
            guard let id = choice.current?.target?.project, id != route.place.project, model.project(id) != nil else { return }
            try? await Task.sleep(for: .milliseconds(150))
            let project = model.open(id)
            if !Task.isCancelled, project.services == nil { await project.load() }
        }
    }
}

private struct SearchRow: View {
    let line: SearchLine
    let choice: SearchChoice
    /// The chosen row shows: on a phone only once something is typed, for the key that opens it.
    let shows: Bool
    /// `true` for a window of its own.
    let choose: (Bool) -> Void
    @Environment(InstallationModel.self) private var model
    @Environment(\.dynamicTypeSize) private var text

    var body: some View {
        let chosen = shows && choice.current?.id == line.id
        Button {
            #if os(macOS)
            choose(NSEvent.modifierFlags.contains(.command))
            #else
            choose(false)
            #endif
        } label: {
            HStack(spacing: 12) {
                mark.frame(width: 24, height: 24).foregroundStyle(line.danger ? .danger : .fgMuted)
                (text.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))) {
                    Text(line.name).type(.lead).foregroundStyle(line.danger ? .danger : .fg).layoutPriority(1)
                    if let place = line.place { Text(place).type(.body).foregroundStyle(.fgSubtle) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if line.on { Icon(.check, size: 16).foregroundStyle(.fgMuted).accessibilityLabel("Current") }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, Size.target > 40 ? 6 : 0)
            .frame(height: Size.target > 40 ? nil : 44)
            .frame(minHeight: Size.target > 40 ? 50 : nil)
            .background { if chosen { RoundedRectangle(cornerRadius: Corner.menu, style: .continuous).fill(.surface2) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onContinuousHover(coordinateSpace: .global) { if case .active(let point) = $0 { choice.point(line.id, at: point) } }
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("found-\(line.name)")
    }

    @ViewBuilder
    private var mark: some View {
        switch line.icon {
        case .icon(let icon): Icon(icon)
        case .logo(let address): ProjectLogo(address: address, installation: model.installation, size: 20)
        case .service(let service): ServiceIcon(service, size: 20)
        }
    }
}

#if os(macOS)
/// ⌘↩, which a field keeps to itself.
private struct OpensInWindow: ViewModifier {
    let open: () -> Void
    func body(content: Content) -> some View {
        content.overlay { Button("Open in New Window", action: open).keyboardShortcut(.return, modifiers: .command).opacity(0).accessibilityHidden(true) }
    }
}
#endif

/// Search over a laptop's page.
private struct SearchLayer: View {
    let close: (SearchLine.Lead?) -> Void

    var body: some View {
        // Nine rows, the line under the field and the space at the end.
        let full = 64 + 1 + CGFloat(SearchDialog.rows) * (Size.target > 40 ? 50 : 44) + 18
        GeometryReader { window in
            let top = min(window.size.height * 0.14, max(16, window.size.height - full - 16))
            FloatLayer(inset: EdgeInsets(top: top, leading: 16, bottom: 16, trailing: 16), dims: true) { close(nil) } content: {
                SearchDialog(close: close)
                    .frame(width: min(640, max(320, window.size.width - 32)), height: min(full, max(200, window.size.height - top - 16)))
            }
        }
        .transition(.opacity)
    }
}

/// Search as the frame has it: it opens over any page, remembers what was opened, and once it is gone
/// does what was chosen.
struct SearchHost: ViewModifier {
    let wide: Bool
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    /// What was chosen, to be done once the sheet is gone: what it opens takes its place.
    @State private var chosen: SearchLine.Lead?
    @State private var doing: SearchLine.Lead?

    func body(content: Content) -> some View {
        content
            .overlay { if wide, route.searching { SearchLayer(close: close) } }
            .animation(still ? nil : .surface, value: route.searching)
            .sheet(isPresented: Binding(get: { !wide && route.searching }, set: { route.searching = $0 }), onDismiss: { (doing, chosen) = (chosen, nil) }) {
                SearchDialog { lead in
                    // A page changes under the sheet; what opens a dialog waits until it is gone.
                    if case .to = lead { doing = lead } else { chosen = lead }
                    route.searching = false
                }
                .presentationDetents([.large])
                .presentationCornerRadius(Corner.dialog)
                .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
                .onOver()
            }
            // Going anywhere else, by the bar or a key, puts away what floats over the page.
            .onChange(of: route.place) { if wide { (route.searching, route.showingState, route.showingAccount) = (false, false, false) } }
            .onChange(of: route.place, initial: true) {
                let opening = model.project(route.place.project).flatMap(SearchIndex.opening)?.id
                if let visit = SearchVisit(route.place, opening: opening) { SearchVisit.note(visit, on: model.installation.id) }
            }
            .modifier(SearchDeeds(lead: $doing))
    }

    /// Put away it fades. Used it is gone at once: what was chosen is already there.
    private func close(_ lead: SearchLine.Lead?) {
        var now = Transaction()
        now.disablesAnimations = lead != nil
        withTransaction(now) { route.searching = false }
        doing = lead
    }
}

/// Does what a line of Search says.
private struct SearchDeeds: ViewModifier {
    @Binding var lead: SearchLine.Lead?
    @Environment(AppModel.self) private var app
    @Environment(InstallationModel.self) private var model
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @AppStorage("appearance") private var appearance = "automatic"

    func body(content: Content) -> some View {
        content.onChange(of: lead) {
            guard let now = lead else { return }
            lead = nil
            switch now {
            case .to(let place): route.go(to: place)
            case .out(let url): openURL(url)
            case .does(let deed): Task { do { try await act(deed) } catch { toasts.fail(error) } }
            }
        }
    }

    private func act(_ deed: SearchDeed) async throws {
        switch deed {
        case .service(let at, let action):
            let project = model.open(at.project)
            if let item = project.item(at.service) { try await project.perform(action, on: item, route: route, toasts: toasts) }
        case .deploy(let services): await deploy(services)
        case .review: route.dialog = .review
        case .appearance(let look):
            appearance = look
            Appearance.apply(look)
        case .workspace(let id):
            session.workspaceID = id
            route.home()
        case .installation(let id): app.select(id)
        case .add: route.add()
        case .arrange: try await arrange()
        case .everything: route.look(.all)
        case .newEnvironment: route.dialog = .newEnvironment
        case .sync: route.dialog = .sync
        case .newWorkspace: route.dialog = .newWorkspace
        case .addServer:
            route.home(.servers)
            route.dialog = .addServer
        case .shortcuts: route.showingShortcuts = true
        case .deleted: route.dialog = .deleted
        case .connect: route.dialog = .connect
        case .signOut: route.dialog = .signOut
        case .again: await model.load()
        }
    }

    private func deploy(_ services: [UUID]) async {
        guard let project = route.place.project.map(model.open) else { return }
        let said = await project.deployChanges(of: services, note: nil)
        for problem in said.problems { toasts.fail(problem) }
        guard said.started else { return }
        let started = services.count - said.problems.count
        toasts.show("Deploying \(services.count == 1 ? project.item(services[0])?.service.name ?? "1 service" : Format.plural(started, "service"))")
    }

    /// Lays the map out again from its lines, as its own menu does. Undo puts every card back.
    private func arrange() async throws {
        guard let project = route.place.project.map(model.open) else { return }
        struct Answer: Decodable, Sendable {
            struct Point: Decodable, Sendable { let x: Double; let y: Double }
            let before: [String: Point]
        }
        let answer: Answer = try await project.client.call("POST", "/projects/\(project.id.uuidString)/arrange", query: project.query)
        await project.loadServices()
        route.look(.all)
        toasts.show("Arranged", action: "Undo") {
            Task {
                for (id, p) in answer.before { if let id = UUID(uuidString: id) { try? await project.move(id, to: CGPoint(x: p.x, y: p.y)) } }
                route.look(.all)
            }
        }
    }
}

extension SettingsPane {
    /// Every pane this person may open, the ones inside another included.
    @MainActor
    static func open(to session: Session) -> [SettingsPane] {
        words(for: session) + [.agents] + (session.isAdmin && session.knowsAdministrators == true ? [.administrators] : []) + (session.isAdmin ? [.signIn] : []) + (session.isWorkspaceAdmin ? [.activity] : [])
    }
}
