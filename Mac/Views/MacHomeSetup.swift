import SwiftUI

/// Setting this Mac up, step by step, on the first screen (ADR 0099): what the helper has done, what
/// it is doing and for how long. It goes on while the window is closed.
struct MacSetupSteps: View {
    let home: MacHome
    let back: () -> Void

    var body: some View {
        MacSetupHeading(title: "Setting up this Mac", detail: "A few minutes. You can keep working.")
        VStack(spacing: 0) {
            ForEach(MacSetupStep.allCases, id: \.self) { step in
                let now = MacSetupStep.current(home)
                MacSetupRow(title: step.title, state: step < now ? .done : step == now ? .now : .next) {
                    if step == now { progress }
                }
            }
        }
        .padding(.top, 26)
        MacQuietLink(title: "Back", action: back).frame(maxWidth: .infinity).padding(.top, 28)
    }

    /// How much of Linux is here, or how long the step takes already.
    @ViewBuilder
    private var progress: some View {
        if home.status?.step == .download, let done = home.status?.progress {
            Text("\(Int(done * 100))%")
        } else if home.status?.phase == .installing, let began = home.status?.stepBegan {
            Text(began, style: .timer).multilineTextAlignment(.trailing)
        }
    }
}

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

/// macOS wants the person's OK before the helper may run in the background.
struct MacSetupApproval: View {
    let back: () -> Void

    var body: some View {
        MacSetupHeading(title: "Allow Servera to run", detail: "macOS asks once, so your projects stay on when this window is closed.")
        Button("Open Login Items") { HostClient.shared.openLoginItems() }
            .buttonStyle(MacTallPrimary())
            .keyboardShortcut(.defaultAction)
            .padding(.top, 28)
        HStack(spacing: 8) {
            DSSpinner(size: 12)
            Text("Continues by itself").ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        MacQuietLink(title: "Back", action: back).frame(maxWidth: .infinity).padding(.top, 20)
    }
}

/// This Mac's Servera is starting, before its account can be made or signed in to.
struct MacSetupWaiting: View {
    let home: MacHome
    let back: () -> Void

    private var down: Bool { [.stopped, .failed].contains(home.status?.phase ?? .none) }

    var body: some View {
        MacSetupHeading(title: down ? "This Mac is stopped" : "Starting this Mac", detail: down && home.status?.phase == .failed ? home.status?.detail : nil)
        if down {
            Button("Start") { Task { _ = await home.setRunning(true) } }.buttonStyle(MacTallPrimary()).padding(.top, 28)
        } else {
            DSSpinner().padding(.top, 28)
        }
        MacQuietLink(title: "Back", action: back).frame(maxWidth: .infinity).padding(.top, 20)
        if down { MacHomeRemove(home: home).frame(maxWidth: .infinity).padding(.top, 12) }
    }
}

/// Setting up stopped: at which step and why. Trying again goes on from there.
struct MacSetupStopped: View {
    let home: MacHome
    let back: () -> Void
    @State private var copied = false

    private var step: MacSetupStep { .current(home) }
    private var reason: String {
        let text = home.failure ?? home.status?.detail ?? ""
        return text.hasSuffix(".") || text.isEmpty ? text : text + "."
    }

    var body: some View {
        MacSetupHeading(title: "Setting up stopped")
        VStack(alignment: .leading, spacing: 6) {
            MacSetupRow(title: step.title, state: .failed) {
                if step == .download, let done = home.status?.progress { Text("\(Int(done * 100))%") }
            }
            Text(reason).ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .padding(.leading, 28)
        }
        .padding(.top, 26)
        Button("Try Again") { home.tryAgain() }
            .buttonStyle(MacTallPrimary())
            .keyboardShortcut(.defaultAction)
            .padding(.top, 28)
        HStack(spacing: 8) {
            MacQuietLink(title: copied ? "Copied" : "Copy Details") {
                dsCopy(details)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            }
            Text("·").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
            MacQuietLink(title: "Back", action: back)
            if home.exists {
                Text("·").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
                MacHomeRemove(home: home)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }

    private var details: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return (["Servera for Mac \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", "\(step.title): \(reason)", ""]
            + (home.status?.log ?? [])).joined(separator: "\n")
    }
}

struct MacSetupHeading: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).ds(DS.Text.heading, .semibold, leading: .tight, tracking: -0.02).foregroundStyle(DS.fg)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail).ds(DS.Text.lead).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct MacSetupRow<Trailing: View>: View {
    enum State { case done, now, next, failed }
    let title: String
    let state: State
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Group {
                switch state {
                case .done: DSIcon(.check, size: 16).foregroundStyle(DS.fg)
                case .now: DSSpinner(size: 16).foregroundStyle(DS.fg)
                case .next: Circle().fill(DS.surface3).frame(width: 6, height: 6)
                case .failed: DSIcon(.circleExclamationPoint, size: 16).foregroundStyle(DS.danger)
                }
            }
            .frame(width: 16, height: 16)
            Text(title).ds(DS.Text.lead, state == .now || state == .failed ? .medium : .regular)
                .foregroundStyle(state == .next ? DS.fgSubtle : DS.fg)
            Spacer(minLength: 8)
            trailing.ds(DS.Text.body).monospacedDigit().foregroundStyle(DS.fgSubtle).fixedSize()
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == .done ? "Done" : state == .now ? "In progress" : state == .failed ? "Stopped" : "")
    }
}
