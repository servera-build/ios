import SwiftUI
#if os(macOS)
import IOKit.ps
#endif

/// The server this Mac is (ADR 0099): whether it runs, what it takes of the Mac, and its end. Only on
/// the installation this Mac runs itself.
struct ThisMacPane: View {
    @Environment(InstallationModel.self) private var model

    var body: some View {
        #if os(macOS)
        ThisMacRows(projects: model.projects?.count)
        #else
        EmptyView()
        #endif
    }
}

#if os(macOS)
private struct ThisMacRows: View {
    let projects: Int?
    @Environment(Toasts.self) private var toasts
    @State private var home = MacHome.shared
    @State private var stopping = false
    @State private var removing = false
    @State private var sizing = false
    /// As it was just set, until the helper says so itself.
    @State private var awake: Bool?
    @State private var reaches: Bool?

    private var status: HostStatus? { home.status }
    private var runs: Bool { status?.phase == .running }

    var body: some View {
        Groups {
            Pane {
                Row("Servera on this Mac", note: status?.phase == .failed ? status?.detail : nil, tone: .danger, value: state, trail: {
                    if runs {
                        Button("Stop") { stopping = true }.buttonStyle(.pill(.secondary, .small))
                    } else if status?.phase == .stopped || status?.phase == .failed {
                        WorkButton("Start", .primary, .small) { try check(await home.setRunning(true)) }
                    } else {
                        Spinner().foregroundStyle(.fgMuted)
                    }
                })
                SwitchRow("Keep awake", note: Self.hasLid ? "It still sleeps with the lid closed" : nil,
                          isOn: Binding(get: { awake ?? status?.keepAwake ?? true }, set: { keepAwake($0) }))
                if let now = status?.reachesHome {
                    SwitchRow("Let apps reach this Mac", note: status?.homeProblem ?? "Its own programs, and your network",
                              isOn: Binding(get: { reaches ?? now }, set: { reach($0) }))
                }
            }
            if let size = status?.size {
                Pane("What it may use") {
                    Row("Processor", value: Format.plural(size.cpus, "core"))
                    Row("Memory", value: "\(size.memoryGB) GB")
                    Row("Disk", note: status?.sizeProblem, tone: .danger, value: "\(size.diskGB) GB")
                } action: {
                    if runs || status?.phase == .stopped || status?.phase == .failed {
                        Button("Change…") { sizing = true }.buttonStyle(.pill(.secondary, .small))
                    }
                }
            }
            Pane { ActionRow("Remove Servera from This Mac…", danger: true) { removing = true } }
        }
        .confirm("Stop Servera on this Mac?", isPresented: $stopping, text: "Your projects are off until it starts again.", action: "Stop", danger: false) {
            try check(await home.setRunning(false))
        }
        .dialog(isPresented: $sizing, size: .large) {
            if let now = status?.size { MacShareForm(now: now, runs: runs) }
        }
        .removesThisMac(isPresented: $removing, lost: lost)
    }

    private var state: String? {
        switch status?.phase {
        case .running: "Online"
        case .stopped: "Stopped"
        case .failed: nil
        case .stopping: "Stopping"
        case .removing: "Removing"
        default: "Starting"
        }
    }

    private var lost: String {
        switch projects {
        case 0: "Everything set up on it is"
        case 1: "The project on it and its data are"
        case let n?: "The \(n) projects on it and all their data are"
        case nil: "Every project on it and all their data are"
        }
    }

    private func keepAwake(_ on: Bool) {
        awake = on
        Task {
            if let error = await HostClient.shared.setKeepAwake(on) { toasts.fail(error) }
            await HostClient.shared.refresh()
            awake = nil
        }
    }

    private func reach(_ on: Bool) {
        reaches = on
        Task {
            if let error = await HostClient.shared.setReachesHome(on) { toasts.fail(error) }
            await HostClient.shared.refresh()
            reaches = nil
        }
    }

    private func check(_ error: String?) throws {
        if let error { throw HostError(message: error) }
    }

    /// A Mac with a battery is a laptop.
    private static let hasLid: Bool = {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        return sources.contains { source in
            let facts = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return facts?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }()
}
#endif
