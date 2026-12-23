import SwiftUI
import UniformTypeIdentifiers

/// How long a step has taken. It keeps its own beginning, so that words on their way out do not start again.
private struct StepClock<Words: View>: View {
    @State var began: Date
    let words: (String) -> Words

    var body: some View {
        TimelineView(.periodic(from: began, by: 1)) { at in
            let s = max(0, Int(at.date.timeIntervalSince(began)))
            words("\(s / 60):" + String(format: "%02d", s % 60))
        }
    }
}

/// The words beside the body while this Mac is set up: what it does and how far it is, always in the
/// same place, and all the steps at the foot.
struct MacSetupWords: View {
    let run: MacFirstRun
    let home: MacHome
    let plan: MacStagePlan
    let leave: () -> Void
    @State private var copied = false

    private var stopped: Bool { run.stage.scene == .stopped }

    private var reason: String {
        #if DEBUG
        if let staged = run.staged { return staged.reason }
        #endif
        let text = home.failure ?? home.status?.detail ?? ""
        return text.hasSuffix(".") || text.isEmpty ? text : text + "."
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ZStack(alignment: .topLeading) {
                if stopped { trouble } else { doing }
            }
            .frame(width: plan.words * 8.4, alignment: .topLeading)
            .offset(x: plan.margin, y: plan.size.height / 2 - plan.words * 1.35)
            foot
                .padding(.horizontal, plan.margin)
                .padding(.bottom, 24)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private var doing: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 0) {
                StageTitle(title, size: plan.words).fixedSize().accessibilityAddTraits(.isHeader)
                if run.step == .download {
                    amount(run.part.map { "\(Int(($0 * 100).rounded(.down)))%" } ?? " ").contentTransition(.numericText())
                } else if run.step < .account {
                    StepClock(began: run.began) { amount($0) }
                }
            }
            .rise(0, after: run.step == .download ? 0.75 : 0.1)
            if run.step < .account { BackWord(action: leave).padding(.leading, -6).rise(1, after: 0.8) }
        }
        .id(run.step)
        .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.2))))
        .accessibilityElement(children: .contain)
    }

    private var title: String {
        switch run.step {
        case .download: "Downloading Linux"
        case .start: "Starting Linux"
        case .install: "Installing Servera"
        case .account: "Creating your\naccount"
        }
    }

    private func amount(_ text: String) -> some View {
        StageTitle(Text(text).foregroundStyle(.fgMuted), size: plan.words).monospacedDigit().fixedSize()
    }

    private var trouble: some View {
        // A long reason is read smaller: it is what someone looks for.
        let long = reason.count > 60
        return VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: long ? 12 : 0) {
                StageTitle("Setting up stopped", size: plan.words).fixedSize().accessibilityAddTraits(.isHeader)
                if long {
                    ScrollView { Text(reason).type(.subtitle).foregroundStyle(.fgMuted).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxHeight: 160)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    StageTitle(Text(reason).foregroundStyle(.fgMuted), size: plan.words).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            .rise(0, after: 0.2)
            HStack(spacing: 8) {
                Button("Try Again") { home.tryAgain() }.buttonStyle(.pill(.primary, .tall)).keyboardShortcut(.defaultAction).padding(.trailing, 6)
                Button(copied ? "Copied" : "Copy Details", action: copy).buttonStyle(QuietWord())
                BackWord(action: leave)
                if home.exists { RemoveThisMac(home: home) }
            }
            .fixedSize()
            .rise(1, after: 0.25)
        }
        .transition(.opacity.animation(.easeOut(duration: 0.2)))
    }

    private var foot: some View {
        HStack(spacing: plan.size.width > 900 ? 22 : 16) {
            ForEach(MacSetupStep.allCases, id: \.self) { step in
                let now = step == run.step
                HStack(spacing: 5) {
                    if step < run.step { Icon(.check, size: 14).transition(.opacity) }
                    Text(step.title)
                }
                .foregroundStyle(now ? (stopped ? .danger : .fg) : step < run.step ? .fgMuted : .fgSubtle)
                .accessibilityElement(children: .combine)
                .accessibilityValue(step < run.step ? "Done" : now ? stopped ? "Stopped" : "In progress" : "")
            }
            Spacer()
            if !stopped, plan.size.width > 860 { Text("You can close this window.").foregroundStyle(.fgSubtle) }
        }
        .type(.caption, .medium)
        .lineLimit(1)
        .rise(0, after: 0.8)
    }

    private func copy() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        Clipboard.copy((["Servera for Mac \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", "\(run.step.title): \(reason)", ""]
            + (home.status?.log ?? [])).joined(separator: "\n"))
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// What stands over the field once this Mac is a server: the mark itself, on its way to the bar, and
/// the first folder.
struct MacRunOver: View {
    let run: MacFirstRun
    let plan: MacStagePlan

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if run.stage.scene == .ready {
                VStack(spacing: 10) {
                    StageTitle("This Mac is a server.", size: plan.words).fixedSize().accessibilityAddTraits(.isHeader).rise(0, after: 1.3)
                    if let address = run.address {
                        VStack(spacing: 4) {
                            Text("Its address is \(Text(address.name).foregroundStyle(.fg))").type(.title)
                            if address.waits { Text("Not published").type(.subtitle).foregroundStyle(.fgSubtle) }
                        }
                        .foregroundStyle(.fgMuted)
                        .rise(1, after: 1.6)
                    }
                }
                .position(x: plan.size.width / 2, y: plan.size.height * 0.80)
                .transition(.opacity.animation(.easeOut(duration: 0.25)))
            }
            if let drop = run.drop { MacDropLayer(run: run, drop: drop, plan: plan) }
            if let mark = run.mark {
                let peak = mark == .peak, radius = peak ? plan.mark : plan.logoRadius, side = radius * MarkGeometry.box / 12.4
                Mark()
                    .foregroundStyle(.fg)
                    .background { Circle().fill(.bg).padding(side * 0.03) }
                    // One picture: faded apart, the ground under it greyed the mark for a moment.
                    .compositingGroup()
                    .frame(width: side, height: side)
                    .position(peak ? CGPoint(x: plan.peak.x, y: plan.peak.y) : plan.logo)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// On the window's own page: the first folder may still be over it, and going anywhere puts it away.
struct UnderEntrance: ViewModifier {
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(MacFirstRun.self) private var run: MacFirstRun?

    func body(content: Content) -> some View {
        let over = route.searching || route.showingState || route.showingShortcuts
        content
            .onChange(of: session.workspace?.id, initial: true) { run?.under(route, workspace: session.workspace?.id) }
            .onChange(of: route.place) { run?.leave() }
            .onChange(of: over) { run?.leave() }
    }
}

/// Something carried over the window: the hollow reaches for it.
private struct FirstDropCatcher: DropDelegate {
    let run: MacFirstRun
    let drop: MacFirstDrop
    let size: CGSize

    func validateDrop(info: DropInfo) -> Bool { drop.state == .waiting && info.hasItemsConforming(to: [.fileURL]) }

    func dropEntered(info: DropInfo) {
        let providers = info.itemProviders(for: [.fileURL])
        drop.letsGo()
        run.stage.carry(info.location, in: size)
        if providers.count > 1 { return drop.carriesSeveral() }
        load(providers.first) { drop.carries($0) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        run.stage.carry(info.location, in: size)
        return DropProposal(operation: drop.refusal == nil ? .copy : .forbidden)
    }

    func dropExited(info: DropInfo) {
        run.stage.carry(nil, in: size)
        drop.letsGo()
    }

    /// Anywhere in the window will do: there is only one place it can go.
    func performDrop(info: DropInfo) -> Bool {
        guard drop.refusal == nil, let provider = info.itemProviders(for: [.fileURL]).first else {
            dropExited(info: info)
            return false
        }
        let at = info.location
        load(provider) { url in
            if let url { run.take(url, at: at) } else { run.stage.carry(nil, in: size) }
        }
        return true
    }

    private func load(_ provider: NSItemProvider?, _ done: @escaping @MainActor (URL?) -> Void) {
        _ = provider?.loadObject(ofClass: URL.self) { url, _ in Task { @MainActor in done(url) } }
    }
}

/// The empty mould, for the first folder; then the folder's own page.
private struct MacDropLayer: View {
    let run: MacFirstRun
    let drop: MacFirstDrop
    let plan: MacStagePlan
    @State private var choosing = false
    @State private var sunk = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            switch drop.state {
            case .waiting, .reading: waiting
            case .building, .live, .failed: plate
            }
            folder
        }
        .contentShape(.rect)
        .onDrop(of: [.fileURL], delegate: FirstDropCatcher(run: run, drop: drop, size: plan.size))
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder, .zip]) { result in
            if case .success(let url) = result { run.take(url, at: CGPoint(x: plan.drop.x, y: plan.drop.y)) }
        }
        .task(id: run.fixture) { if let url = run.fixture { run.take(url, at: CGPoint(x: plan.drop.x + 120, y: plan.drop.y - 60)) } }
    }

    private var centre: CGPoint { CGPoint(x: plan.drop.x, y: plan.drop.y) }

    private var waiting: some View {
        // What someone carries hides what is under it: the words stand on the other side of the middle.
        let above = run.stage.handBelow, aside = plan.drop.radius * (above ? -0.5 : 0.5)
        let over = run.stage.over, reading = drop.state == .reading, refused = drop.refusal != nil && run.stage.carried
        return ZStack {
            VStack(spacing: 0) {
                StageTitle("Drop a project folder here", size: plan.dropTitle).fixedSize().accessibilityAddTraits(.isHeader).rise(0, after: 1.1)
                Text(drop.trouble ?? "It runs on this Mac.").type(.subtitle).foregroundStyle(drop.trouble == nil ? .fgMuted : .danger)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360)
                    .padding(.top, 8)
                    .rise(1, after: 1.1)
                HStack(spacing: 8) {
                    Button("Choose Folder…") { choosing = true }.buttonStyle(.pill(.primary)).keyboardShortcut(.defaultAction).accessibilityIdentifier("choose-folder")
                    Button("Something Else") { run.somethingElse() }.buttonStyle(.pill())
                }
                .padding(.top, 26)
                .rise(2, after: 1.1)
            }
            .opacity(refused || reading ? 0 : max(0, 1 - over * 2))
            .allowsHitTesting(!run.stage.carried && !reading)
            .accessibilityHidden(reading)
            if refused {
                StageTitle(Text(drop.refusal ?? "").foregroundStyle(.danger), size: plan.dropTitle).fixedSize().offset(y: aside).id(above).transition(.opacity)
            } else if reading {
                Spinner(size: 20).foregroundStyle(.fgMuted)
            } else if over > 0.5 {
                StageTitle(named("Let go to run ", ""), size: plan.dropTitle).lineLimit(1).frame(maxWidth: plan.drop.radius * 1.7).opacity(over * 2 - 1)
                    .offset(y: aside).id(above).transition(.opacity)
            }
        }
        .animation(.press, value: refused)
        .animation(.surface, value: above)
        .position(centre)
        .transition(.opacity.animation(.easeOut(duration: 0.25)))
    }

    private func named(_ before: String, _ after: String) -> Text { Text(before + drop.name + after) }

    /// What the folder became, and the words under it.
    private var plate: some View {
        ZStack(alignment: .topLeading) {
            if case .live(let url) = drop.state, let page = run.stage.page {
                Button { if let url { openURL(url) } } label: {
                    Image(decorative: page, scale: 2).resizable().interpolation(.high)
                        .clipShape(.rect(cornerRadius: 14, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.border, lineWidth: 1) }
                }
                .buttonStyle(.plain)
                .disabled(url == nil)
                .accessibilityLabel("Open \(drop.name)")
                .frame(width: plan.plate.width, height: plan.plate.height)
                .offset(x: plan.plate.minX, y: plan.plate.minY)
                .modifier(FadeIn(after: reduced ? 0.2 : 1.05, over: 0.3))
            }
            // The name stands where it stood while the folder was built.
            ZStack(alignment: .topLeading) {
                switch drop.state {
                case .building(let since):
                    HStack(alignment: .firstTextBaseline, spacing: plan.liveTitle * 0.32) {
                        StageTitle(named("Building ", ""), size: plan.liveTitle)
                        StepClock(began: since) { StageTitle(Text($0).foregroundStyle(.fgMuted), size: plan.liveTitle).monospacedDigit() }
                            .layoutPriority(1)
                        Spacer(minLength: 16)
                        if drop.made != nil { Button("Show Project", action: show).buttonStyle(QuietWord()).transition(.opacity) }
                    }
                    .rise(0, after: 0.9)
                    .transition(.opacity.animation(.easeOut(duration: 0.25)))
                case .live(let url):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                StageTitle(named("", " is live"), size: plan.liveTitle).accessibilityAddTraits(.isHeader)
                                if let url { Text(url.absoluteString).type(.subtitle).foregroundStyle(.fgMuted).textSelection(.enabled) }
                            }
                            Spacer(minLength: 16)
                            Button("Show Project", action: show).buttonStyle(.pill(url == nil ? .primary : .secondary, .tall))
                            if let url { Button("Open") { openURL(url) }.buttonStyle(.pill(.primary, .tall)).keyboardShortcut(.defaultAction) }
                        }
                        // Under the buttons, where a long name has the whole width.
                        if let name = drop.waiting { NotPublished(name: name) { run.publish() }.padding(.leading, -6) }
                    }
                    .rise(0, after: 0.3)
                case .failed(let why):
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            StageTitle(named("", " did not start"), size: plan.liveTitle).accessibilityAddTraits(.isHeader)
                            Text(why).type(.subtitle).foregroundStyle(.danger).lineLimit(2).textSelection(.enabled)
                        }
                        Spacer(minLength: 16)
                        // Nothing was made, so there is nothing to look at.
                        Button(drop.made == nil ? "Try Again" : "See Why") { if drop.made == nil { drop.again(on: run.stage) } else { show() } }
                            .buttonStyle(.pill(.primary, .tall)).keyboardShortcut(.defaultAction)
                    }
                    .rise(0, after: 0.2)
                case .waiting, .reading: EmptyView()
                }
            }
            .lineLimit(1)
            .frame(width: plan.live.width, height: plan.live.height, alignment: .topLeading)
            .offset(x: plan.live.minX, y: plan.live.minY)
        }
    }

    private func show() {
        guard let made = drop.made else { return }
        run.route?.arrive(at: made)
        run.leave()
    }

    /// The folder itself, from where it was let go into the plate.
    @ViewBuilder
    private var folder: some View {
        if let icon = drop.icon {
            let down = drop.state != .waiting && drop.state != .reading
            Image(nsImage: icon).resizable()
                .frame(width: 128, height: 128)
                .scaleEffect(sunk ? 0.35 : 1)
                .opacity(sunk ? 0 : 1)
                .position(sunk ? CGPoint(x: plan.plate.midX, y: plan.plate.midY) : drop.from)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onChange(of: down, initial: true) {
                    guard down else { return }
                    withAnimation(reduced ? .linear(duration: 0.2) : .timingCurve(0.65, 0, 0.35, 1, duration: 0.6)) { sunk = true }
                }
        }
    }
}

/// The address an app has for everyone, before it is one; it leads to where that is changed.
private struct NotPublished: View {
    let name: String
    let publish: () -> Void

    var body: some View {
        Button(action: publish) {
            HStack(spacing: 4) {
                Text(name).truncationMode(.middle)
                Text("· Not published").layoutPriority(1)
                Icon(.chevronRight, size: 14)
            }
            .type(.subtitle)
        }
        .buttonStyle(QuietWord())
        .accessibilityLabel("\(name), not published")
        .accessibilityHint("Opens where you publish")
    }
}

private struct FadeIn: ViewModifier {
    let after: Double, over: Double
    @State private var up = false
    func body(content: Content) -> some View {
        content.opacity(up ? 1 : 0).onAppear { withAnimation(.linear(duration: over).delay(after)) { up = true } }
    }
}
