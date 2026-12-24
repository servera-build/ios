import SwiftUI
import UniformTypeIdentifiers

/// Add, wherever it stands (docs/design.md, "Add"): the field, and under it a list that keeps its size
/// from the first question to the last. What it stands on is its host's.
struct AddSurface: View {
    var project: ProjectModel?
    /// The step it opens on, by the name of its choice.
    var start: String?
    /// Something was made, or the work went on elsewhere.
    var done: () -> Void = {}
    /// Escape, with nothing left to go back from.
    var leave: () -> Void = {}
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @State private var add: AddModel?

    /// The header, and twelve rows.
    static let height: CGFloat = 64 + 536

    var body: some View {
        ZStack {
            if !mayAdd {
                Text(project == nil ? "You can look at this workspace, but not add to it" : "You can look at this project, but not add to it")
                    .type(.lead).foregroundStyle(.fgMuted).multilineTextAlignment(.center)
                    .padding(.horizontal, 24).padding(.vertical, 40)
                    .frame(maxWidth: .infinity)
            } else if let add {
                AddQuestions(add: add, leave: leave)
            } else {
                Color.clear.frame(minHeight: 200, idealHeight: Self.height, maxHeight: Self.height)
            }
        }
        .onAppear {
            guard add == nil else { return }
            // Another view of the same one: a phone was folded or turned, a window became narrow.
            let place = place, kept = route.begun[place]
            let made = kept ?? AddModel(project: project, session: session, model: model, route: route, toasts: toasts, done: done)
            made.done = { route.begun[place] = nil; done() }
            route.begun[place] = made
            add = made
            guard kept == nil else { return }
            made.begin(start)
            #if DEBUG
            made.begins()
            #endif
        }
    }

    /// Where it stands: a page of its own, over a project, or in an empty one.
    private var place: String { route.place.page != nil ? "page" : route.adding != nil ? "add" : "here" }

    private var mayAdd: Bool { Self.mayAdd(project, session, model) }

    /// Everyone but a viewer adds things.
    static func mayAdd(_ project: ProjectModel?, _ session: Session, _ model: InstallationModel) -> Bool {
        let of = project.flatMap { p in session.workspaces.first { $0.id == model.project(p.id)?.workspaceId } }
        return (of ?? session.workspace)?.role != "viewer"
    }
}

#if DEBUG
private extension AddModel {
    /// For pictures without a hand on it: `-addStep database` opens on a step, `-addText "postgres 16"`
    /// has something typed, `-addEnter YES` presses Return, and `-addKeyboard YES` brings a phone's keyboard.
    func begins() {
        let given = UserDefaults.standard
        begin(given.string(forKey: "addStep"))
        if let text = given.string(forKey: "addText") { write(text) }
        if given.bool(forKey: "addEnter") { enter() }
        if given.bool(forKey: "addKeyboard") { Task { try? await Task.sleep(for: .seconds(1)); focuses += 1 } }
    }
}
#endif

private struct AddQuestions: View {
    @Bindable var add: AddModel
    let leave: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size
    @State private var covered: CGFloat = 0

    var body: some View {
        let view = add.view
        VStack(spacing: 0) {
            header(view)
            ZStack {
                VStack(spacing: 0) {
                    if let note = view.note {
                        Text(note.text).type(.body).lineSpacing(3).foregroundStyle(note.bad ? .danger : .fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 54).padding(.trailing, 20).padding(.top, 2).padding(.bottom, 10)
                    }
                    HStack(spacing: 0) {
                        let beside = wide && view.templates != nil
                        AddList(add: add, view: view, beside: beside)
                            // Beside the card of the row in view it takes a little less than half.
                            .frame(maxWidth: beside ? 294 : .infinity)
                        if beside {
                            ZStack {
                                if let id = add.current(view)?.id, let template = view.templates?.first(where: { $0.key == id }) { AddTemplateCard(template: template) }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .id(add.frame.id)
                .transition(.asymmetric(insertion: still ? .opacity : .scale(scale: add.way == .farther ? 1.015 : 0.985).combined(with: .opacity), removal: .identity))
            }
            .padding(.bottom, covered)
            .frame(minHeight: 160, idealHeight: AddSurface.height - 64, maxHeight: !wide && size > .xxLarge ? .infinity : AddSurface.height - 64)
        }
        .overlay(alignment: .top) { if view.agent { AgentEdge() } }
        .modifier(AboveKeyboard(covered: $covered))
        .task(id: add.workspace?.id) { await add.run() }
        .task {
            async let folders: Void = add.model.askFolders()
            async let dokploy: Void = add.model.askDokploy()
            _ = await (folders, dokploy)
        }
        .onChange(of: view.items.first?.id) { add.answerEarly() }
        .onChange(of: phase) { if phase == .active { Task { await add.returned() } } }
        .onAppear { add.openURL = { openURL($0) } }
        .fileImporter(isPresented: $add.choosingFile, allowedContentTypes: [.yaml, .plainText, .text]) { if case .success(let url) = $0 { add.chose(file: url) } }
        // One view asks for one kind of thing.
        .background { Color.clear.fileImporter(isPresented: $add.choosingFolder, allowedContentTypes: UTType.folders) { if case .success(let url) = $0 { add.chose(folder: url) } } }
        .dialog(isPresented: $add.naming, size: .small) { NameProjectDialog(add: add) }
        .dialog(item: $add.asking) { AskedValuesDialog(add: add, template: $0) }
        .dialog(item: $add.deleting, size: .small) { template in
            DeleteTemplateDialog(template: template) { if let workspace = add.workspace { try await add.shelf.delete(template, from: workspace.id) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("add")
    }

    // MARK: The field

    private func header(_ view: AddView) -> some View {
        HStack(spacing: 14) {
            ZStack {
                if add.isFirst {
                    Icon(.plus, size: 20).foregroundStyle(.fgSubtle).accessibilityHidden(true)
                } else {
                    IconButton(.chevronLeft, "Back", size: 20) { add.back() }
                }
            }
            .frame(width: 20, height: 20)
            ZStack(alignment: .leading) {
                if add.isEmpty {
                    Text(view.ask).type(wide ? .title : .subtitle, .regular).foregroundStyle(.fgSubtle).lineLimit(1).minimumScaleFactor(0.6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .id(view.ask)
                        .transition(.asymmetric(insertion: still ? .opacity : .offset(y: 3).combined(with: .opacity), removal: .identity))
                }
                AddField(label: view.ask, text: shown, secret: view.secret, focuses: add.focuses, write: write, paste: { add.paste($0, into: $1, $2) }, key: key)
                    // The Mac has a field of its own for what is not shown.
                    .id(view.secret && !AddModel.touches)
            }
            .frame(maxHeight: .infinity)
            #if os(iOS)
            if add.isEmpty { AddPaste(step: add.frame.step) { add.paste($0, into: "", "") } }
            #endif
            if view.call { MethodMenu(method: $add.method) { if !AddModel.touches { add.focuses += 1 } } }
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(height: 64)
    }

    /// A file stands in the field as what it is.
    private var shown: String {
        guard let file = add.frame.file else { return add.frame.text }
        let lines = file.trimmed.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        return "A Compose file of \(lines) \(lines == 1 ? "line" : "lines")"
    }

    private func write(_ text: String) {
        guard add.frame.file != nil else { return add.write(text) }
        // The first key over a file takes its place.
        let added = text.hasPrefix(shown) ? String(text.dropFirst(shown.count)) : ""
        add.write(added)
    }

    private func key(_ key: AddField.Key) -> Bool {
        switch key {
        case .move(let move): add.move(move)
        case .enter: add.enter()
        case .escape: if !add.back() { leave() }
        case .eraseNothing: return !add.isFirst && add.isEmpty && add.back()
        }
        return true
    }
}

/// How the URL in the field is called, at the field's end.
private struct MethodMenu: View {
    @Binding var method: String
    /// The keyboard goes on from here.
    let closed: () -> Void

    var body: some View {
        Menu {
            ForEach(AddRequest.methods, id: \.self) { one in
                Toggle(one, isOn: chosen(one == method) {
                    method = one
                    closed()
                })
            }
        } label: {
            HStack(spacing: 6) {
                Text(method).type(.body, .medium).foregroundStyle(.fgMuted)
                Icon(.chevronDown, size: 16).foregroundStyle(.fgSubtle)
            }
            .padding(.horizontal, 12)
            #if os(macOS)
            .frame(height: 36)
            #else
            .frame(height: 44)
            #endif
            .contentShape(.capsule)
        }
        .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(QuietRound()).fixedSize()
        .padding(.trailing, -8)
        .transition(.opacity)
        .accessibilityLabel("Method: \(method)")
    }
}

/// The template in view: what it is for, its licence and where it comes from.
private struct AddTemplateCard: View {
    let template: AddTemplate

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TemplateMark(icon: template.icon, size: 56)
                Text(template.name).type(.title, .semibold).foregroundStyle(.fg).padding(.top, 20)
                Text(template.description).type(.body).lineSpacing(4).foregroundStyle(.fgMuted).padding(.top, 6)
                VStack(alignment: .leading, spacing: 4) {
                    if let saved = template.saved, !saved.description.isEmpty { Text(saved.parts) }
                    if let license = template.license { Text(license) }
                    if let website = template.website, let url = URL(string: website) {
                        Link(destination: url) { Text(Self.short(website)) }.buttonStyle(.plain)
                    }
                }
                .type(.caption).foregroundStyle(.fgSubtle).padding(.top, 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
    }

    private static func short(_ address: String) -> String {
        var text = address
        for start in ["https://", "http://", "www."] where text.hasPrefix(start) { text.removeFirst(start.count) }
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }
}

/// The edge of what works with an agent.
private struct AgentEdge: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = (scheme == .dark ? [0x9D8CFF, 0xD99BFF, 0x5FD4E6] : [0x7C5CFF, 0xC86BFA, 0x22B8CF] as [UInt32]).map { Shade($0).color }
        LinearGradient(colors: [.clear] + colors + [.clear], startPoint: .leading, endPoint: .trailing)
            .frame(height: 1)
            .padding(.horizontal, 18)
            .accessibilityHidden(true)
    }
}

/// How much of it the keyboard covers, where its page does not move for the keyboard.
private struct AboveKeyboard: ViewModifier {
    @Binding var covered: CGFloat
    #if os(iOS)
    @State private var bottom: CGFloat = 0
    @State private var keyboard: CGFloat = .infinity

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom = $0; settle() }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                keyboard = frame.minY
                withAnimation(.panel) { settle() }
            }
    }

    private func settle() { covered = max(0, min(bottom - keyboard, AddSurface.height - 64 - 160)) }
    #else
    func body(content: Content) -> some View { content }
    #endif
}

#if os(iOS)
/// Offers what is on the pasteboard, the system's way: it is read only when this is pressed. Shown
/// when there is an address there, or where nothing but a paste is asked for.
private struct AddPaste: View {
    let step: AddStep
    let take: (String) -> Void
    @State private var offers = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            if offers {
                PasteButton(payloadType: String.self) { texts in if let text = texts.first { Task { @MainActor in take(text) } } }
                    .labelStyle(.titleOnly)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .tint(Ink.accent.color())
            }
        }
        .task(id: phase) { await look() }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in Task { await look() } }
    }

    private var anything: Bool {
        switch step {
        case .token, .compose: true
        default: false
        }
    }

    private var addresses: Bool {
        switch step {
        case .start, .git, .unread, .cron, .url, .image: true
        default: false
        }
    }

    private func look() async {
        let board = UIPasteboard.general
        guard board.hasStrings || board.hasURLs else { return offers = false }
        if anything { return offers = true }
        guard addresses else { return offers = false }
        let found = try? await board.detectedPatterns(for: [\.probableWebURL])
        offers = found?.isEmpty == false
    }
}
#endif
