import SwiftUI

/// Shows an installation when it can answer. One elsewhere is always shown; this Mac's own (ADR 0099)
/// only while the helper says it runs: until then its port may be nobody's, or another program's,
/// and the app's token must not go there.
struct MacHomeGate<Content: View>: View {
    let installation: Installation
    @ViewBuilder var content: Content
    @State private var home = MacHome.shared
    @State private var host = HostClient.shared

    private var open: Bool { home.running && home.server == installation.server }

    var body: some View {
        if installation.local == nil || open {
            content
        } else {
            MacHomeClosed(installation: installation, home: home, host: host)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DS.bg)
                .navigationTitle("This Mac")
        }
    }
}

/// This Mac's Servera is off, on its way, or not allowed to run: where it stands and the one action.
private struct MacHomeClosed: View {
    let installation: Installation
    let home: MacHome
    let host: HostClient
    @Environment(AppModel.self) private var model
    @State private var busy = false
    @State private var failure: String?
    @State private var connecting = false

    private var others: [Installation] { model.installations.filter { $0.id != installation.id } }

    var body: some View {
        VStack(spacing: 0) {
            DSIcon(.laptop, size: 32, stroke: 1.5).foregroundStyle(DS.fgMuted)
            Text(title).ds(DS.Text.title, .semibold, tracking: -0.01).foregroundStyle(DS.fg).padding(.top, 20)
            if let detail {
                Text(detail).ds(DS.Text.body).foregroundStyle(DS.fgMuted).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.top, 4)
            }
            action.padding(.top, 20)
            // The window has nothing else while it is off: the way to another one, and out.
            VStack(spacing: 12) {
                ForEach(others) { other in MacQuietLink(title: other.title) { model.select(other.id) } }
                MacQuietLink(title: "Connect Another Installation…") { connecting = true }
                if allowed, !gone, phase == .stopped || phase == .failed { MacHomeRemove(home: home) }
            }
            .padding(.top, 32)
        }
        .frame(maxWidth: 400)
        .sheet(isPresented: $connecting) {
            MacConnectAnother { connecting = false }
        }
    }

    private var phase: HostStatus.Phase? { host.agent == .enabled ? host.status?.phase : nil }
    private var allowed: Bool { host.agent == .enabled }
    private var gone: Bool { allowed && host.status != nil && !home.exists }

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
        case .stopped where !gone: "Your projects are off until it starts."
        default: nil
        }
    }

    @ViewBuilder private var action: some View {
        if !allowed {
            DSButton("Open Login Items", variant: .primary) {
                home.register()
                host.openLoginItems()
            }
        } else if gone {
            DSButton("Remove from App", variant: .outline) { model.forget(installation.id) }
        } else if phase == .stopped || phase == .failed {
            DSButton("Start", variant: .primary, loading: busy) {
                busy = true
                Task {
                    failure = await home.setRunning(true)
                    busy = false
                }
            }
        } else {
            DSSpinner()
        }
    }
}

/// Remove, wherever the installation's own page cannot be reached: it is off, was never finished, or
/// nobody is signed in to it.
struct MacHomeRemove: View {
    let home: MacHome
    var bordered = false
    @State private var confirming = false
    @State private var busy = false
    @State private var failure: String?

    /// Projects can be in it only once it was finished.
    private var finished: Bool { home.status?.installed ?? true }

    var body: some View {
        VStack(spacing: 8) {
            if bordered {
                DSButton("Remove…", variant: .ghost, loading: busy) { confirming = true }
            } else if busy {
                DSSpinner(size: 12)
            } else {
                MacQuietLink(title: "Remove…") { confirming = true }
            }
            if let failure {
                Text(failure).ds(DS.Text.caption).foregroundStyle(DS.danger).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .dsConfirm(isPresented: $confirming, title: "Remove Servera from this Mac?",
                   description: finished ? "Every project on it and all their data is deleted. This cannot be undone."
                                         : "What was set up so far is deleted.",
                   confirmLabel: "Remove", confirmText: finished ? "This Mac" : nil, danger: true) {
            busy = true
            Task {
                failure = await home.remove()
                busy = false
            }
        }
    }
}

/// Connecting another installation, in a sheet over whatever is there.
struct MacConnectAnother: View {
    let close: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        WelcomeView(onLink: { link in
            close()
            MacLinks.shared.offered = link
        }, onDemo: {
            close()
            model.startDemo()
        })
        .frame(width: 620, height: 700)
        .overlay(alignment: .topTrailing) {
            Button("Cancel", action: close)
                .keyboardShortcut(.cancelAction)
                .padding(16)
        }
    }
}

/// The installation this Mac runs itself: whether it runs, what it takes, and its end.
struct MacHomePage: View {
    let installation: Installation
    let projects: Int?
    @State private var home = MacHome.shared
    @State private var host = HostClient.shared
    @State private var stopping = false
    @State private var removing = false
    @State private var confirming = false
    @State private var failure: String?

    private var status: HostStatus? { home.status }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 16) {
                    DSIcon(.laptop, size: 28, stroke: 1.5).foregroundStyle(DS.fg)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Running on this Mac").ds(DS.Text.heading, .semibold, tracking: -0.02).foregroundStyle(DS.fg)
                        Text(facts).ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                    }
                    Spacer(minLength: 16)
                    DSButton("Stop", variant: .outline, loading: stopping) { stop() }
                }
                if let failure { DSProblemNote(summary: failure).padding(.top, 20) }
                DSSettingGroup {
                    DSSettingRow(title: "Keep awake", description: "A closed laptop still sleeps") {
                        Toggle("Keep awake", isOn: Binding(get: { status?.keepAwake ?? true }, set: { keepAwake($0) }))
                            .toggleStyle(.ds).labelsHidden()
                    }
                    DSSettingRow(title: "Projects and data", description: "Only on this Mac, and on while you are logged in") {
                        DSButton("Remove…", variant: .outline, loading: removing) { confirming = true }
                    }
                }
                .padding(.top, 20)
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.top, 48).padding(.bottom, 96).padding(.horizontal, 24)
        }
        .background(DS.bg)
        .dsConfirm(isPresented: $confirming, title: "Remove Servera from this Mac?",
                   description: "Every project on it and all their data is deleted. This cannot be undone.",
                   confirmLabel: "Remove", confirmText: "This Mac", danger: true) { remove() }
    }

    private var facts: String {
        [projects.map { "\($0) \($0 == 1 ? "project" : "projects")" }, status?.cpus.map { "\($0) vCPU" },
         status?.memoryGB.map { "\($0) GB memory" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func stop() {
        stopping = true
        Task {
            failure = await home.setRunning(false)
            stopping = false
        }
    }

    private func keepAwake(_ on: Bool) {
        Task {
            failure = await host.setKeepAwake(on)
            await host.refresh()
        }
    }

    private func remove() {
        removing = true
        Task {
            failure = await home.remove()
            removing = false
        }
    }
}
