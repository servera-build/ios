import AppKit
import Observation
import Sparkle
import SwiftUI

/// Updates for the Mac app outside the App Store (docs/mac.md): Sparkle reads the appcast this
/// repository publishes, checks each item's EdDSA signature against the key in Info.plist, and
/// installs through its sandboxed installer service. What a person sees of it is the app's own: a word
/// in the menus and a note on the page when there is one, and a window with what is new. Nothing is
/// downloaded before someone says so. Debug builds never check.
@MainActor
@Observable
final class MacUpdater: NSObject {
    static let shared = MacUpdater()

    enum Step: Equatable {
        case checking
        /// There is one, with what is new in it.
        case offer
        /// There is none; or a newer one this macOS cannot run.
        case newest(needs: String?)
        /// How much of it is here, once it is known how large it is.
        case download(Double?)
        /// `waits`: Servera was asked to quit and is still here.
        case install(waits: Bool)
        case failed(String)
    }

    /// A version that can be had, and the notes of every one since this app's.
    struct Offer {
        let version: String
        let news: [SetRelease]
    }

    private(set) var step = Step.checking
    private(set) var offer: Offer?
    /// Said on the page, once: then it is only in the menus for a few days.
    private(set) var notice: String?

    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var answer: ((SPUUserUpdateChoice) -> Void)?
    @ObservationIgnored private var cancel: (() -> Void)?
    @ObservationIgnored private var retry: (() -> Void)?
    /// The notes in the appcast, with the build each is of.
    @ObservationIgnored private var news: [(build: String, release: SetRelease)] = []
    /// Asked for while Sparkle was still looking by itself: it looks once more, for the person.
    @ObservationIgnored private var asks = false
    @ObservationIgnored private var free: NSKeyValueObservation?
    @ObservationIgnored private var size: (whole: Double, here: Double) = (0, 0)
    @ObservationIgnored private var fresh: Task<Void, Never>?
    @ObservationIgnored private let window = MacUpdateWindow()

    nonisolated static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    func start() {
        #if DEBUG
        if let staged = UserDefaults.standard.string(forKey: "macUpdate") { return stage(staged) }
        guard UserDefaults.standard.bool(forKey: "macUpdates") else { return }
        #endif
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do { try updater.start() } catch { return NSLog("Updates are off: \(error.localizedDescription)") }
        self.updater = updater
        free = updater.observe(\.canCheckForUpdates) { [weak self] _, _ in Task { @MainActor in self?.ask() } }
        #if DEBUG
        // `-macCheckUpdates now|background` checks at launch: now as the menu does, background as the app does by itself.
        guard let mode = UserDefaults.standard.string(forKey: "macCheckUpdates") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { mode == "background" ? updater.checkForUpdatesInBackground() : self.open() }
        #endif
    }

    // MARK: What a person does

    /// The menu's: what is found already or under way shows at once.
    func open() {
        switch step {
        case .download, .install: break
        case .offer where offer != nil: seen()
        default:
            guard let updater else {
                step = .failed("Updates could not be started. Quit Servera and open it again.")
                break
            }
            step = .checking
            asks = true
            if updater.canCheckForUpdates { ask() }
        }
        window.show(self)
    }

    /// Looks for the person as soon as Sparkle is free: it is not while it looks by itself, nor for a moment
    /// after that.
    private func ask() {
        guard asks, step == .checking, let updater, updater.canCheckForUpdates else { return }
        asks = false
        updater.checkForUpdates()
    }

    func install() {
        guard let answer else { return }
        self.answer = nil
        size = (0, 0)
        step = .download(nil)
        answer(.install)
    }

    /// Not told of again, until there is a newer one.
    func skip() {
        let answer = answer
        forget()
        window.close()
        answer?(.skip)
    }

    /// The window goes. What was found stays in the menus; what is on its way is given up.
    func leave() {
        window.close()
        switch step {
        case .checking, .download:
            let cancel = cancel
            self.cancel = nil
            asks = false
            cancel?()
        default: break
        }
    }

    func restart() { retry?() }

    /// The page has said it.
    func told() { if notice != nil { seen() } }

    private func seen() {
        guard let offer else { return }
        UserDefaults.standard.set([offer.version: Date.now], forKey: Self.toldKey)
        notice = nil
    }

    // MARK: What was found

    private static let toldKey = "macUpdateTold"

    private func found(_ item: SUAppcastItem, asked: Bool, answer: @escaping (SPUUserUpdateChoice) -> Void) {
        let version = item.displayVersionString
        #if DEBUG
        NSLog("macUpdates: found \(version), asked \(asked)")
        #endif
        // Of a newer one that this macOS cannot run, nothing is promised.
        offer = Offer(version: version, news: news.filter { Self.order($0.build, item.versionString) != .orderedDescending }.map(\.release))
        self.answer = answer
        cancel = nil
        step = .offer
        keepFresh()
        if asked || window.isOpen {
            asks = false
            seen()
            return window.show(self)
        }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "macTellAgain") { notice = version }
        #endif
        let last = (UserDefaults.standard.dictionary(forKey: Self.toldKey) as? [String: Date])?[version]
        if last.map({ $0.timeIntervalSinceNow < -3 * 86400 }) ?? true { notice = version }
    }

    /// Sparkle looks no further while an answer is due: a newer one would never be found.
    private func keepFresh() {
        fresh?.cancel()
        fresh = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .seconds(6 * 3600))
                guard !Task.isCancelled, let self, answer != nil else { return }
            } while self?.window.isOpen == true
            guard let self else { return }
            let answer = answer
            forget()
            answer?(.dismiss)
            look()
        }
    }

    private static func order(_ one: String, _ other: String) -> ComparisonResult { SUStandardVersionComparator.default.compareVersion(one, toVersion: other) }

    /// Once Sparkle is done with the last one.
    private func look() {
        Task { [weak self] in
            for _ in 0..<10 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, let updater, offer == nil else { return }
                if updater.canCheckForUpdates { return updater.checkForUpdatesInBackground() }
            }
        }
    }

    private func forget() {
        (offer, answer, cancel, retry, notice) = (nil, nil, nil, nil, nil)
        size = (0, 0)
        fresh?.cancel()
    }

    private func over(_ last: Step) {
        forget()
        step = last
    }

    #if DEBUG
    /// `-macUpdate offer|checking|newest|old|download,42|install|waits|failed` shows the window in one state.
    private func stage(_ name: String) {
        let parts = name.split(separator: ",").map(String.init)
        let notes = """
        - **Remove takes everything with it.** Published, this Mac closes its addresses first and deletes what it made at Cloudflare.
        - **Apps stay in their box.** They no longer reach the programs on this Mac or your home network, unless you let them in Settings.
        - **Updates look like this now.** What is new, in one window.
        - The size of the disk can be changed after setup.
        - Setting up goes from the last step straight into the app.
        """
        offer = Offer(version: "1.8", news: [SetRelease(version: "1.8", notes: notes, publishedAt: .now, url: "")])
        step = switch parts.first {
        case "checking": .checking
        case "newest": .newest(needs: nil)
        case "old": .newest(needs: "Servera 2.0 needs macOS 28.")
        case "download": .download(parts.count > 1 ? (Double(parts[1]) ?? 0) / 100 : nil)
        case "install": .install(waits: false)
        case "waits": .install(waits: true)
        case "failed": .failed("The update is improperly signed and could not be validated. Please try again later or contact the app developer.")
        default: .offer
        }
        if parts.first == "notice" { notice = "1.8" } else { window.show(self) }
    }
    #endif
}

extension MacUpdater: SPUUpdaterDelegate {
    #if DEBUG
    /// `-macFeed <url>`: another appcast, for a trial of the whole way.
    func feedURLString(for updater: SPUUpdater) -> String? { UserDefaults.standard.string(forKey: "macFeed") }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        NSLog("macUpdates: check \(updateCheck.rawValue) ended, \(error.map { "\($0)" } ?? "well")")
    }
    #endif


    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        let here = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        news = appcast.items
            .filter { Self.order($0.versionString, here) == .orderedDescending }
            .map { ($0.versionString, SetRelease(version: $0.displayVersionString, notes: $0.itemDescription ?? "", publishedAt: $0.date ?? .now, url: "")) }
    }
}

/// Sparkle's side of the window.
extension MacUpdater: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { cancel = cancellation }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        found(appcastItem, asked: state.userInitiated, answer: reply)
    }

    // The notes are in the appcast.
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let info = (error as NSError).userInfo
        var needs: String?
        if let reason = info[SPUNoUpdateFoundReasonKey] as? NSNumber, reason.intValue == Int(SPUNoUpdateFoundReason.systemIsTooOld.rawValue),
           let item = info[SPULatestAppcastItemFoundKey] as? SUAppcastItem, let system = item.minimumSystemVersion {
            needs = "Servera \(item.displayVersionString) needs macOS \(system)."
        }
        over(.newest(needs: needs))
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        // What to do about it is in the second sentence: moving the app to Applications, say.
        over(.failed([error.localizedDescription, (error as NSError).localizedRecoverySuggestion].compactMap { $0 }.joined(separator: " ")))
        acknowledgement()
        // It was asked for, and its window may have been closed since.
        window.show(self)
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancel = cancellation
        step = .download(nil)
    }

    /// What was on its way when it was given up still arrives.
    private var downloads: Bool { if case .download = step { true } else { false } }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) { if downloads { size = (Double(expectedContentLength), 0) } }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard downloads else { return }
        size.here += Double(length)
        if size.whole > 0 { step = .download(min(1, size.here / size.whole)) }
    }

    func showDownloadDidStartExtractingUpdate() {
        cancel = nil
        step = .install(waits: false)
    }

    func showExtractionReceivedProgress(_ progress: Double) {}

    /// It was asked for: nothing is asked again, once the mark has had its moment.
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        step = .install(waits: false)
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            reply(.install)
        }
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        step = .install(waits: false)
        guard !applicationTerminated else { return }
        retry = retryTerminatingApplication
        // Someone kept it open, over changes that are not applied yet.
        Task {
            try? await Task.sleep(for: .seconds(4))
            if case .install = step { step = .install(waits: true) }
        }
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }

    func showUpdateInFocus() { window.show(self) }

    func dismissUpdateInstallation() {
        switch step {
        // The last word stays until it is read.
        case .newest, .failed: break
        case .download, .install:
            // Given up, here or at macOS's question for a password: it is still there to be had.
            forget()
            step = .checking
            window.close()
            look()
        default:
            forget()
            step = .checking
            window.close()
        }
    }
}
