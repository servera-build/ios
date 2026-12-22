import SwiftUI

/// A database's data (docs/design.md, "Data"): Browse to read and change it, Query to ask, Health for
/// what the numbers mean. One line of controls, and under it all of the window. On a phone the list
/// is a page, and what is open in it the next.
struct DataPage: View {
    let project: ProjectModel
    let item: CanvasService
    let place: Place
    /// A phone's page of one table, key or list, without what leads to it.
    var pushed = false
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(\.isWide) private var wide

    var body: some View {
        let desk = DataDesk.of(project, item)
        ZStack {
            if item.deployment?.status != .active {
                NotRunning(project: project, item: item)
            } else if let engine = desk.engine {
                views(desk, engine)
            } else if desk.asked {
                EmptyState("This database cannot be browsed", text: "servera connect opens it in its own client.")
            } else if let failure = desk.failure {
                PageError(failure) { await desk.start() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bg)
        .task(id: "\(desk.key) \(item.deployment?.status == .active)") {
            guard item.deployment?.status == .active, session.role != "viewer" else { return }
            if desk.engine == nil { desk.engine = item.service.template.flatMap(DataDesk.engine(of:)) }
            await desk.start()
        }
    }

    private var view: Binding<DataPlace> {
        let desk = DataDesk.of(project, item)
        return Binding {
            place.section.flatMap(DataPlace.init(rawValue:)) ?? desk.view
        } set: { next in
            desk.view = next
            route.settle { $0.section = next.rawValue; $0.open = wide && next == .browse ? desk.last : nil }
        }
    }

    @ViewBuilder
    private func views(_ desk: DataDesk, _ engine: String) -> some View {
        let now = view.wrappedValue, admin = session.isWorkspaceAdmin
        let scene = DataScene(desk: desk, item: item, project: project, open: place.open, pushed: pushed, admin: admin)
        VStack(spacing: 0) {
            // A phone's page of one key has its controls beside what the key is.
            if !pushed || wide || engine != "redis" || now != .browse { controls(scene, engine, now) }
            ZStack {
                switch now {
                case .browse:
                    switch engine {
                    case "mongo": DocumentBrowse(scene: scene)
                    case "redis": KeyBrowse(scene: scene)
                    default: TableBrowse(scene: scene)
                    }
                case .query: QueryPage(scene: scene)
                case .health: HealthPage(scene: scene)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay { DataOver(scene: scene, view: now, engine: engine) }
        .overlay(alignment: .bottom) {
            HeldPill(desk: desk).padding(.bottom, wide ? 24 : 12)
        }
        // The rows held here come first: the service's own changes wait until these are applied or dropped.
        .preference(key: OwnFoot.self, value: desk.changes > 0)
        .onChange(of: now, initial: true) { desk.view = now }
    }

    private func controls(_ scene: DataScene, _ engine: String, _ now: DataPlace) -> some View {
        HStack(spacing: wide ? 16 : 8) {
            if !pushed {
                Segmented("View", selection: view, options: DataPlace.allCases.map { ($0, $0.label) })
            }
            HStack(spacing: 4) {
                switch now {
                case .browse:
                    switch engine {
                    case "mongo": DocumentControls(scene: scene)
                    case "redis": KeyControls(scene: scene)
                    default: TableControls(scene: scene)
                    }
                case .query: Spacer(minLength: 0)
                case .health: HealthControls(scene: scene)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .frame(height: 60)
        // One line, whatever the size of the text: larger, it would not fit a phone.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// What every part of the Data place is told.
@MainActor
struct DataScene {
    let desk: DataDesk
    let item: CanvasService
    let project: ProjectModel
    let open: String?
    let pushed: Bool
    /// Only a project's admins read and change data (ADR 0026).
    let admin: Bool

    /// Goes to Query with this in the editor.
    func ask(_ text: String, run: Bool = false, _ route: Route) {
        desk.view = .query
        route.settle { $0.section = DataPlace.query.rawValue; $0.open = nil }
        desk.query.take(text, run: run)
    }
}

/// What came closer out of the page and covers it on a laptop: a row, a document, a list of Health.
/// On a phone each of them is a sheet or a page of its own.
private struct DataOver: View {
    let scene: DataScene
    let view: DataPlace
    let engine: String
    @Environment(\.isWide) private var wide

    var body: some View {
        ZStack {
            if wide {
                switch (view, engine) {
                case (.browse, "mongo"): DocumentOver(scene: scene)
                case (.browse, "redis"): KeyOver(scene: scene)
                case (.browse, _): RowOver(scene: scene)
                case (.query, _): ResultOver(desk: scene.desk)
                case (.health, _): if scene.open != nil { HealthList(scene: scene).background(.bg).transition(.opacity) }
                }
            }
        }
        .animation(.surface, value: scene.open)
    }
}

/// The line over something that came closer: the way back, what it is, and its own controls.
struct OverLine<Controls: View>: View {
    var context: String?
    let title: String
    let back: () -> Void
    @ViewBuilder var controls: Controls

    var body: some View {
        HStack(spacing: 4) {
            IconButton(.chevronLeft, "Back", action: back).keyboardShortcut(.cancelAction).padding(.leading, -8)
            HStack(spacing: 6) {
                if let context { Text(context).foregroundStyle(.fgMuted) }
                Text(title).fontWeight(.semibold).foregroundStyle(.fg)
            }
            .type(.subtitle)
            .lineLimit(1)
            .truncationMode(.middle)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 16)
            controls
        }
        .padding(.horizontal, 20)
        .frame(height: 60)
        #if os(macOS)
        .background(MacEscapeKept())
        #endif
    }
}

/// What a database that is off is, and the one thing that brings it back.
private struct NotRunning: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let start = ServiceAction.of(item, admin: session.isWorkspaceAdmin).first { [.wake, .deploy, .start, .redeploy].contains($0) }
        EmptyState("\(item.service.name) is \(item.condition.word.label.lowercased())") {
            if let start { WorkButton(start.label(item), .primary, .tall) { try await project.perform(start, on: item, route: route, toasts: toasts) } }
        }
    }
}

extension DataDesk {
    /// What a template's database speaks, so that its page need not wait to be told.
    static func engine(of template: String) -> String? {
        let name = template.lowercased()
        if name.hasPrefix("postgres") { return "postgres" }
        if name.hasPrefix("mysql") || name.hasPrefix("mariadb") { return "mysql" }
        if name.hasPrefix("redis") || name.hasPrefix("valkey") { return "redis" }
        return name.hasPrefix("mongo") ? "mongo" : nil
    }
}

/// "Saved", said for a moment beside what was pressed.
struct Answered: View {
    let text: String
    /// Goes up by one each time there is something to say.
    let count: Int
    @State private var shown = false

    var body: some View {
        ZStack {
            if shown {
                HStack(spacing: 6) {
                    DrawnCheck(size: 14).foregroundStyle(.success)
                    Text(text).type(.caption).foregroundStyle(.fgMuted).fixedSize()
                }
                .padding(.trailing, 4)
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }
        }
        .task(id: count) {
            guard count > 0 else { return }
            withAnimation(.surface) { shown = true }
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.surface) { shown = false }
        }
        .sensoryFeedback(.success, trigger: count)
    }
}

/// Reads it all again. The arrow turns while it does.
struct ReloadButton: View {
    let busy: Bool
    let action: () -> Void
    @State private var turns = 0.0
    @State private var turning = false

    var body: some View {
        Button(action: action) {
            Icon(.rotateCw, size: 16).foregroundStyle(.fgMuted).rotationEffect(.degrees(turns)).frame(width: Size.target + 4, height: Size.target + 4)
        }
        .buttonStyle(QuietRound())
        .accessibilityLabel("Reload")
        .help("Reload")
        .onChange(of: busy) {
            let still = turning
            turning = busy
            if busy, !still { turn() }
        }
    }

    private func turn() {
        guard turning else { return }
        withAnimation(.linear(duration: 0.7)) { turns += 360 } completion: { turn() }
    }
}
