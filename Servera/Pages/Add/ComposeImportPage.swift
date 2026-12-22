import SwiftUI
import UniformTypeIdentifiers

/// A Docker Compose file, and beside it the project it becomes, or the services `into` gets. The file is
/// pasted, chosen, dropped anywhere, or fetched when it is only a link. A phone shows one of the two.
struct ComposeImportPage: View {
    let into: UUID?
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model

    var body: some View {
        ComposeImportView(aside: route.compose == nil && ComposeImport.aside?.into == into ? ComposeImport.aside : nil,
                          new: ComposeImport(client: model.installation.client(), into: into, content: route.compose ?? ""))
            .onAppear { route.compose = nil; ComposeImport.aside = nil }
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
    @FocusState private var value: String?
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @Environment(\.scenePhase) private var phase

    private enum Side { case file, map }
    private struct Opened: Identifiable { let id: String }
    private struct Asked: Equatable { let request: ComposeRequest; let returned: Int }

    init(aside: ComposeImport?, new: ComposeImport) {
        let work = aside ?? new
        _work = State(initialValue: work)
        _showing = State(initialValue: work.isEmpty ? .file : .map)
    }

    var body: some View {
        page
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.yaml]) { if case .success(let url) = $0 { _ = take(url) } }
            .dropDestination(for: URL.self) { urls, _ in urls.first.map(take) ?? false } isTargeted: { over = $0 }
            .dialog(item: $opened, size: .large) { PlannedServiceDialog(work: work, name: $0.id, sources: lookUpSources) }
            .task(id: Asked(request: work.request, returned: returned)) { await work.read(again: returned > 0 && work.missesImage) }
            .onChange(of: phase) { if phase == .active, work.missesImage { returned += 1 } }
            // The map comes first, unless the file has to be mended.
            .onChange(of: work.problem != nil) { _, trouble in if trouble { show(.file) } }
            .onAppear {
                #if os(macOS)
                // A finger's keyboard would cover the page before anything was read.
                DispatchQueue.main.async { hand.focus() }
                #endif
            }
    }

    @ViewBuilder
    private var page: some View {
        if wide {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    file(height: geo.size.height)
                        .padding([.leading, .vertical], 16)
                        .frame(width: min(max(geo.size.width * 0.38, 340), 560))
                    map(room: EdgeInsets(top: geo.safeAreaInsets.top + 24, leading: 0, bottom: 96, trailing: 0))
                        .ignoresSafeArea()
                        .overlay(alignment: .bottom) { pill.padding(.bottom, 24) }
                }
            }
            .background { Rectangle().fill(.bg).ignoresSafeArea() }
        } else {
            VStack(spacing: 0) {
                ImportHead(close: leave) {
                    ZStack {
                        if work.isEmpty {
                            Text("Compose File").type(.subtitle, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                        } else {
                            Segmented("Show", selection: $showing, options: [(.file, "File"), (.map, "Map")])
                        }
                    }
                    .transition(.opacity)
                    .animation(.surface, value: work.isEmpty)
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
                    Button { line(remark) } label: {
                        Text(remark.text).type(.body).foregroundStyle(remark == work.problem ? .danger : .fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: Size.row - 20, alignment: .leading)
                            .padding(.horizontal, 20).padding(.vertical, 10)
                            .contentShape(.rect)
                    }
                    .buttonStyle(RemarkPress())
                    .disabled(remark.line == nil)
                    .accessibilityIdentifier("remark")
                }
            }
            .onPane()
            .overlay { if over { RoundedRectangle(cornerRadius: Corner.card, style: .continuous).strokeBorder(.fg, lineWidth: 1.5) } }
            .animation(.surface, value: over)
            if wide { values(height) }
        }
    }

    @ViewBuilder
    private func values(_ height: CGFloat) -> some View {
        if !work.variables.isEmpty {
            ComposeValuesPane(variables: work.variables, typed: $work.typed, asked: work.asked, focus: $value, tallest: max(height * 0.45, 120))
                .transition(.opacity)
        }
    }

    /// The other ways to a file, while there is none.
    private var starts: some View {
        Group {
            #if os(iOS)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    choose
                    if pastes {
                        PasteButton(payloadType: String.self) { texts in Task { @MainActor in if let text = texts.first { work.replace(text); show(.map) } } }
                            .buttonBorderShape(.capsule).labelStyle(.titleOnly).tint(Ink.fg.color())
                    } else { example }
                }
                if pastes { example.padding(.leading, -18) }
            }
            .onAppear { pastes = UIPasteboard.general.hasStrings }
            .onChange(of: phase) { pastes = UIPasteboard.general.hasStrings }
            #else
            HStack(spacing: 8) { choose; example }
            #endif
        }
        .padding(.leading, 20)
        .padding(.top, 52)
    }

    private var choose: some View { Button("Choose File…") { choosing = true }.buttonStyle(.pill()) }
    private var example: some View { Button("Try an Example") { work.replace(ComposeImport.example); show(.map) }.buttonStyle(.pill(.ghost)) }

    // MARK: The map

    private func map(room: EdgeInsets) -> some View {
        let trouble = work.problem != nil
        return ZStack {
            PlanMap(services: work.services, positions: work.preview?.positions ?? [:], room: room) { opened = Opened(id: $0) }
                .opacity(trouble ? 0.4 : 1)
                .animation(.surface, value: trouble)
                .disabled(trouble)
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
                           allowed: session.user == nil || session.role != "viewer", press: press)
            }
        }
        .animation(.panel, value: work.services.isEmpty)
    }

    @ViewBuilder
    private var foot: some View {
        ZStack {
            if let problem = work.problem {
                Button { line(problem) } label: {
                    Text(problem.text).type(.body).foregroundStyle(.danger).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20).padding(.vertical, 12).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .glass(in: .rect(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 16)
                .transition(.opacity)
                .accessibilityIdentifier("remark")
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

    private func line(_ remark: ComposeRemark) {
        guard let line = remark.line else { return }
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

    private func press() async throws {
        guard work.problem == nil, !work.services.isEmpty, session.role != "viewer" else { return }
        if work.unanswered.isEmpty, let made = try await work.run(workspace: session.workspace?.id) {
            guard work.into != nil else { await model.load(); route.arrive(at: made); return }
            await model.open(made.projectID).loadServices()
            route.go { p in
                p.page = nil
                p.leaveService()
                if p.project != made.projectID { p.leaveProject(); p.project = made.projectID }
                p.projectPlace = .services
            }
            return
        }
        guard let first = work.unanswered.first else { return }
        work.asked = true
        show(.file)
        DispatchQueue.main.async { value = first.name }
    }
}

/// A sentence about the file: pressing it leads to its line.
private struct RemarkPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background { if configuration.isPressed { Rectangle().fill(.surface2) } }
    }
}
