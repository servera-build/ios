import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#else
import AppKit
import IOKit
#endif
import WidgetKit

extension URL {
    /// The address as one reads it: its host, and its port where it has one of its own.
    var place: String { "\(host() ?? absoluteString)\(port.map { ":\($0)" } ?? "")" }
}

/// An installation this iPhone is paired with. Its token is in the Keychain, not here.
struct Installation: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var server: URL
    var deviceID: UUID
    var userName: String
    var userEmail: String
    var version: String
    /// Set for the installation this Mac runs itself (ADR 0099); optional, as every field added
    /// later must be: a list saved without it still reads.
    var local: Local?

    struct Local: Codable, Equatable, Sendable {
        /// The address it was given when it was made.
        var publicURL: URL
        /// The port on this Mac's loopback its apps are at, by their names under .localhost.
        var appsPort: Int
    }

    /// How the installation is named in the app: its host.
    var title: String { local != nil ? "This Mac" : server.host() ?? server.absoluteString }

    /// Where its dashboard opens in a browser: once this Mac's own is published, where it does for everybody.
    var dashboardURL: URL { publishedURL ?? ownDashboardURL }

    /// This Mac's own has a name under .localhost, at the apps' port: its links to the apps work from there.
    var ownDashboardURL: URL {
        guard let local, let host = local.publicURL.host() else { return server }
        return URL(string: "http://\(host).localhost:\(local.appsPort)") ?? server
    }

    /// What is copied for a domain: its name, or where it opens while only this Mac knows it.
    func address(_ hostname: String, localHostname: String?) -> String {
        localHostname == nil ? hostname : url(hostname, localHostname: localHostname)?.absoluteString ?? hostname
    }

    /// Where a domain opens: on this Mac's own installation, while it is private, under .localhost.
    func url(_ hostname: String, localHostname: String?) -> URL? {
        if let local, let localHostname { return URL(string: "http://\(localHostname):\(local.appsPort)") }
        return URL(string: "\(hostname.hasSuffix(".localhost") ? "http" : "https")://\(hostname)")
    }

    func client() -> APIClient {
        #if DEBUG
        if id == Self.debugID { return APIClient(server: server, token: UserDefaults.standard.string(forKey: "token") ?? "demo") }
        #endif
        return APIClient(server: server, token: Keychain.token(for: id))
    }

    #if DEBUG
    /// `-server http://127.0.0.1:8080 -token srv_…`: an installation for this launch only, with an API
    /// token and without pairing.
    static let debugID = UUID(uuidString: "00000000-0000-4000-8000-0000000000db")!
    static var debug: Installation? {
        UserDefaults.standard.string(forKey: "server").flatMap(URL.init(string:)).map {
            Installation(id: debugID, server: $0, deviceID: debugID, userName: "", userEmail: "", version: "")
        }
    }
    #endif
}

extension Installation {
    var isDebug: Bool {
        #if DEBUG
        id == Self.debugID
        #else
        false
        #endif
    }
}

/// The installations this iPhone is paired with, and which one shows.
@MainActor
@Observable
final class AppModel {
    private(set) var installations: [Installation] = [] { didSet { if installations != oldValue { withMutation(keyPath: \.installations) {} } } }
    var currentID: UUID? { didSet { if currentID != oldValue { withMutation(keyPath: \.currentID) {} } } }
    /// Notifications on this phone, per installation.
    let push = PushRegistry()

    #if DEBUG && os(macOS)
    /// A development build launched with `-macStore <name>` keeps its own list of installations, so
    /// checks run beside other development builds without signing them in or out.
    private static let storeSuffix = UserDefaults.standard.string(forKey: "macStore").map { "-\($0)" } ?? ""
    #else
    private static let storeSuffix = ""
    #endif
    private static let storeKey = "installations" + storeSuffix
    private static let currentKey = "currentInstallation" + storeSuffix

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.storeKey),
           let saved = try? JSONDecoder().decode([Installation].self, from: data) {
            // One whose token is gone (a restored backup on another phone) is paired no more.
            installations = saved.filter { Keychain.token(for: $0.id) != nil }
        }
        currentID = UserDefaults.standard.string(forKey: Self.currentKey).flatMap(UUID.init(uuidString:)) ?? installations.first?.id
        if current == nil { currentID = installations.first?.id }
        #if DEBUG
        if let debug = Installation.debug { installations.append(debug); currentID = debug.id }
        #endif
        installations.forEach { Keychain.share($0.id) }
        shareDirectory()
    }

    var current: Installation? { installations.first { $0.id == currentID } }

    /// A place a window is to go to: set by a notification, a link or a widget, and taken by the
    /// window that goes there.
    struct Errand: Equatable {
        let installation: UUID
        let place: Place
        /// With the list of what needs someone open over it.
        var showsState = false
    }
    var errand: Errand? { didSet { if errand != oldValue { withMutation(keyPath: \.errand) {} } } }

    /// Opens a place: switches to its installation, when this device is paired with it.
    func open(_ place: Place, on installation: UUID, showsState: Bool = false) {
        guard installations.contains(where: { $0.id == installation }) else { return }
        select(installation)
        errand = Errand(installation: installation, place: place, showsState: showsState)
    }

    func open(_ destination: Destination) { open(Place(destination), on: destination.installationID, showsState: destination.showsState) }

    func select(_ id: UUID) {
        currentID = id
        UserDefaults.standard.set(id.uuidString, forKey: Self.currentKey)
        shareDirectory()
    }

    /// Pairs with the installation a QR code names: the code becomes this iPhone's device token.
    /// `appsPort`: the installation is this Mac's own, and its apps are at that port.
    func pair(_ link: PairingLink, appsPort: Int? = nil, select: Bool = true) async throws {
        #if os(iOS)
        let name = UIDevice.current.name
        #else
        let name = Host.current().localizedName ?? "Mac"
        #endif
        let request = PairRequest(code: link.code, name: name, model: Self.modelName())
        let paired: PairResponse = try await APIClient(server: link.server, token: nil).post("/devices/pair", body: request)
        // The id the installation gives must be the one its QR code showed.
        guard paired.installationId == link.installationID else { throw APIError(status: 0, message: "The server is not the installation the code came from.") }
        try Keychain.save(paired.token, for: paired.installationId)
        let me: Me = try await APIClient(server: link.server, token: paired.token).get("/me")
        let installation = Installation(id: paired.installationId, server: link.server, deviceID: paired.deviceId,
                                        userName: me.user.name, userEmail: me.user.email, version: paired.version,
                                        local: appsPort.map { .init(publicURL: link.publicURL ?? link.server, appsPort: $0) })
        // Signed in to again after it was published: it is not said to be closed.
        if installation.local != nil, let door = me.door {
            if door == "none", installation.publishedURL != nil { installation.closingSince = .now }
            installation.publishedURL = door == "none" ? nil : link.publicURL
        }
        installations.removeAll { $0.id == installation.id }
        installations.append(installation)
        save()
        if select || current == nil { self.select(installation.id) }
    }

    /// This Mac's own installation answers at other ports than before.
    func moveLocal(_ id: UUID, server: URL, appsPort: Int) {
        guard let i = installations.firstIndex(where: { $0.id == id }), installations[i].local != nil,
              installations[i].server != server || installations[i].local?.appsPort != appsPort else { return }
        installations[i].server = server
        installations[i].local?.appsPort = appsPort
        save()
    }

    /// The installation this Mac made runs on another server now (ADR 0115): this app goes on at its address
    /// there, and it is one like any other. One save, so that it is never half of both. The token stays.
    func leaveHome(_ id: UUID, for server: URL) {
        guard let i = installations.firstIndex(where: { $0.id == id }), installations[i].local != nil else { return }
        // Whether it is published is no longer this Mac's to remember.
        Installation.forgetOpen()
        DataDesk.drop(id)
        installations[i].server = server
        installations[i].local = nil
        save()
    }

    /// An installation answers at another address now: this device goes on there.
    func follow(_ id: UUID, to server: URL) {
        guard let i = installations.firstIndex(where: { $0.id == id }), installations[i].server != server else { return }
        installations[i].server = server
        save()
    }

    /// Opens the demo (Demo.swift): an installation that answers from the app itself. It is not
    /// kept: the next launch starts where the app was before it.
    func startDemo() {
        if !installations.contains(where: \.isDemo) { installations.append(Demo.installation) }
        select(Demo.installationID)
    }

    /// Unpairs from an installation: its device token is revoked there, then forgotten here.
    func unpair(_ installation: Installation) async {
        if installation.isDemo {
            forget(installation.id)
            return
        }
        await push.dropGrant(installation.id)
        try? await installation.client().delete("/account/devices/\(installation.deviceID.uuidString)")
        forget(installation.id)
    }

    /// Forgets an installation whose token stopped working (unpaired from its dashboard).
    func forget(_ id: UUID) {
        if installations.contains(where: { $0.id == id && $0.local != nil }) { Installation.forgetOpen(except: id) }
        Keychain.delete(for: id)
        DataDesk.drop(id)
        // Its notifications stop: the installation dropped the grant when it revoked the phone.
        Task { await push.dropGrant(id) }
        #if os(iOS)
        WindowPlaces.shared.forget(id)
        #endif
        installations.removeAll { $0.id == id }
        if currentID == id { currentID = installations.first?.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(installations.filter { !$0.isDemo && !$0.isDebug }) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
        shareDirectory()
    }

    /// Tells the widgets which installations there are and which one shows, then has them look again.
    private func shareDirectory() {
        // The Mac has no widgets, and a check run with a list of its own leaves the widgets' list alone.
        #if os(iOS)
        guard Self.storeSuffix.isEmpty else { return }
        // The demo goes too: the widget shows it as it is, all fine.
        Keychain.saveDirectory(.init(installations: installations.map { .init(id: $0.id, server: $0.server) }, current: currentID))
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// The hardware model, as "iPhone17,1", which the installation lists by its product name; the
    /// simulator says so. A Mac with Apple silicon names itself, as "Mac Studio (2025)"; another
    /// Mac sends its identifier, as "MacBookPro16,1".
    private static func modelName() -> String {
        #if os(macOS)
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        defer { if product != 0 { IOObjectRelease(product) } }
        if product != 0,
           let value = IORegistryEntryCreateCFProperty(product, "product-name" as CFString, kCFAllocatorDefault, 0)?
               .takeRetainedValue() as? Data,
           case let name = String(decoding: value.prefix { $0 != 0 }, as: UTF8.self), !name.isEmpty {
            return name
        }
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(decoding: model.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        #else
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return "\(simulated) (Simulator)" }
        return machine
        #endif
    }
}
