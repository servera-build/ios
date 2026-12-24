import SwiftUI

/// Projects (docs/design.md, "Projects"): each as its map, seen from afar, and its name.
struct ProjectsPage: View {
    @Environment(InstallationModel.self) private var model
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var text
    /// The projects as they stood when someone came to look at them.
    @State private var held: [UUID] = []

    private var looking: Bool { route.place.distance == 0 }
    private var list: [ProjectSummary]? { model.projects(in: session.workspace?.id)?.held(looking ? held : []) }

    var body: some View {
        let list = list, ids = looking ? list?.map(\.id) ?? [] : []
        Page(.wide) {
            VStack(spacing: wide ? 40 : 28) {
                if let list {
                    if list.isEmpty {
                        // A new workspace of someone with projects elsewhere is not their first app.
                        FirstApp(workspace: (model.projects ?? []).isEmpty ? nil : session.workspace?.name)
                    } else {
                        LazyVGrid(columns: columns(list.count), alignment: .center, spacing: wide ? 32 : 20) {
                            ForEach(list) { ProjectTile(project: $0) }
                        }
                        .frame(maxWidth: list.count < 3 ? CGFloat(list.count) * 380 : .infinity)
                        .animation(.panel, value: list.map(\.id))
                    }
                    // There only while something can be put back.
                    if model.deleted?.items.isEmpty == false {
                        Button("Recently Deleted") { route.dialog = .deleted }
                            .buttonStyle(.pill(.ghost))
                            .accessibilityIdentifier("recently-deleted")
                    }
                } else if let failure = model.failure {
                    PageError(failure, title: "The projects could not be read") { await model.load() }
                } else {
                    // As many as last time.
                    let before = rows.wrappedValue
                    LazyVGrid(columns: columns(before), alignment: .center, spacing: wide ? 32 : 20) {
                        ForEach(0..<before, id: \.self) { _ in
                            VStack(spacing: 0) {
                                RoundedRectangle(cornerRadius: Corner.card, style: .continuous).fill(.pane).aspectRatio(1.7, contentMode: .fit).modifier(Shimmer())
                                Skeleton(width: 112).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.top, 6).frame(height: 44)
                            }
                        }
                    }
                    .frame(maxWidth: before < 3 ? CGFloat(before) * 380 : .infinity)
                    .accessibilityElement()
                    .accessibilityLabel("Loading projects")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .refreshable {
            async let projects: Void = model.load()
            async let needs: Void = model.loadNeeds()
            async let deleted: Void = model.loadDeleted()
            _ = await (projects, needs, deleted)
        }
        .onChange(of: ids, initial: true) { _, ids in
            held = ids
            if !ids.isEmpty { rows.wrappedValue = ids.count }
        }
    }

    /// How many there were last time in this workspace.
    private var rows: Binding<Int> {
        let key = "projects.\(model.installation.id).\(session.workspace?.id.uuidString ?? "")", store = UserDefaults.standard
        return Binding(get: { max(1, min(24, store.object(forKey: key) as? Int ?? 6)) }, set: { store.set($0, forKey: key) })
    }

    /// One or two stand in the middle; many stand closer, so that they are still seen at once.
    private func columns(_ count: Int) -> [GridItem] {
        let gap: CGFloat = wide ? 20 : 12
        if count < 3, wide { return Array(repeating: GridItem(.flexible(maximum: 360), spacing: gap), count: count) }
        // Letters made large need the room of both.
        if count == 1 || !wide && text.isAccessibilitySize { return [GridItem(.flexible(maximum: 360))] }
        if !wide { return Array(repeating: GridItem(.flexible(), spacing: gap), count: 2) }
        return [GridItem(.adaptive(minimum: count > 12 ? 200 : 300), spacing: gap)]
    }
}

/// A project as its map shows it, from afar: opening it comes closer to the same picture. Under it
/// its name and its dot, and words only when there is something to say.
private struct ProjectTile: View {
    let project: ProjectSummary
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @Environment(\.zoomCards) private var cards
    @Environment(Session.self) private var session
    @State private var hovered = false
    @State private var deleting = false

    var body: some View {
        let note = ProjectNote(project)
        VStack(spacing: 0) {
            Button(action: open) {
                ProjectMap(services: project.preview ?? [], connections: project.connections ?? [], lively: hovered, open: service)
                    .aspectRatio(1.7, contentMode: .fit)
                    .onPane()
                    .overlay { RoundedRectangle(cornerRadius: Corner.card, style: .continuous).strokeBorder(.borderStrong, lineWidth: 1.5).opacity(hovered ? 1 : 0) }
                    .contentShape(.rect(cornerRadius: Corner.card, style: .continuous))
            }
            .buttonStyle(CardPress())
            .card("project:\(project.id)")
            .modifier(ZoomCard(id: "project:\(project.id)", space: cards))
            .takesFolder(into: project.id)
            .accessibilityLabel("\(project.name), \(note.whole)")
            .accessibilityIdentifier("project-\(project.name)")
            // The name has the room, and the word leaves first.
            ViewThatFits(in: .horizontal) {
                if note.text != nil { foot(note, says: true) }
                foot(note, says: false)
                // One that is cut is said by the pointer.
                foot(note, says: false).help(project.name)
            }
            .padding(.horizontal, 4)
            .padding(.top, 6)
            .frame(minHeight: 44)
            .contentShape(.rect)
            .onTapGesture(perform: open)
            .help(note.text == nil ? "" : note.whole)
            .accessibilityHidden(true)
        }
        .onHover { hovered = $0 }
        .animation(.surface, value: hovered)
        .contextMenu {
            Button("Open", action: open)
            #if os(macOS)
            OpenInWindow(place: Place(project: project.id))
            #endif
            Button(project.favorite == true ? "Remove from Favorites" : "Add to Favorites", action: toggleStar)
            Button("Settings") { route.open(project: project.id, at: .settings) }
            if session.owns(project) {
                Divider()
                Button("Delete Project…", role: .destructive) { deleting = true }
            }
        }
        .dialog(isPresented: $deleting, size: .small) { DeleteProjectDialog(project: project.id, name: project.name) }
    }

    private func open() { route.open(project: project.id) }

    private func foot(_ note: ProjectNote, says: Bool) -> some View {
        HStack(spacing: 8) {
            if let logo = project.logo, !logo.isEmpty { ProjectLogo(address: logo, installation: model.installation, size: 20) }
            Text(project.name).type(.lead, .semibold).foregroundStyle(.fg).lineLimit(1)
                // Until it is there it takes no room, and lies over what follows.
                .overlay(alignment: .trailing) { if hovered, project.favorite != true { star.background(.bg, in: .circle).offset(x: 28).transition(.opacity) } }
            if project.favorite == true { star }
            Spacer(minLength: 0)
            if says, let text = note.text { Text(text).type(.caption).foregroundStyle(note.tone.ink).lineLimit(1).opacity(model.away ? 0 : 1) }
            Dot(note.tone, busy: note.busy)
        }
    }

    #if os(macOS)
    private var service: ((UUID) -> Void)? {
        { id in route.go { $0.leaveProject(); $0.project = project.id; $0.projectPlace = .services; $0.service = id; $0.servicePlace = .overview } }
    }
    #else
    private var service: ((UUID) -> Void)? { nil }
    #endif

    private var star: some View {
        Button(action: toggleStar) {
            ZStack {
                if project.favorite == true { DSIconShape(icon: .star).fill() }
                Icon(.star, size: 14)
            }
                .frame(width: 14, height: 14)
                .foregroundStyle(project.favorite == true ? .fg : .fgSubtle)
                .frame(width: 24, height: 24)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(project.favorite == true ? "Remove from Favorites" : "Add to Favorites")
    }

    private func toggleStar() { Task { do { try await model.star(project.id) } catch { toasts.fail(error) } } }
}

/// A card gives a little under the finger.
struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.985 : 1).animation(.press, value: configuration.isPressed)
    }
}

extension EnvironmentValues {
    /// Where cards and the pages they open into find each other (a phone's zoom).
    @Entry var zoomCards: Namespace.ID?
}

/// On a phone the system's own zoom takes the card to its page; elsewhere `Approach` does.
struct ZoomCard: ViewModifier {
    let id: AnyHashable
    let space: Namespace.ID?

    init(id: some Hashable, space: Namespace.ID?) {
        self.id = AnyHashable(id)
        self.space = space
    }

    func body(content: Content) -> some View {
        #if os(iOS)
        if let space {
            content.matchedTransitionSource(id: id, in: space) { $0.clipShape(.rect(cornerRadius: Corner.card, style: .continuous)) }
        } else { content }
        #else
        content
        #endif
    }
}

#if os(macOS)
/// A place in a window of its own.
struct OpenInWindow: View {
    let place: Place
    @Environment(\.openWindow) private var openWindow
    @Environment(InstallationModel.self) private var model

    var body: some View {
        Button("Open in New Window") { openWindow(id: "place", value: WindowPlace(installation: model.installation.id, place: place)) }
    }
}
#endif
