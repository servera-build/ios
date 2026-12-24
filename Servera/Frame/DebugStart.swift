#if DEBUG
import SwiftUI

/// Launch arguments of a development build, for pictures and checks without a hand on it:
///
/// - `-demo YES` opens the demo.
/// - `-server http://127.0.0.1:8080 -token srv_…` opens that installation for this launch, without
///   pairing; `-cookie` goes along with every request.
/// - `-at "/projects/<id>?service=<id>&tab=logs"` opens a place, by its address in the dashboard; a
///   project or a service may be named instead of numbered: `/projects/shop?service=api`.
/// - `-show search|add|state|shortcuts|connect` opens one of them over it, `-show review` the changes that
///   wait, `-show save-template` Save as Template on a project's `/settings/general`, `-show templates` the saved
///   ones on `/settings/people`, `-show zoom` the map's zoom buttons,
///   `-show moving` the steps of a move, `-show move-switch` its switch over them, `-show move-command` the command
///   for Dokploy's server, and `-show stop|delete` the question about the service it stands at.
/// - `-folder '{"shop":{"index.html":"<h1>Hello</h1>"}}'` puts what is written there online, as if it had been
///   dropped where `-at` stands (FolderHost): a folder is an object, an archive `"base64:…"`.
/// - `-look light|dark` keeps the app in one appearance.
@MainActor
enum DebugStart {
    static func follow(_ route: Route, _ model: InstallationModel) async {
        let defaults = UserDefaults.standard
        if let text = defaults.string(forKey: "at"), let place = await named(text, model) { route.go(to: place); try? await Task.sleep(for: .milliseconds(300)) }
        switch defaults.string(forKey: "show") {
        case "search": route.searching = true
        case "add": route.add()
        case "state": route.showingState = true
        case "shortcuts": route.showingShortcuts = true
        case "stop": ask(.stop, route)
        case "delete": ask(.delete, route)
        case "deleted": route.dialog = .deleted
        case "new-workspace": route.dialog = .newWorkspace
        case "sign-out": route.dialog = .signOut
        case "connect": route.dialog = .connect
        default: break
        }
        // The defaults would read what begins with a brace as a property list.
        let given = ProcessInfo.processInfo.arguments
        if let index = given.firstIndex(of: "-folder"), index + 1 < given.count, let things = try? JSONSerialization.jsonObject(with: Data(given[index + 1].utf8)) as? [String: Any] {
            let root = FileManager.default.temporaryDirectory.appending(path: "given-\(UUID().uuidString)")
            do { try write(things, to: root) } catch { return NSLog("folder: \(error)") }
            // Not before the page is drawn and the window has its size.
            try? await Task.sleep(for: .seconds(1.5))
            route.folder = FolderAsk(urls: things.keys.sorted().map { root.appending(path: $0) })
        }
    }

    private static func write(_ thing: Any, to url: URL) throws {
        if let folder = thing as? [String: Any] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            for (name, one) in folder { try write(one, to: url.appending(path: name)) }
        } else if let text = thing as? String {
            try (text.hasPrefix("base64:") ? Data(base64Encoded: String(text.dropFirst(7))) ?? Data() : Data(text.utf8)).write(to: url)
        }
    }

    private static func ask(_ kind: ServiceQuestion.Kind, _ route: Route) {
        guard let project = route.place.project, let service = route.place.service else { return }
        route.asking = ServiceQuestion(kind: kind, project: project, service: service)
    }

    private static func named(_ text: String, _ model: InstallationModel) async -> Place? {
        guard var parts = URLComponents(string: text) else { return nil }
        var path = parts.path.split(separator: "/").map(String.init)
        if path.first == "projects", path.count > 1, UUID(uuidString: path[1]) == nil {
            if model.projects == nil { await model.load() }
            guard let id = model.projects?.first(where: { $0.name.localizedCaseInsensitiveCompare(path[1]) == .orderedSame })?.id else { return nil }
            path[1] = id.uuidString
        }
        parts.path = "/" + path.joined(separator: "/")
        if path.count > 1, let id = UUID(uuidString: path[1]), path.first == "projects",
           let index = parts.queryItems?.firstIndex(where: { $0.name == "service" }), let name = parts.queryItems?[index].value, UUID(uuidString: name) == nil {
            let project = model.open(id)
            if project.services == nil { await project.load() }
            parts.queryItems?[index].value = project.services?.first { $0.service.name == name }?.id.uuidString
        }
        return parts.url.flatMap(Place.init(address:))
    }

    static func look() {
        #if os(iOS)
        guard let look = UserDefaults.standard.string(forKey: "look") else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = look == "dark" ? .dark : .light }
        }
        #endif
    }
}
#endif
