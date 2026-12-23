import AppKit
import Observation
import SwiftUI

/// The steps of making this Mac a server (ADR 0099).
enum MacSetupStep: Int, CaseIterable, Comparable {
    case download, start, install, account

    var title: String {
        switch self {
        case .download: "Download Linux"
        case .start: "Start Linux"
        case .install: "Install Servera"
        case .account: "Create your account"
        }
    }

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    @MainActor static func current(_ home: MacHome) -> Self {
        guard let status = home.status, home.exists else { return .download }
        if status.installed { return .account }
        return switch status.step {
        case .start: .start
        case .install: .install
        case .ready: .account
        case .download, nil: .download
        }
    }
}

/// A window's way in: from the first light, through setting this Mac up, to the first folder, over the
/// window's own page until that takes over. What really happens comes from MacHome; this gives each step
/// the moment it needs to be seen.
@MainActor
@Observable
final class MacFirstRun {
    enum Page: Equatable { case choose, signIn, code, recovery, lockedOut, account, accountOnThisMac, waiting, taken, approve, settingUp, stopped, removing }

    let stage = MacStage()
    /// Setting up is in view (`watch`), and stays the page under the mark until the entrance is gone.
    var watching: Bool { following != nil || landed }
    /// It is done: from here on only `land` moves the picture.
    private(set) var landed = false
    /// The entrance is over the window, and the window's own page is under it.
    private(set) var shows = false
    private(set) var through = false
    /// The step in view: it follows the real one, each for as long as its picture takes.
    private(set) var step: MacSetupStep = .download
    private(set) var began = Date()
    private(set) var part: Double?
    /// The mark is whole: where it stands.
    enum MarkPlace { case peak, bar }
    private(set) var mark: MarkPlace?
    private(set) var drop: MacFirstDrop?
    /// What this Mac's Servera is called: the free name it was given, which opens once it is published,
    /// or else where it is on this Mac.
    private(set) var address: (name: String, waits: Bool)?
    #if DEBUG
    /// The page a picture is taken of, and what it says (-macSetup).
    private(set) var staged: (page: Page, reason: String)?
    @ObservationIgnored private var there: Installation?
    #endif

    /// The words came once with the first light: after that they do not wait for it.
    @ObservationIgnored var greeted = false
    /// The window's own way about, once its page is there.
    private(set) var route: Route?
    /// A folder that needs an answer first: the projects page takes it from here.
    private(set) var handed: URL?
    /// A folder that drops itself (-macSetupDrop).
    private(set) var fixture: URL?
    private var workspace: UUID?

    @ObservationIgnored private var shownAt = 0.0
    private var following: Task<Void, Never>?
    @ObservationIgnored private var landing: Task<Void, Never>?

    /// The installation in view changed: in, or back out.
    func follow(_ installation: Installation?) {
        #if DEBUG
        if stagedRun(installation) { return }
        #endif
        guard let installation else {
            guard !shows || landed else { return }
            landing?.cancel()
            drop?.cancel()
            // The picture starts over too, without the plate or the mark of the last time.
            if landed { stage.enter(.gone) }
            (shows, through, mark, drop, route, greeted, landed) = (true, false, nil, nil, nil, false, false)
            return
        }
        // Another one came into view: the first folder's page belongs to this Mac's.
        if shows, through, let drop, drop.installation.id != installation.id { return leave() }
        guard shows, !through else {
            through = true
            return
        }
        if watching, installation.local != nil { return }  // `land` goes on from here
        open()
    }

    /// Through to the page: the hollow opens over everything.
    private func open() {
        unwatch()
        stage.enter(.gone)
        landing?.cancel()
        landing = Task {
            guard await rest(stage.reduced ? 0.25 : 0.5) else { return }
            through = true
            withAnimation(.panel) { shows = false }
        }
    }

    /// False when what waits was called off meanwhile.
    private func rest(_ seconds: Double) async -> Bool { (try? await Task.sleep(for: .seconds(seconds))) != nil }

    // MARK: Setting up

    /// Follows the helper's steps for as long as they are in view.
    func watch(_ home: MacHome, done: @escaping (Installation) -> Void) {
        guard !watching else { return }
        let first = MacSetupStep.current(home)
        step = first
        began = home.status?.stepBegan ?? .now
        stage.enter(.setup)
        shownAt = CACurrentMediaTime()
        if first > .download { stage.begin(first) }
        following = Task {
            while !Task.isCancelled {
                advance(home)
                if let installation = home.paired, step == .account, CACurrentMediaTime() - shownAt > 1.5 {
                    return end(installation, done)
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    /// Said before anything else changes: between the last step and the mark there is no other page.
    func end(_ installation: Installation, _ done: (Installation) -> Void) {
        landed = true
        following = nil
        done(installation)
    }

    func unwatch() {
        following?.cancel()
        following = nil
    }

    private func advance(_ home: MacHome) {
        let real = home.paired != nil ? .account : MacSetupStep.current(home)
        if step == .download {
            part = real > .download ? 1 : home.status?.step == .download ? home.status?.progress : nil
            stage.downloaded(part ?? 0)
        }
        guard real > step, CACurrentMediaTime() - shownAt > 1.9, let next = MacSetupStep(rawValue: step.rawValue + 1) else { return }
        go(to: next, began: real == next ? home.status?.stepBegan : nil)
    }

    private func go(to next: MacSetupStep, began: Date? = nil) {
        self.began = began ?? .now
        withAnimation(.surface) { step = next }
        AccessibilityNotification.Announcement(next.title).post()
        shownAt = CACurrentMediaTime()
        stage.begin(next)
    }

    func stopped(_ home: MacHome) {
        unwatch()
        step = .current(home)
        part = home.status?.progress
        stage.downloaded(part ?? 0)
        stage.stop(at: step)
        AccessibilityNotification.Announcement("Setting up stopped").post()
    }

    // MARK: Landing

    /// This Mac is a server: the mark is whole, says so, and steps to its place in the bar while the
    /// window's page comes up under it. The empty mould stays for the first folder.
    func land(_ installation: Installation) {
        address = Self.address(of: installation)
        stage.enter(.ready)
        AccessibilityNotification.Announcement("This Mac is a server.").post()
        let slow = stage.reduced ? 0.0 : 1.0
        landing = Task {
            guard await rest(1.0 * slow) else { return }
            withAnimation(.linear(duration: 0.08)) { mark = .peak }
            guard await rest(0.2) else { return }
            stage.takenOver()
            guard await rest(3.6) else { return }
            drop = MacFirstDrop(installation)
            stage.enter(.drop)
            withAnimation(slow > 0 ? .timingCurve(0.65, 0, 0.35, 1, duration: 0.9) : nil) { mark = .bar }
            guard await rest(0.95 * slow + 0.25 * (1 - slow)) else { return }
            through = true
            guard await rest(0.4) else { return }
            withAnimation(.surface) { mark = nil }
        }
    }

    static func address(of installation: Installation) -> (name: String, waits: Bool) {
        if installation.publishedURL == nil, let name = installation.local?.publicURL.host(), Publishing.isFree(name) { return (name, true) }
        return (installation.dashboardURL.place, false)
    }

    /// The window's page is there, under the entrance.
    func under(_ route: Route, workspace: UUID?) { (self.route, self.workspace) = (route, workspace) }

    func take(_ url: URL, at point: CGPoint) {
        guard let drop else { return }
        drop.take(url, at: point, workspace: workspace, on: stage) { [weak self] url in
            guard let self, self.drop === drop else { return }
            handed = url
            leave()
        }
    }

    /// Where it is opened to everyone.
    func publish() {
        route?.open(settings: .domains)
        leave()
    }

    func somethingElse() {
        route?.show(.newProject)
        leave()
    }

    /// The person went on: the entrance dissolves, and the page they chose is there.
    func leave() {
        guard shows else { return }
        landing?.cancel()
        withAnimation(.panel) { shows = false }
        drop?.cancel()
        mark = nil
    }
}

/// What decides the page: where this Mac stands (MacHome).
@MainActor
protocol MacStanding {
    var isRemoving: Bool { get }
    var needsApproval: Bool { get }
    var elsewhere: String? { get }
    var settingUp: Bool { get }
    var stopped: Bool { get }
    var dismissed: Bool { get }
    /// It is whole on this Mac.
    var made: Bool { get }
    var running: Bool { get }
    var needsOwner: Bool? { get }
    /// This app is signed in to it.
    var connected: Bool { get }
}

extension MacFirstRun.Page {
    /// The page over this Mac's own state. `asked`: the person chose Use This Mac.
    @MainActor static func of(_ home: some MacStanding, asked: Bool, watched: Bool) -> Self {
        if home.isRemoving { return .removing }
        if home.needsApproval { return .approve }
        if asked, home.elsewhere != nil { return .taken }
        if home.settingUp, !home.dismissed { return .settingUp }
        // Done, a moment before the mark is whole: the picture ends first, and lets the person in.
        if home.connected, watched { return .settingUp }
        if home.stopped, !home.dismissed { return .stopped }
        // Made but not connected: the app was closed before the account, or signed out.
        if home.made, !home.connected {
            guard asked || (home.needsOwner == true && !home.dismissed) else { return .choose }
            guard home.running, let needsOwner = home.needsOwner else { return .waiting }
            return needsOwner ? .account : .accountOnThisMac
        }
        return asked && !home.connected ? .account : .choose
    }
}

#if DEBUG
/// `-macSetup "step,percent"`: the entrance in any state, without the helper, for pictures and films
/// (docs/design.md, "Launch arguments"). `play` walks from the welcome to the first folder by itself.
extension MacFirstRun {
    static let asked: [String] = (UserDefaults.standard.string(forKey: "macSetup") ?? "").split(separator: ",").map(String.init)

    /// `reduced` after a state, or alone with nothing held: as with Reduce Motion.
    static let reduced = asked.contains("reduced")

    private func stagedRun(_ installation: Installation?) -> Bool {
        guard let what = Self.asked.first, what != "reduced" else { return false }
        there = installation
        let over = ["drop", "dragging", "over", "building", "live", "failed"].contains(what)
        guard !shows, !over || installation != nil else { return true }
        shows = true
        let number = Self.asked.dropFirst().first.flatMap(Double.init)
        stage.frozen = what != "play" && !Self.asked.contains("moving") && !Self.reduced
        func words(_ page: Page, _ scene: MacStage.Scene = .form, _ reason: String = "") {
            staged = (page, reason)
            stage.enter(scene)
        }
        func making(_ at: MacSetupStep, _ seconds: Double = 0) {
            words(.settingUp, .setup)
            step = at
            began = Date.now.addingTimeInterval(-seconds)
            if at > .download { for s in MacSetupStep.allCases where s > .download && s <= at { stage.begin(s) } }
        }
        address = ("k7f3q.servera.run", true)
        switch what {
        case "account": words(.account)
        case "signin": words(.signIn)
        case "signin-here": words(.accountOnThisMac)
        case "code": words(.code)
        case "locked": words(.lockedOut)
        case "recovery": words(.recovery)
        case "allow": words(.approve)
        case "starting": words(.waiting)
        case "off": words(.waiting, .form, "Linux did not start: the disk is full.")
        case "removing": words(.removing)
        case "taken": words(.taken, .form, "servera.example.com")
        case "download":
            making(.download)
            part = (number ?? 42) / 100
            stage.downloaded(part ?? 0)
        case "start": making(.start, number ?? 12)
        case "install": making(.install, number ?? 37)
        case "owner": making(.account)
        case "stopped", "stopped-install":
            making(what == "stopped" ? .download : .install)
            part = 0.64
            stage.downloaded(0.64)
            staged = (.stopped, what == "stopped" ? "The connection was lost at 64%." : "Servera did not start in time.")
            stage.stop(at: step)
        case "ready":
            words(.settingUp, .ready)
            mark = .peak
            stage.takenOver()
        case "drop", "dragging", "over", "building", "live", "failed":
            guard let installation else { return true }
            staged = (.choose, "")
            through = true
            stage.enter(.drop)
            drop = MacFirstDrop(installation)
            drop?.stage(what, on: stage)
            if what == "drop", let kind = UserDefaults.standard.string(forKey: "macSetupDrop") {
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    guard let made = try? MacDropFixtures.write(kind) else { return }
                    // What a test makes on an installation has a name of its own.
                    let folder = made.deletingLastPathComponent().appending(path: "try-entrance")
                    try? FileManager.default.removeItem(at: folder)
                    try? FileManager.default.moveItem(at: made, to: folder)
                    fixture = folder
                }
            }
        case "play":
            landing = Task {
                // Time to begin a film before the first light.
                try? await Task.sleep(for: .seconds(number ?? 0))
                words(.choose, .welcome)
                await play()
            }
        default: words(.choose, .welcome)
        }
        return true
    }

    private func play() async {
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        await pause(4)
        staged = (.account, "")
        stage.enter(.form)
        await pause(3)
        staged = (.approve, "")
        await pause(2.5)
        staged = (.settingUp, "")
        step = .download
        stage.enter(.setup)
        await pause(1.8)
        for i in 1...7 {
            part = Double(i) / 7
            stage.downloaded(part!)
            await pause(0.9)
        }
        for next in [MacSetupStep.start, .install, .account] {
            go(to: next)
            await pause(next == .install ? 5 : 2.6)
        }
        if let there { land(there) }
    }
}
#endif
