import SwiftUI
import UniformTypeIdentifiers

/// A Docker Compose file, and beside it the project it becomes, or the services `into` gets. The file is
/// pasted, chosen, dropped anywhere, or fetched when it is only a link. A phone shows one of the two.
struct ComposeImportPage: View {
    let into: UUID?
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model

    var body: some View {
        ComposeImportView(work: inHand ?? ComposeImport(client: model.installation.client(), into: into, content: route.compose ?? ""))
            .onAppear { route.compose = nil; ComposeImport.aside = nil }
    }

    private var inHand: ComposeImport? {
        guard route.compose == nil, let work = route.work as? ComposeImport ?? ComposeImport.aside, work.into == into else { return nil }
        return work
    }
}

private struct ComposeImportView: View {
    @State private var work: ComposeImport
    @State private var showing = Side.file
    @State private var choosing = false
    #if os(iOS)
    /// There is something to paste.
    @State private var pastes = false
    #endif
    @State private var opened: Opened?
    @State private var returned = 0
    @State private var hand = ComposeEditorHand()
    @State private var over = false
    @State private var value: String?
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still

    private enum Side { case file, map }
    private struct Opened: Identifiable { let id: String }
    private struct Asked: Equatable { let request: ComposeRequest; let returned: Int }

    init(work: ComposeImport) {
        _work = State(initialValue: work)
        _showing = State(initialValue: work.isEmpty ? .file : .map)
    }

    var body: some View {
        page
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.yaml]) { if case .success(let url) = $0 { _ = take(url) } }
            .dropDestination(for: URL.self) { urls, _ in urls.first.map(take) ?? false } isTargeted: { over = $0 }
            .dialog(item: $opened, size: .large) { PlannedServiceDialog(work: work, name: $0.id, sources: lookUpSources) }
            .task(id: Asked(request: work.request, returned: returned)) { await work.read(again: work.missesImage) }
            .onChange(of: phase) { if phase == .active, work.missesImage { returned += 1 } }
            // The map comes first, unless the file has to be mended.
            .onChange(of: work.problem != nil) { _, trouble in if trouble { show(.file) } }
            #if os(macOS)
            // A finger's keyboard would cover the page before anything was read.
            .onAppear { DispatchQueue.main.async { hand.focus() } }
            // Pasted anywhere, it is the file.
            .background { Color.clear.macKey(9, modifiers: .command) { if let text = NSPasteboard.general.string(forType: .string), !text.isBlank { work.replace(text) } } }
            #endif
            .onAppear { route.work = work }
            // A file in hand is kept nowhere else.
            .onChange(of: work.isEmpty, initial: true) { route.escape = work.isEmpty ? nil : {} }
            .onDisappear { route.escape = nil }
    }

    @ViewBuilder
    private var page: some View {
        if wide {
            GeometryReader { geo in
                let size = geo.size, side = min(max(size.width * 0.38, 340), 560), begun = work.begun
                ZStack(alignment: .topLeading) {
                    if begun {
                        map(room: EdgeInsets(top: geo.safeAreaInsets.top + 24, leading: size.width * 0.03, bottom: 96, trailing: size.width * 0.03))
                            .ignoresSafeArea()
                            .overlay(alignment: .bottom) { pill.padding(.bottom, 24) }
                            .padding(.leading, side + 16)
                            .transition(.opacity)
                    }
                    // Until there is a file it is all the page asks for; it makes room for the map once it is read.
                    file(height: size.height)
                        .geometryGroup()
                        .frame(width: begun ? side : min(640, size.width - 32), height: begun ? size.height - 32 : min(size.height * 0.6, 400))
                        .offset(x: begun ? 16 : max(16, (size.width - 640) / 2), y: begun ? 16 : 40 + size.height * 0.04)
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .animation(still ? nil : .travel, value: begun)
            }
            .background { Rectangle().fill(.bg).ignoresSafeArea() }
        } else {
            VStack(spacing: 0) {
                ImportHead(close: leave) {
                    ZStack {
                        if !work.begun {
                            Text("Compose File").type(.subtitle, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                        } else {
                            Segmented("Show", selection: $showing, options: [(.file, "File"), (.map, "Map")])
                        }
                    }
                    .transition(.opacity)
                    .animation(.surface, value: work.begun)
                }
                GeometryReader { geo in
                    ZStack {
                        if showing == .file {
                            file(height: geo.size.height).padding(.horizontal, 16).padding(.bottom, 8).transition(.opacity)
                        } else {
                            map(room: EdgeInsets(top: 24, leading: 0, bottom: 24, trailing: 0)).transition(.opacity)
                        }
                    }
                    .animation(.surface, value: showing)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { foot }
            }
            .background { Rectangle().fill(.bg).ignoresSafeArea() }
            .modifier(ToastLayer())
            // A file in hand is kept nowhere else.
            .interactiveDismissDisabled(!work.isEmpty)
        }
    }

    // MARK: The file

    private func file(height: CGFloat) -> some View {
        VStack(spacing: 12) {
            if !wide { values(height) }
            VStack(spacing: 0) {
                ComposeEditor(text: work.content, problemLine: work.problem?.line, hand: hand) { text, whole in
                    let empty = work.isEmpty
                    work.type(text, whole: whole)
                    if whole, empty { show(.map) }
                } leave: {
                    if work.isEmpty { leave() } else { hand.release() }
                }
                .overlay(alignment: .topLeading) { if work.content.isEmpty { starts } }
                ForEach((wide ? work.problem.map { [$0] } ?? [] : []) + work.remarks) { remark in
                    Hairline()
                    said(remark).padding(.horizontal, 20).padding(.vertical, 10).frame(minHeight: Size.row)
                }
            }
            .onPane()
            .overlay { if over { RoundedRectangle(cornerRadius: Corner.card, style: .continuous).strokeBorder(.fg, lineWidth: 1.5) } }
            .animation(.surface, value: over)
            if wide { values(height) }
        }
    }

    /// What is to be said about the file, in one sentence: pressing it leads to the line.
    @ViewBuilder
    private func said(_ remark: ComposeRemark) -> some View {
        let text = Text(remark.text).type(.body).foregroundStyle(remark == work.problem ? .danger : .fgMuted)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: wide || showing == .file && remark != work.problem ? .infinity : nil, alignment: .leading)
        if remark.again {
            HStack(spacing: 12) {
                text
                WorkButton("Try Again", .secondary, .small) { await work.read(again: true) }.fixedSize()
            }
        } else if let line = remark.line {
            Button { lead(to: line) } label: { text.contentShape(.rect) }.buttonStyle(.plain).accessibilityHint("Shows the line").accessibilityIdentifier("remark")
        } else { text }
    }

    @ViewBuilder
    private func values(_ height: CGFloat) -> some View {
        if !work.variables.isEmpty {
            ComposeValuesPane(variables: work.variables, typed: $work.typed, asked: work.asked, focus: $value, tallest: max(height * (wide ? 0.6 : 0.45), 120))
                .onSubmit(press)
                .environment(\.pressReturn, press)
                .transition(.opacity)
        }
    }

    /// What is asked for, and the other ways to it, while there is no file.
    private var starts: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Paste a Compose file, or a link to one").type(.body).foregroundStyle(.fgMuted)
                .fixedSize(horizontal: false, vertical: true)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            #if os(iOS)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    choose
                    if pastes {
                        // Its words are white whatever it stands on.
                        PasteButton(payloadType: String.self) { texts in Task { @MainActor in if let text = texts.first { work.replace(text); show(.map) } } }
                            .buttonBorderShape(.capsule).labelStyle(.titleOnly).tint((scheme == .dark ? Ink.surface3 : .fg).color())
                    }
                    if wide || !pastes { example }
                }
                if pastes, !wide { example.padding(.leading, -18) }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .onAppear { pastes = UIPasteboard.general.hasStrings }
            .onChange(of: phase) { pastes = UIPasteboard.general.hasStrings }
            #else
            HStack(spacing: 8) { choose; example }
            #endif
        }
        .padding(.horizontal, 20)
        .padding(.top, 15)
    }

    private var choose: some View { Button("Choose File…") { choosing = true }.buttonStyle(.pill()) }
    private var example: some View { Button("Try an Example") { work.replace(ComposeImport.example); show(.map) }.buttonStyle(.pill(.ghost)) }

    // MARK: The map

    private func map(room: EdgeInsets) -> some View {
        let trouble = work.problem != nil
        return ZStack {
            PlanMap(services: work.services, positions: work.preview?.positions ?? [:], room: room) { opened = Opened(id: $0) }
                // A veil: seen through, a card would show the shadow it stands on.
                .overlay { Rectangle().fill(.bg).opacity(trouble ? 0.6 : 0).allowsHitTesting(false).animation(.surface, value: trouble) }
                .disabled(trouble || opened != nil)
                .allowsHitTesting(!trouble)
            if work.reading, work.preview == nil { Waiting() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What the file becomes")
    }

    @ViewBuilder
    private var pill: some View {
        ZStack {
            if !work.services.isEmpty {
                ImportPill(name: work.into == nil ? $work.name : nil, project: work.into.flatMap { model.project($0)?.name } ?? work.projectName,
                           action: "Import \(Format.plural(work.services.count, "Service"))", ready: work.problem == nil,
                           allowed: session.user == nil || session.role != "viewer", run: work.pressed, press: press)
            }
        }
        .animation(.panel, value: work.services.isEmpty)
    }

    @ViewBuilder
    private var foot: some View {
        ZStack {
            if let problem = work.problem {
                said(problem)
                    .padding(.leading, 20).padding(.trailing, problem.again ? 6 : 20).padding(.vertical, problem.again ? 6 : 12).frame(minHeight: 44)
                .glass(in: .rect(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 16)
                .transition(.opacity)
            } else {
                pill
            }
        }
        .animation(.surface, value: work.problem)
        .padding(.bottom, 8)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
    }

    // MARK: Doing

    private func show(_ side: Side) { showing = side }

    private func lead(to line: Int) {
        show(.file)
        DispatchQueue.main.async { hand.show(line: line) }
    }

    private func take(_ url: URL) -> Bool {
        do {
            work.replace(try ComposeImport.read(url))
            show(.map)
            return true
        } catch { toasts.fail(error); return false }
    }

    private func leave() { route.farther() }

    /// A private image gets its registry in Settings, and the file waits meanwhile.
    private func lookUpSources() {
        ComposeImport.aside = work
        opened = nil
        route.open(settings: .sources)
    }

    private func press() {
        guard work.problem == nil, !work.services.isEmpty, session.role != "viewer" else { return }
        work.pressed.start {
            if work.unanswered.isEmpty, let made = try await work.run(workspace: session.workspace?.id) { return await arrive(at: made) }
            guard work.problem == nil, let first = work.unanswered.first else { return }
            work.asked = true
            show(.file)
            DispatchQueue.main.async { value = first.name }
        }
    }

    private func arrive(at made: HomeCreated) async {
        route.escape = nil
        guard work.into != nil else { await model.load(); route.arrive(at: made); return }
        await model.open(made.projectID).loadServices()
        route.go { p in
            p.page = nil
            p.leaveService()
            if p.project != made.projectID { p.leaveProject(); p.project = made.projectID }
            p.projectPlace = .services
        }
    }
}
