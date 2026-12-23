import AppKit
import Observation
import SwiftUI
import WebKit

/// The first folder: dropped into the mould the mark came out of, it is running a moment later and its
/// own page is there. Only what can go without a question goes this way (one app, nothing missing);
/// anything else opens as the projects page would open it.
@MainActor
@Observable
final class MacFirstDrop {
    enum State: Equatable {
        case waiting, reading
        case building(since: Date)
        case live(URL?)
        case failed(String)
    }

    let installation: Installation
    private(set) var state: State = .waiting
    /// The folder's name.
    private(set) var name = ""
    /// Why what is carried cannot be dropped.
    private(set) var refusal: String?
    /// Something could not be read, said under the words.
    private(set) var trouble: String?
    /// The folder's own icon, on its way into the plate from here.
    private(set) var icon: NSImage?
    private(set) var from: CGPoint = .zero
    private(set) var made: HomeCreated?
    /// Its address for everyone, while only this Mac opens it.
    private(set) var waiting: String?

    @ObservationIgnored private var left = false
    @ObservationIgnored private var shot: MacPageShot?

    init(_ installation: Installation) { self.installation = installation }

    /// Nobody looks any more: what is on its way arrives, and nothing is followed after that.
    func cancel() { left = true }

    // MARK: Carried

    func carries(_ url: URL?) {
        guard let url else { return }
        name = url.deletingPathExtension().lastPathComponent
        let folder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        refusal = folder || url.pathExtension.lowercased() == "zip" ? nil : "Drop a folder or a .zip"
    }

    func carriesSeveral() { refusal = "One folder at a time" }
    func letsGo() { refusal = nil }

    // MARK: Dropped

    /// Takes the folder. `unusual` gets one that needs an answer first.
    func take(_ url: URL, at point: CGPoint, workspace: UUID?, on stage: MacStage, unusual: @escaping (URL) -> Void) {
        guard state == .waiting else { return }
        carries(url)
        guard refusal == nil else {
            trouble = refusal
            refusal = nil
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        (state, trouble, from, icon) = (.reading, nil, point, NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false)))
        Task {
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let client = installation.client()
                if await client.plansFolders() == true {
                    let (packed, planned) = try await Self.plan(url, name: name, workspace: workspace, client)
                    guard Self.simple(planned, packed) else {
                        state = .waiting
                        icon = nil
                        return unusual(url)
                    }
                    state = .building(since: .now)
                    if !left { stage.take(from: point) }
                    return await build(planned, packed, workspace: workspace, on: stage)
                }
                let (tree, plan) = try await Task.detached(priority: .userInitiated) { () throws -> (any DropTree, DropPlan) in
                    if url.pathExtension.lowercased() == "zip" {
                        let tree = try ZipTree(url: url)
                        return (tree, DropPlanner.plan(tree))
                    }
                    let tree = try FolderTree(url: url, prune: DropPlanner.prune)
                    return (tree, DropPlanner.plan(tree, pruned: tree.pruned))
                }.value
                guard Self.simple(plan) else {
                    state = .waiting
                    icon = nil
                    return unusual(url)
                }
                state = .building(since: .now)
                if !left { stage.take(from: point) }
                await build(tree, plan, workspace: workspace, on: stage)
            } catch {
                (state, icon) = (.waiting, nil)
                trouble = FolderWork.sentence(error)
                if !left { stage.carry(nil, in: .zero) }
            }
        }
    }

    /// Back to the empty place.
    func again(on stage: MacStage) {
        (state, trouble, icon) = (.waiting, nil, nil)
        stage.enter(.drop)
    }

    /// Read here and planned by the server (ADR 0106).
    private static func plan(_ url: URL, name: String, workspace: UUID?, _ client: APIClient) async throws -> (PackedFolder, PlannedFolder) {
        let packed = try await Task.detached(priority: .userInitiated) {
            FolderWork.isArchive(url) ? try PackedFolder.archive(url, name: name, access: FolderAccess(url)) : try PackedFolder.pack([url], name: name)
        }.value
        return (packed, try await client.plan(packed, for: FolderPlace(workspace: workspace)) { _ in })
    }

    /// One app or a folder of pages, with nothing to ask or to say first.
    private static func simple(_ planned: PlannedFolder, _ packed: PackedFolder) -> Bool {
        let asks = FolderQuestions(planned, env: packed.env, update: false)
        return planned.plan.kind != "unclear" && planned.update == nil && planned.plan.apps.count == 1 && planned.plan.databases.isEmpty && planned.plan.notes.isEmpty
            && asks.needed.isEmpty && asks.starts.isEmpty
    }

    private func build(_ planned: PlannedFolder, _ packed: PackedFolder, workspace: UUID?, on stage: MacStage) async {
        do {
            let answers = FolderQuestions(planned, env: packed.env, update: false).answers(values: [:], start: [:], databases: [:])
            let done = try await installation.client().apply(planned.id, answers, to: FolderPlace(workspace: workspace))
            name = done.project.name
            await follow(done.project.id, done.environment.id, on: stage)
        } catch { state = .failed(FolderWork.sentence(error)) }
    }

    /// The same, as this Mac plans it for an older installation.
    private static func simple(_ plan: DropPlan) -> Bool {
        [.app, .staticSite].contains(plan.kind) && plan.services.count == 1 && plan.services.allSatisfy(\.needed.isEmpty)
            && plan.databases.isEmpty && plan.bytes <= DropArchive.maxBytes
    }

    private func build(_ tree: any DropTree, _ plan: DropPlan, workspace: UUID?, on stage: MacStage) async {
        let variables = Dictionary(uniqueKeysWithValues: plan.services.map { ($0.id, $0.variables) })
        let run = DropRun(client: installation.client(), tree: tree, plan: plan, target: DropTarget(workspaceID: workspace), projectName: plan.name, variables: variables)
        name = plan.name
        run.start()
        while run.state == .running { try? await Task.sleep(for: .milliseconds(200)) }
        guard run.state == .done, let id = run.projectID else {
            made = run.projectID.map { HomeCreated(projectID: $0, environmentID: run.environmentID) }
            state = .failed(run.failure ?? "It could not be uploaded.")
            return
        }
        await follow(id, run.environmentID, on: stage)
    }

    private func follow(_ id: UUID, _ environment: UUID?, on stage: MacStage) async {
        made = HomeCreated(projectID: id, environmentID: environment)
        let project = ProjectModel(installation, id: id, environment: environment)
        // A first build can take minutes: it is followed for as long as the entrance is there.
        while !left {
            await project.load()
            if let item = project.services?.first {
                made?.serviceID = item.id
                let how = item.condition
                if how.serves, how.doing == nil { return await live(item, on: stage) }
                if how.is == "down" || how.lastFailed == true, how.doing == nil {
                    return state = .failed((item.failed ?? item.deployment)?.reason ?? "It stopped without a message.")
                }
            }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    private func live(_ item: CanvasService, on stage: MacStage) async {
        let domain = item.domains?.first
        let url = domain.flatMap { installation.url($0.hostname, localHostname: $0.localHostname) }
        var page: CGImage?
        if let url, await answers(url) {
            let shot = MacPageShot()
            self.shot = shot
            page = await shot.take(url)
            self.shot = nil
        }
        guard !left else { return }
        stage.page = page ?? Self.blank(name)
        stage.enter(.live)
        waiting = domain.flatMap { $0.localHostname != nil && Publishing.isFree($0.hostname) ? $0.hostname : nil }
        withAnimation(.surface) { state = .live(url) }
    }

    /// The app runs a moment before its address leads to it: "live" is said when the address answers.
    /// Whether it answers with a page.
    private func answers(_ url: URL) async -> Bool {
        let session = URLSession(configuration: .ephemeral)
        let until = Date.now.addingTimeInterval(120)
        while !left, Date.now < until {
            if let (data, response) = try? await session.data(for: URLRequest(url: url, timeoutInterval: 8)), let status = (response as? HTTPURLResponse)?.statusCode {
                let nothingYet = status == 404 && data.starts(with: Data("No service is deployed".utf8))
                if !nothingYet, ![502, 503, 504].contains(status) { return status < 400 }
            }
            try? await Task.sleep(for: .seconds(1))
        }
        return false
    }

    /// The plate of an app that answers with no page.
    private static func blank(_ name: String) -> CGImage? {
        let view = ZStack {
            Rectangle().fill(.surface2)
            Text(name).type(.display, .semibold).foregroundStyle(.fgMuted)
        }
        .frame(width: 1280, height: 800)
        .environment(\.colorScheme, NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light)
        return ImageRenderer(content: view).cgImage
    }

    #if DEBUG
    /// The states of a picture (-macSetup).
    func stage(_ what: String, on stage: MacStage) {
        name = "shop"
        let size = NSApp.windows.first { $0.frame.width > 400 }?.frame.size ?? CGSize(width: 1440, height: 900), plan = MacStagePlan(size)
        let point = CGPoint(x: plan.drop.x + 40, y: plan.drop.y - 20)
        switch what {
        case "dragging", "over":
            let point = what == "over" ? point : CGPoint(x: plan.drop.x + plan.drop.radius * 1.12, y: plan.drop.y - plan.drop.radius * 0.45)
            icon = NSWorkspace.shared.icon(for: .folder)
            from = point
            stage.carry(point, in: size)
        case "building", "live", "failed":
            stage.take(from: point)
            state = .building(since: .now.addingTimeInterval(-21))
            if what == "failed" { state = .failed("The build did not finish.") }
            if what == "live" {
                stage.page = Self.blank(name)
                stage.enter(.live)
                waiting = "shop.k7f3q.servera.run"
                state = .live(URL(string: "http://shop.localhost:4080"))
            }
        default: break
        }
    }
    #endif
}

/// The page an address answers with, as a picture: loaded out of sight, once.
@MainActor
final class MacPageShot: NSObject, WKNavigationDelegate {
    private let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        return c
    }())
    private var waiting: CheckedContinuation<Bool, Never>?

    func take(_ url: URL) async -> CGImage? {
        view.navigationDelegate = self
        view.load(URLRequest(url: url, timeoutInterval: 8))
        Task {
            try? await Task.sleep(for: .seconds(9))
            finish(false)
        }
        guard await withCheckedContinuation({ waiting = $0 }) else { return nil }
        // What the page draws after it has loaded.
        try? await Task.sleep(for: .milliseconds(500))
        let image = try? await view.takeSnapshot(configuration: nil)
        return image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private func finish(_ ok: Bool) {
        waiting?.resume(returning: ok)
        waiting = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }
}
