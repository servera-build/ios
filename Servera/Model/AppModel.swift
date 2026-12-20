import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#else
import AppKit
import IOKit
#endif
import WidgetKit

/// An installation this iPhone is paired with. Its token is in the Keychain, not here.
struct Installation: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var server: URL
    var deviceID: UUID
    var userName: String
    var userEmail: String
    var version: String

    /// How the installation is named in the app: its host.
    var title: String { server.host() ?? server.absoluteString }

    func client() -> APIClient { APIClient(server: server, token: Keychain.token(for: id)) }
}

/// The installations this iPhone is paired with, and which one shows.
@MainActor
@Observable
final class AppModel {
    private(set) var installations: [Installation] = []
    var currentID: UUID?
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
        installations.forEach { Keychain.share($0.id) }
        shareDirectory()
    }

    var current: Installation? { installations.first { $0.id == currentID } }

    /// Where the app is to go: set by a notification or a link, taken step by step by the screens
    /// on the way (the installation opens the project, the project the service).
    var destination: Destination?

    /// Opens a place: switches to its installation, when this device is paired with it, and leaves
    /// the rest for the screens to follow.
    func open(_ destination: Destination) {
        guard installations.contains(where: { $0.id == destination.installationID }) else { return }
        select(destination.installationID)
        self.destination = destination
    }

    func select(_ id: UUID) {
        currentID = id
        UserDefaults.standard.set(id.uuidString, forKey: Self.currentKey)
        shareDirectory()
    }

    /// Pairs with the installation a QR code names: the code becomes this iPhone's device token.
    func pair(_ link: PairingLink) async throws {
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
                                        userName: me.user.name, userEmail: me.user.email, version: paired.version)
        installations.removeAll { $0.id == installation.id }
        installations.append(installation)
        save()
        select(installation.id)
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
        Keychain.delete(for: id)
        // Its notifications stop: the installation dropped the grant when it revoked the phone.
        Task { await push.dropGrant(id) }
        installations.removeAll { $0.id == id }
        if currentID == id { currentID = installations.first?.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(installations.filter { !$0.isDemo }) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
        shareDirectory()
    }

    /// Tells the widgets which installations there are and which one shows, then has them look again.
    private func shareDirectory() {
        // The demo goes too: the widget shows it as it is, all running.
        Keychain.saveDirectory(.init(installations: installations.map { .init(id: $0.id, server: $0.server) }, current: currentID))
        WidgetCenter.shared.reloadAllTimelines()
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
