import Foundation

// The cases of web/src/features/search/{rank,find,settings,visits}.test.ts, against the app's port.
// Run by check.sh.

// MARK: What the index needs of the rest of the app

struct Installation: Equatable, Sendable {
    let id = UUID()
    var server = URL(string: "https://example.com")!
    var dashboardURL: URL { server }
    var ownDashboardURL: URL { server }
    struct Local: Equatable, Sendable { let publicURL: URL }
    var local: Local?
    var isDemo: Bool { false }
    func url(_ hostname: String, localHostname: String?) -> URL? { URL(string: "https://\(localHostname ?? hostname)") }
    func address(_ hostname: String, localHostname: String?) -> String { hostname }
}
enum AppLinks {
    static let guides = URL(string: "https://example.com/guides")!
    static let support = URL(string: "https://example.com/support")!
}
enum Session {
    struct Workspace { let id: UUID; let name: String; let role: String?; var logo: String? }
}
struct Destination { var address: String?; var projectID, environmentID, serviceID, deploymentID: UUID?; var tab: ServicePlace? }
struct SvcVolume { let id: UUID; let name: String; let mountPath: String; let nodeId: UUID?; let usedBytes: Int64?; let createdAt: Date }
enum DSIconElement: Sendable { case path(String), circle(CGFloat, CGFloat, CGFloat), ellipse(CGFloat, CGFloat, CGFloat, CGFloat), rect(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) }
typealias Icons = DSIcons
/// The app says "deploying" of an image that is pulled (DeploymentWords.swift).
extension Deployment { var phase: String { status.rawValue } }

// MARK: Checking

var failures = 0, checks = 0
@MainActor func expect<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
    checks += 1
    if got != want { failures += 1; print("main.swift:\(line): got \(got), not \(want)") }
}
@MainActor func expect(_ holds: Bool, line: Int = #line) { expect(holds, true, line: line) }

/// The best round counts: the others say how busy the machine is.
@MainActor func quickest(_ work: () -> Void) -> Duration { (0..<5).map { _ in ContinuousClock().measure(work) }.min()! }

/// The same number for the same name.
@MainActor func id(_ name: String) -> UUID {
    var hash: UInt64 = 14695981039346656037
    for byte in name.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
    return UUID(uuidString: String(format: "%08x-0000-4000-8000-%012llx", UInt32(truncatingIfNeeded: hash >> 32), hash & 0xFFFF_FFFF_FFFF))!
}

// MARK: The order (rank.test.ts)

struct Item: Findable {
    var name: String
    var words = "", place: String?, within = "", of: [String] = [], kind: String?, part = false, far = false, near = 0.0
    init(_ name: String, words: String = "", place: String? = nil, within: String = "", of: [String] = [], kind: String? = nil, part: Bool = false, far: Bool = false, near: Double = 0) {
        (self.name, self.words, self.place, self.within, self.of, self.kind, self.part, self.far, self.near) = (name, words, place, within, of, kind, part, far, near)
    }
}
@MainActor func names(_ query: String, _ items: [Item]) -> [String] { SearchRank.rank(query, items).map(\.name) }
@MainActor func names(_ query: String, _ items: [String]) -> [String] { names(query, items.map { Item($0) }) }

expect(names("api", ["rapid", "storefront-api", "api-gateway", "api"]), ["api", "api-gateway", "storefront-api", "rapid"])
expect(names("api", [Item("api", place: "far"), Item("api-gateway", near: 99)]), ["api", "api-gateway"])
expect(SearchRank.rank("api", [Item("api", place: "far"), Item("api", place: "here", near: 60)]).map(\.place), ["here", "far"])
expect(names("post", ["postgres-replica", "postgres"]), ["postgres", "postgres-replica"])
expect(SearchRank.rank("x", [Item("x", place: "1"), Item("x", place: "2")]).map(\.place), ["1", "2"])
let twoStep = Item("Two-step sign-in", words: "2fa mfa totp authenticator")
expect(names("2fa", [twoStep, Item("2fa-service")]), ["2fa-service", "Two-step sign-in"])
expect(names("authen", [twoStep]), ["Two-step sign-in"])
expect(names("mfa", [twoStep, Item("mail-mfa"), Item("commfa")]), ["mail-mfa", "Two-step sign-in", "commfa"])
let shopApi = Item("api", place: "Storefront")
expect(names("storefront api", [shopApi, Item("api", place: "Blog"), Item("storefront-api")]), ["storefront-api", "api"])
expect(names("api store", [shopApi]), ["api"])
expect(names("api blog", [shopApi]), [])
let logs = Item("Logs", place: "api", within: "Storefront", part: true)
expect(names("api", [logs, Item("api")]), ["api"])
expect(names("storefront", [logs]), [])
expect(names("api logs", [logs, Item("Logs", place: "web", within: "Storefront", part: true)]), ["Logs"])
expect(names("storefront logs", [logs]), ["Logs"])
let memory = Item("Memory", place: "api", part: true, far: true)
expect(names("memory", [memory, Item("memory-game"), Item("shared-memory")]), ["memory-game", "shared-memory", "Memory"])
expect(names("memory", [memory]), ["Memory"])
@MainActor func volume(_ name: String) -> Item { Item(name, kind: "volume") }
expect(names("volume", [volume("uploads"), Item("volume-mounter"), volume("pgdata"), Item("web")]), ["pgdata", "uploads", "volume-mounter"])
expect(names("volume up", [volume("uploads"), volume("pgdata")]), ["uploads"])
do {
    func logs(_ of: String..., near: Double = 0) -> Item { Item("Logs", place: of[0], within: of.count > 1 ? of[1] : "", of: of, part: true, near: near) }
    expect(SearchRank.rank("api logs", [logs("api-gateway", "shop", near: 80), logs("api", "docs")])[0].of, ["api", "docs"])
    expect(SearchRank.rank("shop logs", [logs("api", "shop"), logs("shop")])[0].of, ["shop"])
}
expect(names("shop api", [Item("Open api-shop.example.com", place: "api", of: ["api", "shop"], part: true, near: 80), Item("api", place: "shop", of: ["shop"], near: 78)]), ["api", "Open api-shop.example.com"])
expect(names("deploy", [Item("Pre-deploy command"), Item("Redeploy", words: "deploy restart"), Item("Deployments")]), ["Deployments", "Redeploy", "Pre-deploy command"])
expect(SearchRank.fold("Storefront_API  v2"), "storefront api v2")
expect(SearchRank.fold("İşlem-ığüşöç"), "islem igusoc")
expect(names("STOREFRONT API", ["storefront-api"]), ["storefront-api"])
expect(names("storefrontapi", ["storefront-api"]), ["storefront-api"])
expect(names("odeme", ["ödeme"]), ["ödeme"])
expect(names("two step", ["Two-step sign-in"]), ["Two-step sign-in"])
expect(names("pg", ["postgres", "web"]), ["postgres"])
expect(names("sa", ["storefront-api", "web"]), ["storefront-api"])
expect(names("wrk", ["worker", "network"]), ["worker"])
expect(names("cron", ["cluster-registry-monitoring-agent"]), [])
expect(names("ap", ["api", "app", "apex", "alpha"]), ["api", "app", "apex"])
expect(names("postgers", ["postgres", "web"]), ["postgres"])
expect(names("memroy", [Item("Limits", words: "memory cpu")]), ["Limits"])
expect(names("stagging", ["staging"]), ["staging"])
expect(names("wbe", ["web"]), [])
expect([SearchRank.oneSlip("abcd", "abdc"), SearchRank.oneSlip("abcd", "abxd"), SearchRank.oneSlip("abcd", "abd"), SearchRank.oneSlip("abcd", "dcba")], [true, true, true, false])
expect(names("", ["api"]), [])
expect(names(" - ", ["api"]), [])
expect(SearchRank.fit("", Item("api")), 0)
do {
    let many = (0..<5000).map { Item("service-\($0)", words: "postgres database sql", place: "project-\($0 % 40)") }
    _ = SearchRank.rank("warm", many)
    let took = quickest { for q in ["s", "se", "service", "service 42", "project 7 service", "nothing at all"] { _ = SearchRank.rank(q, many) } }
    expect(took < .milliseconds(600))
    print("six letters over 5000 names: \(took)")
}

// MARK: A small installation (find.test.ts)

let prod = id("e1"), staging = id("e2")
@MainActor func make<T: Decodable>(_ json: [String: Any], as: T.Type = T.self) -> T {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try! decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: json))
}
struct Sv { var name: String, kind = "app", template = "", source = "repo", repo: String? = nil, volume: String? = nil, state = "online" }
@MainActor func project(_ name: String, _ services: [Sv], environments: [(UUID, String)] = [(prod, "production")], workspace: String = "w1") -> ProjectSummary {
    make(["id": id("p-\(name)").uuidString, "workspaceId": id(workspace).uuidString, "name": name, "favorite": false, "updatedAt": "2026-01-01T00:00:00Z",
          "services": services.count, "running": services.count, "failing": 0, "deploying": 0,
          "environments": environments.map { ["id": $0.0.uuidString, "name": $0.1, "services": 1, "running": 1, "failing": 0, "deploying": 0] },
          "preview": services.map { s in
              var p: [String: Any] = ["id": id("\(name)/\(s.name)").uuidString, "name": s.name, "kind": s.kind, "template": s.template, "icon": "", "sourceType": s.source, "state": ["is": s.state]]
              if let repo = s.repo { p["repo"] = repo }
              if let volume = s.volume { p["volumes"] = [["id": id("v-\(volume)").uuidString, "name": volume, "environmentId": prod.uuidString]] }
              return p
          }])
}
@MainActor func service(_ name: String, _ more: [String: Any] = [:]) -> CanvasService {
    make(["service": ["id": id("storefront/\(name)").uuidString, "name": name, "kind": "app", "template": ""], "config": ["source": ["type": "repo"]], "state": ["is": "online"],
          "deployment": ["id": id("d-\(name)").uuidString, "status": "active", "createdAt": "2026-01-01T00:00:00Z"], "domains": [], "volumes": []].merging(more) { $1 })
}
@MainActor func environment(_ id: UUID, _ name: String) -> ProjEnvironment { make(["id": id.uuidString, "name": name, "slug": name, "createdAt": "2026-01-01T00:00:00Z"]) }

let shop = project("storefront", [Sv(name: "api", repo: "https://github.com/acme/backend"), Sv(name: "web"), Sv(name: "worker"),
                                  Sv(name: "postgres", kind: "database", template: "postgres", source: "image", volume: "pgdata")],
                   environments: [(prod, "production"), (staging, "staging")])
let analytics = project("analytics", [Sv(name: "api"), Sv(name: "ingest", source: "code"), Sv(name: "redis", kind: "database", template: "redis", source: "image")])
let store = id("p-storefront"), api = id("storefront/api")

var home = SearchWorld(installation: Installation())
home.admin = true
home.role = "owner"
home.projects = [shop, analytics]
home.servers = [(id("n1"), "fsn1-a")]
home.workspaces = [Session.Workspace(id: id("w1"), name: "Acme", role: "owner")]
home.workspace = id("w1")
home.appearance = "dark"
home.panes = SettingsPane.allCases.filter { $0 != .thisMac }
home.mac = true
@MainActor func with(_ world: SearchWorld, _ change: (inout SearchWorld) -> Void) -> SearchWorld { var w = world; change(&w); return w }
let map = with(home) {
    $0.at = Place(project: store)
    $0.environments = [environment(prod, "production"), environment(staging, "staging")]
    $0.services = ["api", "web", "worker", "postgres"].map { service($0) }
}
let inApi = with(map) {
    $0.at.service = api
    $0.doings = { $0.service != api ? [] : [.init(action: .redeploy, label: "Redeploy"), .init(action: .terminal, label: "Terminal"), .init(action: .stop, label: "Stop…"),
                                            .init(action: .delete, label: "Delete Service…")] }
}

@MainActor func says(_ l: SearchLine) -> String { l.place.map { "\(l.name) · \($0)" } ?? l.name }
@MainActor func find(_ query: String, _ w: SearchWorld) -> SearchIndex.Found { SearchIndex(w).find(query) }
@MainActor func top(_ query: String, _ w: SearchWorld, _ n: Int = 1) -> [String] { find(query, w).lines.prefix(n).map(says) }
@MainActor func first(_ query: String, _ w: SearchWorld) -> SearchLine { find(query, w).lines[0] }

// Things
expect(top("storefront", home), ["storefront"])
expect(top("ingest", home), ["ingest · analytics"])
expect(first("ingest", home).target, Place(project: id("p-analytics"), service: id("analytics/ingest")))
expect(top("pgdata", home), ["pgdata · postgres · storefront"])
expect(top("fsn", home), ["fsn1-a · Servers"])
expect(first("fsn", home).target, Place(home: .servers, server: id("n1")))
expect(top("sql", home), ["postgres · storefront"])
expect(top("function", home), ["ingest · analytics"])
expect(top("database", home, 3), ["postgres · storefront", "redis · analytics", "New Project"])
expect(top("volume", home), ["pgdata · postgres · storefront"])
expect(top("environment", map), ["staging · Environments"])
expect(top("server", home, 2), ["fsn1-a · Servers", "Servers"])
expect(top("backend", home), ["api · storefront"])
expect(top("work", home, 2), ["worker · storefront", "Workspace · People"])
@MainActor func visit(_ change: (inout Place) -> Void) -> SearchVisit { var place = Place(); change(&place); return SearchVisit(place, opening: prod)! }
let visited = with(home) { $0.visits = [visit { $0.project = id("p-analytics"); $0.service = id("analytics/api") }] }
expect(top("api", visited, 2), ["api · analytics", "api · storefront"])
expect(top("api", with(map) { $0.visits = visited.visits }, 2), ["api", "api · analytics"])
expect(top("analytics api", map), ["api · analytics"])

let second = with(home) {
    $0.projects += [project("site", [], workspace: "w2")]
    $0.workspaces.append(Session.Workspace(id: id("w2"), name: "Northwind", role: "owner"))
}
expect(top("site", second), ["site · Northwind"])
expect(top("storefront", second), ["storefront"])
expect(top("acme storefront", second), ["storefront"])

// Settings
@MainActor func at(_ query: String) -> String { "\(says(first(query, home))) > \(first(query, home).target?.pane?.rawValue ?? first(query, home).target?.home.rawValue ?? "")" }
expect(at("2fa"), "Two-step sign-in · You > you")
expect(at("password"), "Password · You > you")
expect(at("smtp"), "Email server · Notifications > notifications")
expect(at("gitlab"), "Git servers · Sources > sources")
expect(at("audit"), "Activity Log · Settings > activity")
expect(at("superuser"), "Administrators · Settings > administrators")
expect(at("add administrator"), "Add Administrator… · Administrators > administrators")
expect(at("settings"), "Settings > settings")
expect(at("servers"), "Servers > servers")
expect(top("memory", inApi), ["Memory limit · api"])
do {
    var place = Place(project: store, service: api, servicePlace: .settings, section: "scale")
    place.asked.requests = "deploy.resources.memoryMB"
    expect(first("memory", inApi).target, place)
}
expect(top("dockerfile", inApi), ["Dockerfile path · api"])
expect(find("build server", inApi).lines.map(says).filter { $0.hasPrefix("Build on") }, [])
expect(top("build server", with(inApi) { $0.buildServer = true }), ["Build on a build server · api"])
expect(top("build server", with(inApi) { $0.addsBuildServers = true }), ["Build on a build server · api"])
expect(top("domain", inApi, 2), ["Domains · api", "Domains · Settings"])
expect(top("settings", inApi, 2), ["Settings · api", "Settings · storefront"])
expect(top("settings", map), ["Settings · storefront"])
expect(top("logs", inApi, 2), ["Logs · api", "Logs · storefront"])
expect(top("webhook", map), ["Webhooks · storefront"])
expect(top("postgres password", home), ["Password · postgres · storefront"])
expect(top("web logs", inApi), ["Logs · web"])
expect(top("analytics health", map), ["Health · analytics"])
expect(find("worker", map).lines.filter { $0.place == "worker" }.map(says), [])
expect(top("memory", home, 3), ["Memory limit · api · storefront", "Memory limit · web · storefront", "Memory limit · worker · storefront"])
expect(top("password", home, 2), ["Password · You", "Passwords · Sign-In"])
do {
    let lines = find("s", with(home) { $0.projects = [shop, project("search-tools", [Sv(name: "search")])] }).lines
    let named = lines.firstIndex { $0.name == "search" } ?? .max, guessed = lines.firstIndex { $0.part && $0.place?.contains("·") == true } ?? .max
    expect(named < guessed)
}
// In the nearest service that has them, when what is open does not
expect(top("retention", inApi), ["Keep for · postgres"])
expect(top("postgis", inApi), ["Extensions · postgres"])
expect(top("bun", inApi), ["Runtime · ingest · analytics"])
expect(top("connection string", inApi), ["Overview · postgres"])
expect(first("restore drill", inApi).target?.servicePlace, .backups)
expect(top("endpoint", with(home) { $0.projects = [shop, project("media", [Sv(name: "uploads", kind: "bucket", template: "bucket", source: "")])] }), ["Overview · uploads · media"])
expect(top("dockerfile", with(home) { $0.projects = [project("site", [Sv(name: "web", source: "image")]), shop] }), ["Dockerfile path · api · storefront"])
// Of the thing typed in full, however lately another was open
let more = with(home) {
    $0.projects = [project("shop", [Sv(name: "api-gateway"), Sv(name: "api")]), project("docs", [Sv(name: "site")])]
    $0.visits = [visit { $0.project = id("p-shop"); $0.service = id("shop/api-gateway") }]
}
expect(top("api logs", more), ["Logs · api · shop"])
expect(top("api gateway logs", more), ["Logs · api-gateway · shop"])
expect(top("docs memory", with(more) { $0.projects += [analytics, shop] }, 2), ["Health · docs", "Memory limit · site · docs"])
expect(top("delete docs", more), ["Delete Project… · docs"])
expect(top("docs name", more), ["Project name · docs"])
// The way one would ask somebody
expect(top("logs of the api", inApi), ["Logs · api"])
expect(top("open settings", home), ["Settings"])
expect(top("project settings", inApi), ["Settings · storefront"])
expect(top("change password", home), ["Password · You"])
expect([top("new service", map), top("new service", home)], [["Add… · storefront"], ["New Project"]])
expect(top("the shop", with(home) { $0.projects = [project("the-shop", []), project("shop", [])] }), ["the-shop"])
expect(top("go", with(home) { $0.projects = [project("go", [])] }), ["go"])
expect(top("env", inApi, 2), ["Variables · api", "Environments · storefront"])
expect(top("scale", inApi), ["Replicas · api"])
expect(top("restore", map), ["Backups · postgres"])
// Those that mean something for what it is
let elsewhere = with(home) {
    $0.projects = [project("jobs", [Sv(name: "nightly", state: "scheduled"), Sv(name: "resize", source: "code"), Sv(name: "uploads", kind: "bucket", template: "bucket")])]
}
expect(top("nightly replicas", elsewhere), [])
expect(top("resize replicas", elsewhere), [])
expect(top("resize scale to zero", elsewhere), ["Scale to zero · resize · jobs"])
expect(top("uploads endpoint", elsewhere), ["Overview · uploads · jobs"])
let resizing = with(elsewhere) {
    $0.at = Place(project: id("p-jobs"))
    $0.environments = [environment(prod, "production")]
    $0.services = [service("resize", ["service": ["id": id("jobs/resize").uuidString, "name": "resize", "kind": "app", "template": ""], "config": ["source": ["type": "code", "mode": "worker"]]])]
}
expect(top("resize replicas", resizing), ["Replicas · resize"])
expect(top("resize scale to zero", resizing), [])
// Of a volume
@MainActor func volumeOf(_ name: String, kind: String = "app") -> SearchWorld {
    with(map) {
        $0.at.volume = id("v1")
        $0.services = [service("api"), service(name, ["service": ["id": id("storefront/\(name)").uuidString, "name": name, "kind": kind, "template": kind == "app" ? "" : name],
                                                     "volumes": [["id": id("v1").uuidString, "name": "uploads"]]])]
    }
}
expect(top("mount", volumeOf("web")), ["Mounted at · uploads"])
expect(top("retention", volumeOf("web")), ["Keep for · uploads"])
expect(first("retention", volumeOf("web")).target, Place(project: store, volume: id("v1"), servicePlace: .backups))
expect(!top("retention", volumeOf("postgres", kind: "database"), 9).contains("Keep for · uploads"))

let member = with(home) { $0.admin = false; $0.role = "member"; $0.servers = []; $0.panes = [.you, .sources, .people, .agents, .notifications] }
expect(top("smtp", member), [])
expect(!top("servers", member).contains("Servers"))
expect(!top("new workspace", member).contains("New Workspace…"))
expect(top("superuser", member), [])
expect(top("2fa", member), ["Two-step sign-in · You"])
// What only an admin or an owner can do is offered to them alone, and recovery codes to who has some
do {
    func inPeople(_ role: String) -> [String] { SearchSettings.installation[.people]!.filter { $0.fits(role: role) }.map(\.name) }
    expect(inPeople("owner").contains("Delete Workspace…"))
    expect(!inPeople("admin").contains("Delete Workspace…"))
    expect(inPeople("member"), ["People", "Members"])
    expect(SearchSettings.project.filter { $0.pane == .general && $0.group == nil }.flatMap(\.entries).filter { $0.fits(role: "viewer") }.map(\.name), [])
    expect(top("recovery codes", with(home) { $0.twoStep = true }), ["Recovery codes · You"])
    expect(!top("recovery codes", home, 9).contains("Recovery codes · You"))
}

// Doings
@MainActor func acting(_ role: String) -> SearchWorld { with(inApi) { $0.role = role; $0.workspaces = [Session.Workspace(id: id("w1"), name: "Acme", role: role)] } }
@MainActor func all(_ query: String, _ w: SearchWorld) -> [String] { find(query, w).lines.map(\.name) }
expect(all("environment", acting("admin")).contains("New Environment…"))
expect(!all("environment", acting("member")).contains("New Environment…"))
expect(all("add", acting("member")).contains("Add…"))
expect(!all("add", acting("viewer")).contains("Add…"))
expect(!all("new project", acting("viewer")).contains("New Project"))
expect(["Variables", "Shared Variables"].allSatisfy(all("variables", acting("member")).contains))
expect(all("variables", acting("viewer")), [])
expect(!all("postgres data", acting("viewer")).contains("Data"))
expect(find("stop", acting("viewer")).ask, [])
expect(SearchIndex(acting("viewer")).beginning(rows: 9).ask, [])
expect(find("api", inApi).ask.map(\.service), [api])
expect(find("worker", map).ask, [])
expect(find("stop worker", map).ask.map(\.service), [id("storefront/worker")])
expect(find("restart ingest", home).ask, [SearchService(project: id("p-analytics"), service: id("analytics/ingest"))])
expect(first("terminal", inApi).target, Place(project: store, service: api, terminal: true))
expect(first("shell", inApi).name, "Terminal")
expect(top("restart", inApi), ["Redeploy · api"])
expect(top("delete", inApi), ["Delete Service… · api"])
expect(first("stop", inApi).leads, .does(.service(SearchService(project: store, service: api), .stop)))
expect(first("dark", home).leads, .does(.appearance("dark")))
expect(top("theme", home, 3), ["Light · Appearance", "Dark · Appearance", "Automatic · Appearance"])
expect(top("docker compose", map), ["Compose File · storefront"])
expect(top("railway", home), ["Move from Railway · New Project"])
expect(all("compose", acting("viewer")), [])
expect(top("add server", home), ["Add Server…"])
expect(top("logout", home), ["Sign Out…"])
expect(top("trash", home), ["Recently Deleted"])
expect(top("new", map, 2), ["New Environment… · storefront", "New Project"])
expect(top("new", home), ["New Project"])
// Not ready on Enter while nothing says to which service
do {
    func can(_ names: [String], not: [String] = []) -> (SearchService) -> [SearchWorld.Doing]? {
        let can = Set(names.map { id($0) }), cannot = Set(not.map { id($0) })
        return { can.contains($0.service) ? [.init(action: .redeploy, label: "Redeploy"), .init(action: .stop, label: "Stop…")] : cannot.contains($0.service) ? [] : nil }
    }
    func ready(_ query: String, _ w: SearchWorld) -> String {
        let found = find(query, w)
        return "\(found.lines.first.map(says) ?? ""): \(found.ready)"
    }
    let some = can(["storefront/api", "storefront/web", "storefront/worker", "storefront/postgres", "analytics/api"])
    expect(ready("redeploy", with(inApi) { $0.doings = some }), "Redeploy · api: true")
    expect(ready("redeploy", with(map) { $0.doings = some }), "Redeploy · api: false")
    expect(ready("redeploy web", with(map) { $0.doings = some }), "Redeploy · web: true")
    expect(ready("redeploy web", with(home) { $0.projects = [shop, project("docs", [Sv(name: "web")])]; $0.doings = can(["storefront/web"]) }), "Redeploy · web · storefront: false")
    let many = ["a", "b", "c", "d", "e"].map { project($0, [Sv(name: "web")]) }
    let one = with(home) { $0.projects = many; $0.doings = can(["a/web"], not: ["b/web", "c/web"]) }
    expect(ready("redeploy web", one), "Redeploy · web · a: false")
    expect(ready("redeploy", one), "Redeploy · web · a: false")
    // The only one here that can be.
    expect(ready("redeploy", with(map) { $0.projects = [project("storefront", [Sv(name: "web"), Sv(name: "api")])] + many; $0.doings = can(["storefront/web"], not: ["storefront/api"]) }), "Redeploy · web: true")
    // The one here is meant, though another project has one too; from outside either may be.
    expect(ready("redeploy api", with(map) { $0.doings = some }), "Redeploy · api: true")
    expect(ready("redeploy api", with(home) { $0.doings = some }), "Redeploy · api · storefront: false")
    expect(ready("redeploy analytics api", with(home) { $0.doings = some }), "Redeploy · api · analytics: true")
    // This one asks first.
    expect(ready("stop", with(map) { $0.doings = some }), "Stop… · api: true")
}
let waiting = with(map) { $0.services = [service("api", ["variablesChanged": true, "changes": 2]), service("web", ["settingsChanged": true]), service("worker")] }
expect(first("deploy", waiting).name, "Deploy 3 Changes")
expect(first("deploy", waiting).leads, .does(.deploy([api, id("storefront/web")])))
expect(top("deploy", with(waiting) { $0.at.service = id("storefront/web") }), ["Deploy 3 Changes · storefront"])
expect(!top("deploy", map).joined().contains("Change"))
expect(first("staging", with(inApi) { $0.at.servicePlace = .logs }).target, Place(project: store, environment: staging, service: api, servicePlace: .logs))
expect(first("production", with(inApi) { $0.at.environment = staging }).target, Place(project: store, service: api))
expect(first("sync", with(inApi) { $0.at.environment = staging }).name, "Sync staging From…")

// Nothing typed
let visits = [visit { $0.project = store; $0.service = api }, visit { $0.project = store }, visit { $0.home = .settings; $0.pane = .backups },
              visit { $0.project = store; $0.service = id("storefront/web"); $0.environment = staging }, visit { $0.project = store; $0.service = id("gone") },
              visit { $0.home = .servers; $0.server = id("n1") }]
@MainActor func recent(_ w: SearchWorld) -> [String] {
    let found = SearchIndex(w).beginning(rows: 9)
    return found.lines.prefix { $0.id != found.doings }.map(says)
}
@MainActor func here(_ w: SearchWorld) -> [String] {
    let found = SearchIndex(w).beginning(rows: 9)
    return found.lines.drop { $0.id != found.doings }.map(\.name)
}
expect(Array(recent(with(home) { $0.visits = visits }).prefix(5)), ["api · storefront", "storefront", "Backups · Settings", "web · storefront · staging", "fsn1-a · Servers"])
expect(Array(recent(with(inApi) { $0.visits = visits }).prefix(3)), ["Backups · Settings", "web · staging", "fsn1-a · Servers"])
expect(!recent(with(home) { $0.at = Place(home: .settings, pane: .backups); $0.visits = visits }).contains("Backups · Settings"))
do {
    let lines = SearchIndex(with(map) { $0.at.environment = staging; $0.visits = [visits[3], visits[0]] }).beginning(rows: 9).lines
    expect(lines.prefix(2).map(says), ["web", "api · production"])
    expect(lines.prefix(2).map(\.target), [Place(project: store, environment: staging, service: id("storefront/web")), Place(project: store, service: api)])
}
expect(here(home), ["New Project"])
expect(here(map), ["Add…", "Arrange", "Show Everything", "staging"])
expect(here(with(home) { $0.at = Place(home: .settings, pane: .you) }), [])
let changed = service("api", ["variablesChanged": true, "domains": [["id": id("d1").uuidString, "hostname": "api.example.com", "kind": "custom", "dns": ["state": "live"]]]])
expect(here(with(inApi) { $0.services = [changed] }), ["Deploy 1 Change", "Open api.example.com", "Redeploy", "Terminal", "Stop…"])
do {
    let back = SearchIndex(with(map) { $0.at.environment = staging; $0.visits = [visit { $0.project = store }] }).beginning(rows: 9)
    expect(says(back.lines[0]), "storefront · production")
    expect(!back.lines.map(says).contains("production · Environments"))
}
for w in [home, map, inApi, with(home) { $0.visits = visits }] { expect(SearchIndex(w).beginning(rows: 9).lines.count <= 9) }
expect(SearchIndex(with(home) { $0.projects = [] }).beginning(rows: 9).lines.map(\.name), ["New Project", "Servers", "Settings"])

do {
    let many = (0..<30).map { p in project("project-\(p)", (0..<10).map { Sv(name: "service-\(p)-\($0)") }) }
    let w = with(home) { $0.projects = many }
    _ = find("warm", w)
    let queries = ["s", "se", "ser", "service-29-9", "memory", "project-7 logs", "zzzz"]
    let took = quickest { for q in queries { _ = find(q, w) } }
    expect(took / queries.count < .milliseconds(25))
    print("a letter over 300 services: \(took / queries.count)")
    expect(top("service-29-9", w), ["service-29-9 · project-29"])
    expect(top("project-7 logs", w)[0].contains("project-7"))
}

// MARK: Settings (settings.test.ts)

@MainActor func section(_ word: String, _ kind: SearchSettings.Kind) -> [String] {
    SearchSettings.service.filter { $0.fits(kind) && " \($0.entry.name) \($0.entry.words)".lowercased().contains(" \(word)") }.map(\.section).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
}
let repo = SearchSettings.Kind(kind: "app", source: "repo"), image = SearchSettings.Kind(kind: "app", source: "image"), code = SearchSettings.Kind(kind: "app", source: "code")
let postgres = SearchSettings.Kind(kind: "database", template: "postgres", source: "image"), bucket = SearchSettings.Kind(kind: "bucket", template: "bucket")
expect(Set(SearchSettings.installation.keys), Set(SettingsPane.allCases))
expect(Set(SearchSettings.project.map(\.pane)), Set(ProjectPane.allCases))
expect(Set(SearchSettings.places.keys), Set(ServicePlace.allCases))
expect(section("dockerfile", repo), ["source"])
expect(section("domain", repo), ["networking"])
expect(section("ram", repo), ["scale"])
expect(section("pgvector", postgres), ["database"])
expect(section("dockerfile", image), [])
expect(section("replicas", postgres), [])
expect(section("bun", code), ["source"])
// Not before there is a build server to build on.
expect(section("build server", repo), [])
expect(section("build server", .init(kind: "app", source: "repo", buildServer: true)), ["source"])
expect(section("build server", .init(kind: "app", source: "image", buildServer: true)), [])
expect(section("failover", .init(kind: "database", template: "mysql", source: "image")), [])
expect(section("password", .init(kind: "database", template: "postgres", source: "image", standby: true)), [])
expect(SearchSettings.service.filter { $0.fits(bucket) }.map(\.entry.name), ["Name", "Browser access (CORS)", "Keys"])
// A function starts its code itself, and nothing that runs on a schedule keeps running.
expect(section("entrypoint", code), [])
expect(section("entrypoint", postgres), ["deploy"])
expect(section("crash", .init(kind: "app", source: "image", cron: true)), [])
expect(section("sigterm", .init(kind: "app", source: "image", cron: true)), [])
// What sends a request starts nothing, and has its request to set.
let request = SearchSettings.Kind(kind: "app", source: "http", cron: true)
expect(section("entrypoint", request), [])
expect(section("chromium", request), [])
expect(section("bearer", request), [])
for word in ["webhook", "authorization", "payload", "retries", "post"] { expect(section(word, request), ["source"]) }
expect(section("payload", image), [])
expect(SearchSettings.service.filter { $0.fits(request) }.compactMap(\.row).filter { $0.hasPrefix("source.") },
       ["url", "method", "headers", "body", "retries", "timeoutSeconds"].map { "source.request.\($0)" })

// MARK: What was opened (visits.test.ts)

expect(SearchVisit(Place()), nil)
expect(SearchVisit(Place(home: .servers)), nil)
expect(SearchVisit(Place(page: .newProject)), nil)
expect(SearchVisit(Place(home: .servers, server: id("n1")))?.kind, .server)
expect(SearchVisit(Place(project: store, environment: staging, projectPlace: .logs))?.environment, staging)
expect(SearchVisit(Place(project: store, environment: prod), opening: prod)?.environment, nil)
expect(SearchVisit(Place(project: store, volume: id("v1")))?.kind, .volume)
do {
    let a = visit { $0.project = store; $0.service = id("a") }, b = visit { $0.project = store; $0.service = id("b") }
    expect(SearchVisit.with(b, [a, b]), [b, a])
    var list: [SearchVisit] = []
    for i in 0..<60 { list = SearchVisit.with(visit { $0.project = store; $0.service = id("s\(i)") }, list) }
    expect(list.count, 24)
}

print(failures == 0 ? "\(checks) checks passed" : "\(failures) of \(checks) checks failed")
exit(failures == 0 ? 0 : 1)
