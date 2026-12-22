import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import UserNotifications

/// What an installation sends this phone (GET /devices/current/notifications).
struct PhoneNotifications: Decodable, Sendable, Equatable {
    struct Event: Decodable, Sendable, Equatable, Identifiable {
        let type: String
        let group: String
        let label: String
        let severity: String
        let description: String
        var id: String { type }
    }

    let enabled: Bool
    let events: [String]
    let projects: [UUID]?
    let catalog: [Event]
    let admin: Bool
}

private struct PhoneNotificationsRequest: Encodable, Sendable {
    let relayUrl: String
    let grant: String
    let publicKey: String
    let events: [String]?
    /// This app can answer an agent's question (ADR 0108).
    var answers: Bool? = true
}

/// Notifications on this phone (ADR 0077): the token Apple gives the app, a grant from the relay
/// for each installation, and a key each installation seals its notifications to. Turning them on
/// asks iOS for permission, Apple for a token, the relay for a grant, and hands the installation
/// the grant and the public key.
@MainActor
@Observable
final class PushRegistry {
    enum Failure: LocalizedError, Equatable {
        case noRelay, denied, noToken(String)

        var errorDescription: String? {
            switch self {
            case .noRelay: "This build of the app has no notification relay."
            #if os(macOS)
            case .denied: "Notifications are off for Servera in System Settings."
            #else
            case .denied: "Notifications are off for Servera in iOS Settings."
            #endif
            case .noToken(let reason): "Apple did not give this device a notification token: \(reason)"
            }
        }
    }

    private(set) var token: String?
    private var waiting: [CheckedContinuation<String, Error>] = []
    private static let tokenKey = "apnsToken"

    /// The relay the app was built with; a development build can be pointed at another one.
    var relay: URL? {
        #if DEBUG
        if let text = UserDefaults.standard.string(forKey: "pushRelay"), let url = URL(string: text) { return url }
        #endif
        guard let text = Bundle.main.object(forInfoDictionaryKey: "ServeraPushRelay") as? String,
              !text.isEmpty, !text.hasPrefix("$("), let url = URL(string: text) else { return nil }
        return url
    }

    /// Apple's two worlds: a development build gets sandbox tokens, TestFlight and the App Store
    /// production ones.
    var environment: String {
        #if os(macOS)
        // The Mac app is signed with Developer ID in every configuration, and Developer ID's
        // profile holds the production environment only.
        "production"
        #elseif DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    /// Which app the relay sends to: Apple delivers a token only under its own app's topic.
    private var app: String {
        #if os(macOS)
        "mac"
        #else
        "ios"
        #endif
    }

    /// Whether this phone has notifications on for the installation (it holds a grant for it).
    func isOn(_ installation: UUID) -> Bool { PushBox.grant(for: installation) != nil }

    // MARK: Apple's token

    func tokenArrived(_ data: Data, installations: [UUID]) {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        let previous = UserDefaults.standard.string(forKey: Self.tokenKey)
        token = hex
        UserDefaults.standard.set(hex, forKey: Self.tokenKey)
        for w in waiting { w.resume(returning: hex) }
        waiting = []
        // Apple can change the token (a restore, a reinstall): every grant follows it.
        if let previous, previous != hex {
            Task { await self.moveGrants(to: hex, installations: installations) }
        }
    }

    func tokenFailed(_ error: Error) {
        for w in waiting { w.resume(throwing: Failure.noToken(error.localizedDescription)) }
        waiting = []
    }

    private func appleToken() async throws -> String {
        if let token { return token }
        UIApplication.shared.registerForRemoteNotifications()
        return try await withCheckedThrowingContinuation { c in
            waiting.append(c)
            Task {
                try? await Task.sleep(for: .seconds(20))
                guard self.token == nil else { return }
                let late = self.waiting
                self.waiting = []
                for w in late { w.resume(throwing: Failure.noToken("it did not answer in time")) }
            }
        }
    }

    // MARK: On and off

    /// Turns notifications on for the installation, or brings them up to date; returns what it
    /// now sends this phone.
    func turnOn(_ installation: Installation, events: [String]? = nil) async throws -> PhoneNotifications {
        guard let relay else { throw Failure.noRelay }
        // Once turned off in Settings, the system no longer asks: it refuses, on the Mac with an
        // error rather than a no. Either way it is the person's switch in Settings.
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        guard granted else { throw Failure.denied }
        #if os(macOS)
        LiveNotifier.setQuiet(false, for: installation.id)
        #endif
        let apple = try await appleToken()

        var grant = PushBox.grant(for: installation.id)
        if let current = grant {
            // Still the relay's? A grant the relay forgot is replaced.
            let status = try await relayCall(relay, "PUT", grant: current, body: ["apnsToken": apple, "environment": environment, "app": app])
            if status == 410 { grant = nil }
        }
        if grant == nil {
            let made = try await createGrant(relay, token: apple)
            try PushBox.saveGrant(made, for: installation.id)
            grant = made
        }
        let publicKey = try PushBox.key(for: installation.id)?.publicKey.rawRepresentation ?? PushBox.makeKey(for: installation.id)
        let body = PhoneNotificationsRequest(relayUrl: relay.absoluteString, grant: grant!, publicKey: publicKey.base64EncodedString(), events: events)
        return try await tell(installation, body)
    }

    /// Changes which events the installation sends, with the grant and key the phone already has.
    func update(_ installation: Installation, events: [String]) async throws -> PhoneNotifications {
        guard let relay, let grant = PushBox.grant(for: installation.id), let key = PushBox.key(for: installation.id) else {
            return try await turnOn(installation, events: events)
        }
        let body = PhoneNotificationsRequest(relayUrl: relay.absoluteString, grant: grant,
                                             publicKey: key.publicKey.rawRepresentation.base64EncodedString(), events: events)
        return try await tell(installation, body)
    }

    /// The installations that know that this app answers questions: the others send one with the words
    /// "Answer it in the dashboard."
    private static let answersKey = "push.answers"
    private var knowing: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.answersKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.answersKey) }
    }

    private func tell(_ installation: Installation, _ body: PhoneNotificationsRequest) async throws -> PhoneNotifications {
        var body = body
        do {
            let now: PhoneNotifications = try await installation.client().call("PUT", "/devices/current/notifications", body: body)
            knowing.insert(installation.id.uuidString)
            return now
        } catch let error as APIError where Self.isFromBefore(error) {
            body.answers = nil
            return try await installation.client().call("PUT", "/devices/current/notifications", body: body)
        }
    }

    /// An installation from before agents asked refuses a field it does not know.
    nonisolated static func isFromBefore(_ error: APIError) -> Bool {
        [400, 422].contains(error.status) && error.message?.contains("unknown field \"answers\"") == true
    }

    /// Notifications that were turned on before this app could answer: the installation is told once. What
    /// it sends stays as it is.
    private func tellThatItAnswers(_ installation: Installation) async {
        guard !knowing.contains(installation.id.uuidString), let relay, let grant = PushBox.grant(for: installation.id), let key = PushBox.key(for: installation.id),
              let now: PhoneNotifications = try? await installation.client().get("/devices/current/notifications"), now.enabled else { return }
        _ = try? await tell(installation, PhoneNotificationsRequest(relayUrl: relay.absoluteString, grant: grant,
                                                                    publicKey: key.publicKey.rawRepresentation.base64EncodedString(), events: nil))
    }

    /// Turns notifications off for the installation: it forgets the phone, the relay the grant, and
    /// the phone the key.
    func turnOff(_ installation: Installation) async {
        #if os(macOS)
        LiveNotifier.setQuiet(true, for: installation.id)
        #endif
        try? await installation.client().send("DELETE", "/devices/current/notifications")
        await dropGrant(installation.id)
    }

    /// Drops the installation's grant at the relay and its key here (unpairing).
    func dropGrant(_ installation: UUID) async {
        if let relay, let grant = PushBox.grant(for: installation) {
            _ = try? await relayCall(relay, "DELETE", grant: grant, body: nil)
        }
        PushBox.forget(installation)
        knowing.remove(installation.uuidString)
    }

    /// Asks Apple for the token again when any installation has notifications on: Apple wants it
    /// asked at every launch, and says when it changed.
    func refresh(installations: [Installation]) {
        let on = installations.filter { isOn($0.id) }
        guard !on.isEmpty else { return }
        UIApplication.shared.registerForRemoteNotifications()
        for installation in on { Task { await tellThatItAnswers(installation) } }
    }

    private func moveGrants(to token: String, installations: [UUID]) async {
        guard let relay else { return }
        for id in installations {
            guard let grant = PushBox.grant(for: id) else { continue }
            _ = try? await relayCall(relay, "PUT", grant: grant, body: ["apnsToken": token, "environment": environment, "app": app])
        }
    }

    // MARK: The relay

    private func createGrant(_ relay: URL, token: String) async throws -> String {
        var request = URLRequest(url: relay.appending(path: "/v1/grants"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["apnsToken": token, "environment": environment, "app": app])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        struct Answer: Decodable { let grant: String?; let error: String? }
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        guard status == 201, let grant = answer?.grant else {
            throw APIError(status: status, message: answer?.error ?? "The notification relay did not answer.")
        }
        return grant
    }

    @discardableResult
    private func relayCall(_ relay: URL, _ method: String, grant: String, body: [String: String]?) async throws -> Int {
        var request = URLRequest(url: relay.appending(path: "/v1/grants"))
        request.httpMethod = method
        request.setValue("Bearer \(grant)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (_, response) = try await URLSession.shared.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }
}
