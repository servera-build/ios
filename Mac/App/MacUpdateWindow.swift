import AppKit
import SwiftUI

/// The window an update is told and done in. It is the entrance's picture (docs/design.md): the empty
/// mark beside what is new, poured again while the new version comes, and whole when Servera restarts.
@MainActor
final class MacUpdateWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var updater: MacUpdater?

    var isOpen: Bool { window?.isVisible == true }

    func show(_ updater: MacUpdater) {
        self.updater = updater
        if window == nil {
            let made = NSWindow(contentRect: CGRect(origin: .zero, size: MacUpdateView.size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            made.title = "Update Servera"
            made.titleVisibility = .hidden
            made.titlebarAppearsTransparent = true
            made.isMovableByWindowBackground = true
            made.isReleasedWhenClosed = false
            made.isRestorable = false
            for button in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { made.standardWindowButton(button)?.isHidden = true }
            made.delegate = self
            let view = NSHostingView(rootView: MacUpdateView(updater: updater).macStyle())
            // The window is as large as the picture: as its content the picture would ask for more, by the
            // height of the title bar.
            view.sizingOptions = []
            view.safeAreaRegions = []
            let holder = NSView(frame: CGRect(origin: .zero, size: MacUpdateView.size))
            view.frame = holder.bounds
            view.autoresizingMask = [.width, .height]
            holder.addSubview(view)
            made.contentView = holder
            made.setFrame(CGRect(origin: .zero, size: MacUpdateView.size), display: false)
            made.center()
            window = made
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
        // The next one starts from the first light.
        window?.delegate = nil
        window = nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        updater?.leave()
        return false
    }
}

struct MacUpdateView: View {
    static let size = CGSize(width: 980, height: 560)
    /// The field is clear up to here.
    private static let column: CGFloat = 330

    let updater: MacUpdater
    @State private var stage = MacStage()
    @State private var home = MacHome.shared
    @State private var pour: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let plan = MacStagePlan(Self.size)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.bg)
            EntranceCanvas(scene: stage).accessibilityHidden(true)
            ZStack(alignment: .topLeading) {
                switch updater.step {
                case .checking: checking(plan)
                case .offer: offer(plan)
                case .newest(let needs): newest(plan, needs)
                case .download(let part): download(plan, part)
                case .install(let waits): install(plan, waits)
                case .failed(let why): failed(plan, why)
                }
            }
            .frame(width: Self.column, alignment: .topLeading)
            .padding(.leading, plan.margin)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .ignoresSafeArea()
        .onChange(of: reduced, initial: true) { stage.reduced = reduced }
        .onChange(of: updater.step, initial: true) { old, now in picture(now) }
    }

    /// The picture follows what happens.
    private func picture(_ step: MacUpdater.Step) {
        if case .download = step {} else { pour?.cancel(); pour = nil }
        switch step {
        case .checking: stage.enter(.mould)
        case .offer, .newest, .install: whole()
        case .download(let part):
            if let part { stage.downloaded(part) }
            guard pour == nil else { return }
            // The mark comes apart before the new one is poured.
            stage.enter(.mould)
            pour = Task {
                try? await Task.sleep(for: .seconds(0.5))
                guard !Task.isCancelled else { return }
                stage.enter(.setup)
                if case .download(let part?) = updater.step { stage.downloaded(part) }
            }
        case .failed: stage.stop(at: .download)
        }
    }

    private func whole() {
        stage.enter(.setup)
        stage.begin(.account)
    }

    // MARK: Pages

    private func offer(_ plan: MacStagePlan) -> some View {
        let news = ReleaseNews(updater.offer?.news ?? [])
        return VStack(alignment: .leading, spacing: 0) {
            StageTitle("Servera \(updater.offer?.version ?? "")", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader).rise(0)
            Text("You have \(MacUpdater.current).\(home.running ? " This Mac’s projects stay on." : "")")
                .type(.body).foregroundStyle(.fgMuted).padding(.top, 6).rise(1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(news.items) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).type(.body, .medium).foregroundStyle(.fg)
                            if !item.text.isEmpty { LinkedText(item.text).type(.body).lineSpacing(2).foregroundStyle(.fgMuted) }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                    if !news.text.isEmpty { LinkedText(news.text).type(.body).lineSpacing(3).foregroundStyle(.fgMuted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 24)
            }
            .scrollIndicators(.automatic)
            .scrollBounceBehavior(.basedOnSize)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                }
            }
            .rise(2)
            HStack(spacing: 8) {
                Button("Update") { updater.install() }.buttonStyle(.pill(.primary, .tall)).keyboardShortcut(.defaultAction).padding(.trailing, 6)
                BackWord("Later") { updater.leave() }
                Button("Skip This Version") { updater.skip() }.buttonStyle(QuietWord())
            }
            .fixedSize()
            .padding(.top, 8)
            .rise(3)
        }
        .padding(.top, 76)
        .padding(.bottom, 40)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .transition(.opacity)
    }

    private func checking(_ plan: MacStagePlan) -> some View {
        words(plan) {
            StageTitle("Looking for\nan update", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader)
            BackWord("Cancel") { updater.leave() }.padding(.leading, -6)
        }
    }

    private func newest(_ plan: MacStagePlan, _ needs: String?) -> some View {
        words(plan) {
            VStack(alignment: .leading, spacing: 6) {
                StageTitle("Servera \(MacUpdater.current)", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader)
                Text(needs ?? "This is the newest version.").type(.subtitle).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
            Button("Done") { updater.leave() }.buttonStyle(.pill(.primary, .tall)).keyboardShortcut(.defaultAction)
        }
    }

    private func download(_ plan: MacStagePlan, _ part: Double?) -> some View {
        words(plan) {
            VStack(alignment: .leading, spacing: 0) {
                StageTitle("Downloading", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader)
                StageTitle(Text(part.map { "\(Int(($0 * 100).rounded(.down)))%" } ?? " ").foregroundStyle(.fgMuted), size: plan.title)
                    .monospacedDigit().fixedSize().contentTransition(.numericText())
            }
            BackWord("Cancel") { updater.leave() }.padding(.leading, -6)
        }
    }

    private func install(_ plan: MacStagePlan, _ waits: Bool) -> some View {
        words(plan) {
            StageTitle("Restarting\nServera", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader)
            if waits { Button("Restart Now") { updater.restart() }.buttonStyle(.pill(.primary, .tall)).keyboardShortcut(.defaultAction) }
        }
    }

    private func failed(_ plan: MacStagePlan, _ why: String) -> some View {
        words(plan) {
            VStack(alignment: .leading, spacing: 10) {
                StageTitle("Not updated", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader)
                Text(why).type(.lead).lineSpacing(3).foregroundStyle(.fgMuted).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Try Again") { updater.open() }.buttonStyle(.pill(.primary, .tall)).keyboardShortcut(.defaultAction).padding(.trailing, 6)
                BackWord("Close") { updater.leave() }
            }
        }
    }

    /// A few words, in the middle of the window's height.
    private func words(_ plan: MacStagePlan, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 24) { content() }
            .frame(maxHeight: .infinity, alignment: .leading)
            .transition(.opacity)
    }
}
