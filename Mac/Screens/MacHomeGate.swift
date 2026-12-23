import SwiftUI

/// Shows an installation when it can answer. One elsewhere is always shown; this Mac's own (ADR 0099)
/// only while the helper says it runs: until then its port may be nobody's, or another program's,
/// and the app's token must not go there. One that was made here and has moved (ADR 0115) is reached at the
/// same port, until the app can go on at its new address.
struct MacHomeGate<Content: View>: View {
    let installation: Installation
    @ViewBuilder var content: Content
    @State private var home = MacHome.shared
    @State private var host = HostClient.shared

    private var open: Bool { home.running && home.server == installation.server }

    /// `-macClosed YES`: the page of a Mac that is off or on its way, over any installation.
    private static var held: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "macClosed")
        #else
        false
        #endif
    }

    var body: some View {
        if (installation.local == nil && !Self.held) || open {
            content
        } else {
            MacHomeClosed(installation: installation, home: home, host: host)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { Rectangle().fill(.bg).ignoresSafeArea() }
                .navigationTitle("This Mac")
                // Under a clear title bar, as every other page is.
                .toolbar(removing: .title)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
    }
}

/// This Mac's Servera is off, on its way, or not allowed to run: where it stands and the one action.
private struct MacHomeClosed: View {
    let installation: Installation
    let home: MacHome
    let host: HostClient
    @Environment(AppModel.self) private var model
    @State private var failure: String?
    @State private var connecting = false

    private var others: [Installation] { model.installations.filter { $0.id != installation.id } }

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Text(title).type(.heading, .semibold).foregroundStyle(.fg)
                if let detail {
                    Text(detail).type(.body).foregroundStyle(.fgMuted)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            .multilineTextAlignment(.center)
            action
            // The window has nothing else while it is off: the way to another one, and out.
            VStack(spacing: 0) {
                ForEach(others) { other in Button("Open \(other.title)") { model.select(other.id) } }
                Button("Connect Another…") { connecting = true }
                if allowed, !gone, phase == .stopped || phase == .failed { MacHomeRemove(home: home) }
            }
            .buttonStyle(.pill(.ghost))
        }
        .frame(maxWidth: 440)
        .sheet(isPresented: $connecting) {
            ConnectAnother { connecting = false }
        }
    }

    private var phase: HostStatus.Phase? { host.agent == .enabled ? host.status?.phase : nil }
    private var allowed: Bool { host.agent == .enabled }
    private var gone: Bool { allowed && host.status != nil && !home.exists && !home.passesOn }

    private var title: String {
        if !allowed { return "Allow Servera to run" }
        if gone { return "Servera is not on this Mac any more" }
        return switch phase {
        case .stopped, .failed: "This Mac is stopped"
        case .stopping: "Stopping this Mac"
        case .removing: "Removing Servera"
        default: "Starting this Mac"
        }
    }

    private var detail: String? {
        if let failure { return failure }
        if !allowed { return "It is turned off in Login Items, and your projects with it." }
        return switch phase {
        case .failed: host.status?.detail
        case .stopped where home.passesOn: "Servera is on another server now. What runs on this Mac is off until it starts."
        case .stopped where home.unread: HostAsk.unread
        case .stopped where !gone: "Your projects are off until it starts."
        default: nil
        }
    }

    @ViewBuilder private var action: some View {
        if !allowed {
            Button("Open Login Items") {
                home.register()
                host.openLoginItems()
            }
            .buttonStyle(.pill(.primary))
        } else if gone {
            Button("Remove from App") { model.forget(installation.id) }.buttonStyle(.pill(.primary))
        } else if phase == .stopped || phase == .failed {
            WorkButton("Start", .primary) { failure = await home.setRunning(true) }
        } else {
            Spinner().foregroundStyle(.fgSubtle).frame(height: 36)
        }
    }
}

/// Remove, wherever the installation's own page cannot be reached: it is off, was never finished, or
/// nobody is signed in to it.
struct MacHomeRemove: View {
    let home: MacHome
    @State private var asking = false

    /// Projects can be in it only once it was finished.
    private var finished: Bool { home.status?.installed ?? true }

    var body: some View {
        Button("Remove…") { asking = true }
            .removesThisMac(isPresented: $asking, lost: finished ? "Every project on it and all their data are" : nil)
    }
}

extension View {
    /// Asks before Servera is removed from this Mac. `lost`: what is deleted with it, when it was finished.
    func removesThisMac(isPresented: Binding<Bool>, lost: String?) -> some View {
        // Cancel, and Esc, end the wait at Cloudflare at once: the dialog is gone only after its animation.
        let asking = Binding { isPresented.wrappedValue } set: { on in
            if !on { MacHome.shared.keep() }
            isPresented.wrappedValue = on
        }
        return dialog(isPresented: asking, size: .small) { RemoveThisMacDialog(lost: lost) }
    }
}

/// The second question before this Mac's VM goes, asked in the place of the first: what is in it, or what it is
/// for, could not be told (`UnreadVM`, `LastWay`).
private struct RemoveAnywayQuestion: View {
    enum Why { case unread, lastWay }
    let why: Why
    let remove: () async throws -> Void

    var body: some View {
        switch why {
        case .unread:
            QuestionFrame("This Mac Does Not Answer", warning: true,
                          text: "Servera was moving to another server when it last did. Projects and data may be on this Mac and nowhere else. Remove it now, and they are deleted. The recovery keys stay in your keychain.",
                          action: "Remove Anyway", typing: "This Mac", perform: remove)
        case .lastWay:
            QuestionFrame("Servera Does Not Answer", warning: true,
                          text: "It moved to another server, and this Mac may be this app’s only way there. Remove it now, and what is on this Mac is deleted and the app forgets this Servera. The recovery keys stay in your keychain.",
                          action: "Remove Anyway", typing: "This Mac", perform: remove)
        }
    }
}

/// Asks before this Mac stops being a server of an installation elsewhere. `leave` removes it.
struct StopServingDialog: View {
    let text: String
    let leave: @MainActor () async throws -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AsksAgain { remove in
            QuestionFrame("Stop Serving From This Mac?", text: text, action: "Remove") {
                try await remove(leave)
                dismiss()
            }
        }
    }
}

/// A question that may take this Mac away as a server. It removes by what it is given, and what that finds out
/// (`UnreadVM`, `LastWay`) is asked in its place.
struct AsksAgain<Question: View>: View {
    typealias Remove = @MainActor (@MainActor () async throws -> Void) async throws -> Void
    @ViewBuilder let question: (@escaping Remove) -> Question
    @State private var again: RemoveAnywayQuestion.Why?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let again {
            RemoveAnywayQuestion(why: again) {
                try await remove { try await MacHome.shared.removeAnyway() }
                dismiss()
            }
        } else {
            question(remove)
        }
    }

    private func remove(_ work: @MainActor () async throws -> Void) async throws {
        do {
            #if DEBUG
            // `-macSecond lastWay` or `unread`: the second question, whatever this Mac is, and nothing is removed.
            if let second = UserDefaults.standard.string(forKey: "macSecond") {
                guard again == nil else { return }
                throw second == "unread" ? UnreadVM() : LastWay() as any Error
            }
            #endif
            try await work()
        } catch is LastWay {
            withAnimation(.panel) { again = .lastWay }
            throw CancellationError() // nothing was removed yet
        } catch is UnreadVM {
            withAnimation(.panel) { again = .unread }
            throw CancellationError()
        }
    }
}

private struct RemoveThisMacDialog: View {
    let lost: String?
    @State private var home = MacHome.shared
    /// Why something is still at Cloudflare: removing it all the same is a second question.
    @State private var left: String?
    /// This app may not find its Servera again without this Mac: a second question too.
    @State private var lastWay = false
    @Environment(\.dismiss) private var dismiss
    @Environment(Session.self) private var session: Session?

    var body: some View {
        question
            .onDisappear {
                home.keep()
                // It may be private by now, and what is opened and copied follows.
                if let session, home.paired != nil { Task { await session.load() } }
            }
    }

    @ViewBuilder private var question: some View {
        if home.unread {
            RemoveAnywayQuestion(why: .unread) { try await remove { try await home.removeAnyway() } }
        } else if lastWay {
            RemoveAnywayQuestion(why: .lastWay) { try await remove { try await home.removeAnyway() } }
        } else if let left {
            QuestionFrame("Not Everything Is Closed", warning: true,
                          text: "What Servera made in your Cloudflare account could not be removed. Remove Servera now, and you delete what is named servera-… there yourself.",
                          details: left, action: "Remove Anyway") {
                try await remove { try await home.remove(leaving: true) }
            }
        } else if home.passesOn {
            // Only a server of it now: its list says what still needs this Mac.
            QuestionFrame("Stop Serving From This Mac?", text: "Its VM and everything in it is deleted, and it leaves this Servera.", action: "Remove") {
                try await remove { try await home.remove() }
            }
        } else {
            QuestionFrame("Remove Servera from this Mac?", text: text, action: "Remove", typing: lost == nil ? nil : "This Mac") {
                try await remove { try await home.remove() }
            }
        }
    }

    /// What needs a second question is asked in the place of the first.
    private func remove(_ work: () async throws -> Void) async throws {
        do {
            try await work()
            dismiss()
        } catch let error as StillPublished {
            withAnimation(.panel) { left = error.why }
        } catch is LastWay {
            withAnimation(.panel) { lastWay = true }
        } catch is UnreadVM {} // `home.unread` asks it
    }

    private var text: String {
        guard let lost else { return "What was set up so far is deleted." }
        if home.status?.isCopy == true { return "\(lost) deleted. Servera runs on another server and goes on there. This cannot be undone." }
        return "\(lost) deleted. \(home.isPublished ? "Its addresses close, and what it made at Cloudflare goes too. " : "")This cannot be undone."
    }
}
