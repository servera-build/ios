import SwiftUI
import UniformTypeIdentifiers

/// The way in on the Mac (docs/design.md, "The entrance"): make this Mac the server (ADR 0099), or
/// connect to an installation there is, by signing in as on its dashboard or with a pairing link; or
/// look at the demo. The Mac pairs itself with the code the dashboard would show.
struct WelcomeView: View {
    let onLink: (PairingLink) -> Void
    let onDemo: () -> Void
    /// Closes the sheet it is in; a window goes on by itself.
    var onDone: (() -> Void)?
    /// The window's own, where it is one: it carries over into the page.
    var given: MacFirstRun?
    @State private var own = MacFirstRun()
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var home = MacHome.shared
    @State private var stage: Stage = .choose
    @State private var form = MacDoor()
    @State private var size = CGSize.zero
    @State private var pasteFailed = false
    @State private var freeing = false
    /// How tall the page in the hollow is, and how tall it is with nothing wrong on it.
    @State private var tall: CGFloat = 0
    @State private var calm: CGFloat = 0
    @State private var measuredPage: MacFirstRun.Page?
    /// A picture put into a sheet that is not on the screen yet never appears (macOS 27).
    @State private var up = false
    /// The entrance lies over the window's own page and its toasts.
    @State private var toasts = Toasts()

    /// Where the person went; what is under way on this Mac comes first (`page`).
    enum Stage { case choose, signIn, thisMac }

    private var run: MacFirstRun { given ?? own }

    private var page: MacFirstRun.Page {
        #if DEBUG
        if let staged = run.staged { return staged.page }
        #endif
        if stage == .signIn { return form.page(.signIn) }
        if home.isRemoving { return .removing }
        if home.needsApproval { return .approve }
        if stage == .thisMac, home.elsewhere != nil { return .taken }
        if home.settingUp, !home.dismissed { return .settingUp }
        if home.stopped, !home.dismissed { return .stopped }
        // Made but not connected: the app was closed before the account, or signed out.
        if home.exists, home.status?.installed == true, home.paired == nil {
            if stage == .thisMac || (home.needsOwner == true && !home.dismissed) {
                guard home.running, let needsOwner = home.needsOwner else { return .waiting }
                return needsOwner ? .account : form.page(.accountOnThisMac)
            }
            return .choose
        }
        return stage == .thisMac ? .account : .choose
    }

    var body: some View {
        let plan = MacStagePlan(size)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.bg)
            if up || onDone == nil { EntranceCanvas(scene: run.stage).accessibilityHidden(true).transition(.opacity) }
            if size.width > 0 {
                scene(plan)
                MacRunOver(run: run, plan: plan)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .clipped()
        .toolbar {
            // The bar is as tall as the page's will be, so the window's buttons stay where they are.
            if !run.through, onDone == nil {
                ToolbarItem(placement: .navigation) { Color.clear.frame(width: 1, height: 36) }.sharedBackgroundVisibility(.hidden)
            }
        }
        .onChange(of: reduced, initial: true) { run.stage.reduced = reduced }
        .onChange(of: page, initial: true) { old, now in turn(from: old, to: now) }
        .onAppear { if given == nil { run.follow(nil) } }
        .task {
            try? await Task.sleep(for: .seconds(0.4))
            withAnimation(.surface) { up = true }
        }
        .modifier(ToastLayer())
        .environment(toasts)
        // Here, not on its page: that one gives way to "Removing" while this still works.
        .confirm("Stop serving \(elsewhere)?", isPresented: $freeing,
                 text: "What it runs on this Mac stops, and the data here is deleted. This cannot be undone.",
                 action: "Remove", typing: "This Mac") { try await home.leaveElsewhere() }
        .dialog(isPresented: $pasteFailed, size: .small) {
            DialogFrame("No link to paste", text: "Copy the link under the code your dashboard shows, then paste it here.") {
                EmptyView()
            } footer: {
                Button("OK") { pasteFailed = false }.buttonStyle(.pill(.primary)).keyboardShortcut(.defaultAction)
            }
        }
    }

    /// The picture follows the page.
    private func turn(from old: MacFirstRun.Page, to now: MacFirstRun.Page) {
        #if DEBUG
        if run.staged != nil { return }
        #endif
        guard run.mark == nil, run.drop == nil else { return }
        switch now {
        case .settingUp: run.watch(home, done: landed)
        case .stopped: run.stopped(home)
        case .choose:
            // Set up while it was watched: `watch` takes it from here.
            if old == .settingUp, home.paired != nil { return }
            run.unwatch()
            run.stage.enter(.welcome)
        default:
            run.unwatch()
            run.stage.enter(.form)
        }
    }

    private func landed(_ installation: Installation) {
        model.select(installation.id)
        if let onDone { onDone() } else { run.land(installation) }
    }

    // MARK: Scenes

    @ViewBuilder
    private func scene(_ plan: MacStagePlan) -> some View {
        let page = page
        switch run.stage.scene {
        case .welcome, .form:
            ZStack {
                Group {
                    switch page {
                    case .choose: choose(plan)
                    case .signIn: signIn(plan, here: false)
                    case .accountOnThisMac: signIn(plan, here: true)
                    case .code: code(plan)
                    case .recovery: recovery(plan)
                    case .lockedOut: lockedOut(plan)
                    case .account: account(plan)
                    case .approve: approve(plan)
                    case .waiting: waiting(plan)
                    case .taken: taken(plan)
                    case .removing:
                        VStack(spacing: 24) {
                            StageTitle("Removing Servera", size: plan.title).rise(0)
                            Spinner(size: 20).foregroundStyle(.fgMuted).rise(1)
                        }
                    case .settingUp, .stopped: EmptyView()
                    }
                }
                .frame(width: plan.column)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured($0, page) }
                .id(page)
                .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.22))))
            }
            .animation(.surface, value: page)
            .position(x: plan.ask.x, y: middle(plan))
            .animation(.surface, value: tall)
            .transition(.opacity.animation(.easeOut(duration: 0.25)))
        case .setup, .stopped:
            MacSetupWords(run: run, home: home, plan: plan) { leave(goesOn: run.stage.scene == .setup) }
                .transition(.opacity.animation(.easeOut(duration: 0.25)))
        default: EmptyView()
        }
    }

    /// A page stands in the middle by its height with nothing wrong on it: words about what is wrong move
    /// only what is under them, as far as the window has room.
    private func middle(_ plan: MacStagePlan) -> CGFloat {
        min(plan.ask.y + (tall - calm) / 2, max(plan.size.height / 2, plan.size.height - 20 - tall / 2))
    }

    private func measured(_ height: CGFloat, _ page: MacFirstRun.Page) {
        if form.troubles.isEmpty || page != measuredPage { calm = height }
        (tall, measuredPage) = (height, page)
        run.stage.content = max(calm, 2 * height - calm)
    }

    @ViewBuilder
    private func choose(_ plan: MacStagePlan) -> some View {
        // The first light comes before the words. In a sheet the person is in already.
        let first = onDone == nil && run.stage.scene == .welcome && !run.greeted, late = first ? 1.5 : 0.1
        VStack(spacing: 0) {
            StageTitle(onDone == nil ? "Welcome to Servera" : "Connect Another", size: plan.words).fixedSize().accessibilityAddTraits(.isHeader).rise(0, after: late)
            if onDone == nil {
                Text("Your apps, on your servers.").type(.title).foregroundStyle(.fgMuted).fixedSize().padding(.top, 8).rise(1, after: late)
            }
            VStack(spacing: 10) {
                // One Mac holds one Servera: once it is connected, there is nothing to offer.
                if home.paired == nil {
                    Button { useThisMac() } label: { Label("Use This Mac", .laptop, size: 18) }
                        .buttonStyle(.pill(.primary, .tall, fill: true))
                        .keyboardShortcut(.defaultAction)
                        .onHover { run.stage.hover($0) }
                        .accessibilityIdentifier("use-this-mac")
                        .rise(2, after: late)
                }
                Button("Connect to an Installation") { go(.signIn) }
                    .buttonStyle(.pill(.secondary, .tall, fill: true))
                    .accessibilityIdentifier("sign-in")
                    .rise(3, after: late)
            }
            .padding(.top, 32)
            if !model.installations.contains(where: \.isDemo) {
                Button("Try the Demo", action: onDemo)
                    .buttonStyle(QuietWord())
                    .accessibilityIdentifier("try-demo")
                    .padding(.top, 18)
                    .rise(4, after: late)
            }
        }
        .onAppear { run.greeted = true }
        .onDisappear { run.stage.hover(false) }
    }

    private func go(_ next: Stage) {
        form.reset()
        stage = next
    }

    private func useThisMac() {
        home.dismissed = false
        if form.email.isEmpty { form.email = home.email }
        go(.thisMac)
        if home.exists, home.status?.installed == true, home.status?.phase == .stopped { Task { _ = await home.setRunning(true) } }
    }

    private func leave(goesOn: Bool = false) {
        if goesOn { home.dismissed = true } else { home.leave() }
        go(.choose)
    }

    // MARK: This Mac

    private func account(_ plan: MacStagePlan) -> some View {
        MacDoorForm(title: "Create Your Account", size: plan.title, form: form, fields: [.email, .newPassword],
                    button: home.running ? "Create Account" : "Set Up This Mac") {
            let (email, password) = (form.email.trimmingCharacters(in: .whitespaces), form.password)
            form.password = ""
            stage = .thisMac
            home.setUp(email: email, password: password)
        } foot: {
            BackWord { leave() }
        }
        .onAppear { if form.email.isEmpty { form.email = home.email } }
    }

    private func approve(_ plan: MacStagePlan) -> some View {
        VStack(spacing: 0) {
            StageTitle("Allow Servera to Run", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader).rise(0)
            Text("Turn it on in Login Items.").type(.subtitle).foregroundStyle(.fgMuted).padding(.top, 10).rise(1)
            Button("Open Login Items") { HostClient.shared.openLoginItems() }
                .buttonStyle(.pill(.primary, .tall))
                .keyboardShortcut(.defaultAction)
                .padding(.top, 28)
                .rise(2)
            BackWord { leave() }.padding(.top, 14).rise(3)
        }
    }

    /// It serves another installation, or did: one that was only taken off that one's list is still here.
    private func taken(_ plan: MacStagePlan) -> some View {
        VStack(spacing: 0) {
            StageTitle("This Mac is in use", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader).rise(0)
            Text("It is a server of \(elsewhere).").type(.subtitle).foregroundStyle(.fgMuted).multilineTextAlignment(.center).padding(.top, 10).rise(1)
            // A try that failed says why.
            if home.status?.phase == .failed, let why = home.status?.detail, !why.isEmpty {
                Text(why).type(.lead).foregroundStyle(.danger).multilineTextAlignment(.center).textSelection(.enabled).padding(.top, 10)
            }
            Button("Remove It…") { freeing = true }
                .buttonStyle(.pill(.primary, .tall))
                .keyboardShortcut(.defaultAction)
                .padding(.top, 28)
                .rise(2)
            BackWord { leave() }.padding(.top, 14).rise(3)
        }
    }

    private var elsewhere: String {
        #if DEBUG
        if let staged = run.staged { return staged.reason }
        #endif
        return home.elsewhere ?? "another Servera"
    }

    /// This Mac's Servera is on its way, or stands still, before its account can be made or signed in to.
    private func waiting(_ plan: MacStagePlan) -> some View {
        var down = [.stopped, .failed].contains(home.status?.phase ?? .none), why = home.status?.phase == .failed ? home.status?.detail : nil
        #if DEBUG
        if let staged = run.staged { (down, why) = (!staged.reason.isEmpty, staged.reason) }
        #endif
        return VStack(spacing: 0) {
            StageTitle(down ? "This Mac is stopped" : "Starting this Mac", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader).rise(0)
            if down {
                if let why { Text(why).type(.lead).foregroundStyle(.fgMuted).multilineTextAlignment(.center).textSelection(.enabled).padding(.top, 10).rise(1) }
                WorkButton("Start", .primary, .tall) { if let failure = await home.setRunning(true) { throw APIError(status: 0, message: failure) } }
                    .padding(.top, 28)
                    .rise(2)
            } else {
                Spinner(size: 20).foregroundStyle(.fgMuted).padding(.top, 28).rise(1)
            }
            HStack(spacing: 8) {
                BackWord { leave() }
                if down { RemoveThisMac(home: home) }
            }
            .padding(.top, 14)
            .rise(3)
        }
    }

    // MARK: An installation there is

    private func signIn(_ plan: MacStagePlan, here: Bool) -> some View {
        MacDoorForm(title: here ? "Sign In to This Mac" : "Sign In to Servera", size: plan.title, form: form,
                    fields: here ? [.email, .password] : [.address, .email, .password], button: "Sign In", offered: onLink) {
            await form.signIn(here: here, home: home, model: model, done: onDone)
        } foot: {
            BackWord { leave() }
            if here {
                RemoveThisMac(home: home)
            } else {
                Button("Paste a Pairing Link", action: paste).buttonStyle(QuietWord())
                    .help("Copy it under the code your dashboard shows for a new device")
            }
        }
    }

    private func code(_ plan: MacStagePlan) -> some View {
        VStack(spacing: 0) {
            StageTitle("Enter Your Code", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader).rise(0)
            Text("Six digits from your authenticator app.").type(.lead).foregroundStyle(.fgMuted).padding(.top, 10).rise(1)
            CodeSlots(code: Bindable(form).code, wrong: !form.troubles.isEmpty, busy: form.busy) { finish() }
                .padding(.top, 28)
                .rise(2)
                .onChange(of: form.code) { if !form.code.isEmpty { form.troubles = [] } }
            // The line keeps its height, so that a wrong code moves nothing.
            Text(form.troubles.first?.text ?? " ").type(.caption).foregroundStyle(.danger).padding(.top, 10)
            HStack(spacing: 8) {
                BackWord { form.back() }
                Button("Use a Recovery Code") { form.turn(recovery: true) }.buttonStyle(QuietWord())
            }
            .padding(.top, 14)
            .rise(3)
        }
    }

    private func recovery(_ plan: MacStagePlan) -> some View {
        MacDoorForm(title: "Use a Recovery Code", size: plan.title, form: form, fields: [.recovery], button: "Sign In") {
            await form.finish(home: home, model: model, done: onDone)
        } foot: {
            BackWord { form.turn(recovery: false) }
            // The command runs on a server that has a terminal; this Mac's own Linux gives none.
            if stage == .signIn { Button("Lost Your Codes?") { form.locked(out: .codes) }.buttonStyle(QuietWord()) }
        }
    }

    /// The way back in: a command for the server, with the account already in it.
    private func lockedOut(_ plan: MacStagePlan) -> some View {
        let codes = form.lost == .codes
        return VStack(spacing: 0) {
            StageTitle(codes ? "Lost Your Codes?" : "Reset Your Password", size: plan.title).fixedSize().accessibilityAddTraits(.isHeader).rise(0)
            Text("Run this on the server, or ask\nsomeone who can. \(codes ? "It turns two-step sign-in off." : "It prints a new one.")")
                .type(.lead).lineSpacing(3).foregroundStyle(.fgMuted).multilineTextAlignment(.center).fixedSize().padding(.top, 10).rise(1)
            // Broken between its words, not at the hyphens in them.
            Text(form.command.replacingOccurrences(of: "-", with: "\u{2011}")).type(.caption, mono: true).lineSpacing(4).foregroundStyle(.fg)
                .accessibilityLabel(form.command)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.field, in: .rect(cornerRadius: Corner.card, style: .continuous))
                .padding(.top, 28)
                .rise(2)
            WorkButton("Copy Command", .primary, .tall, fill: true, done: "Copied") { Clipboard.copy(form.command) }
                .keyboardShortcut(.defaultAction)
                .padding(.top, 20)
                .rise(3)
            BackWord("Back to Sign In") { form.back() }.padding(.top, 14).rise(4)
        }
    }

    private func finish() {
        form.send { await form.finish(home: home, model: model, done: onDone) }
    }

    private func paste() {
        let pasted = UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString
        if let text = pasted, let link = PairingLink(text: text) { onLink(link) } else { pasteFailed = true }
    }
}

/// Another installation beside this one, in a sheet over whatever is there.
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
        }, onDone: close)
        // The smallest window holds it.
        .frame(width: 720, height: 500)
        .overlay(alignment: .topTrailing) {
            IconButton(.x, "Close", size: 20, action: close).keyboardShortcut(.cancelAction).padding(12)
        }
    }
}
