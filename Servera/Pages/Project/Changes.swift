import SwiftUI

/// Saved, not live yet (docs/design.md, "Changes"): one pill at the foot, in the same place on the
/// map and in a service, where it is for that service alone. It says how many changes wait, and has
/// the two things to do about them.
struct ChangesPill: View {
    let project: ProjectModel
    /// Inside a service, only its own.
    var only: UUID?
    /// The last count that was known, while a newer one is on its way, and while the pill leaves.
    @State private var count: Int?
    @State private var reviewing = false
    @State private var working = false
    @State private var problems: [String] = []
    /// Where it was a moment ago: the end of a double click on it is not for what lies under it.
    @State private var guards = false
    @State private var size = CGSize.zero
    @State private var id = UUID()
    /// The keyboard is up: over it the pill would cover the field that is typed in, so it waits behind it, as the pill of places does.
    @State private var typing = false
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts

    /// Something lies over what the pill is about.
    private var hidden: Bool {
        let place = route.place
        return only == nil ? place.near != nil : place.terminal || place.deployment != nil
    }

    private var waiting: [CanvasService] { project.changed.filter { only == nil || $0.id == only } }

    /// Changed, and never deployed: nothing says how much is different.
    private var idle: [CanvasService] { waiting.isEmpty ? project.undeployed.filter { only == nil || $0.id == only } : [] }

    /// What just failed as it is would fail again: the next edit brings Deploy back, and Review has it still.
    private var mayDeploy: Bool { session.reads(project) && (waiting.isEmpty || waiting.contains { $0.justFailed != true }) }

    /// Nil while nothing waits, or how much is not known yet.
    private var says: String? {
        if hidden || typing { return nil }
        if !idle.isEmpty { return "Not deployed yet" }
        guard !waiting.isEmpty, let count else { return nil }
        return Format.plural(count, "change")
    }

    var body: some View {
        let waiting = waiting, says = says
        ZStack {
            if guards { Color.clear.frame(width: size.width, height: size.height).contentShape(.capsule).onTapGesture {}.accessibilityHidden(true) }
            if let says {
                pill(says, idle.isEmpty ? waiting : idle)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .transition(.asymmetric(insertion: .offset(y: 12).combined(with: .opacity).animation(.panel), removal: .offset(y: 8).combined(with: .opacity).animation(.leave)))
            }
        }
        .animation(.panel, value: says == nil)
        .onChange(of: says == nil ? nil : size.height, initial: true) { _, height in toasts.pill(id, shows: height) }
        .onDisappear { toasts.pill(id, shows: nil) }
        .task(id: says == nil) {
            guard says == nil, size != .zero else { guards = false; return }
            guards = true
            try? await Task.sleep(for: .seconds(Motion.doubleClick))
            guards = false
        }
        .task(id: waiting.map { Told(id: $0.id, changes: $0.pending) }) { await read(waiting) }
        .onKeyboard { typing = $0 }
        // The forms of a service say when they saved something.
        .onReceive(NotificationCenter.default.publisher(for: SvcEvents.changed)) { _ in
            if let only { project.edited.insert(only) }
            Task { await project.loadServices() }
        }
        .dialog(isPresented: $reviewing, size: .large) { ReviewChanges(project: project, only: only, deployed: arrive) }
        #if DEBUG
        .onChange(of: count == nil) { _, none in if !none, !hidden, UserDefaults.standard.string(forKey: "show") == "review" { reviewing = true } }
        #endif
    }

    private struct Told: Equatable { let id: UUID; let changes: Int }

    private func pill(_ says: String, _ waiting: [CanvasService]) -> some View {
        HStack(spacing: 4) {
            Dot(.change)
            Text(says).type(.body, .medium).monospacedDigit().foregroundStyle(.fg).lineLimit(1)
                .padding(.leading, 6).padding(.trailing, 12)
                .contentTransition(.numericText())
                .animation(.surface, value: says)
            if idle.isEmpty { Button("Review") { review() }.buttonStyle(.pill(.ghost, .small)).accessibilityIdentifier("pending-review") }
            if mayDeploy { deployButton(waiting) }
        }
        .padding(.leading, 20)
        .padding([.trailing, .vertical], 6)
        .glass()
        // Like the system's own bars, it grows only as far as its words fit beside each other.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
    }

    private func deployButton(_ waiting: [CanvasService]) -> some View {
        Button { deploy(waiting) } label: {
            // Its word makes room for the wait, so the pill keeps its width.
            Text("Deploy").opacity(working ? 0 : 1).overlay { if working { Spinner(size: 14) } }
        }
        .buttonStyle(.pill(.primary, .small))
        .disabled(working)
        .environment(\.isWorking, working)
        .accessibilityIdentifier("pending-deploy")
        .popover(isPresented: Binding(get: { !problems.isEmpty }, set: { if !$0 { problems = [] } }), arrowEdge: .top) {
            ProblemLines(says: problems)
                .padding(.horizontal, 20).padding(.vertical, 16)
                .frame(width: 300)
                .fixedSize(horizontal: false, vertical: true)
                .presentationCompactAdaptation(.popover)
        }
        #if os(macOS)
        .help("Deploy ⇧↵")
        .macKey(36, modifiers: .shift) { deploy(waiting) }
        #else
        .keyboardShortcut(.return, modifiers: .shift)
        #endif
    }

    // MARK: How many

    /// Counted as Review lists them: a shared variable is one change, whoever uses it. Until the list
    /// has an edit the map already knows of, the last count stays; without a list it is the map's.
    private func read(_ waiting: [CanvasService]) async {
        guard !waiting.isEmpty else { count = nil; return }
        for wait in [0, 0.6, 2] {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            if Task.isCancelled { return }
            do {
                let list = try await WaitingList.of(project)
                let inStep = list.isInStep(with: waiting)
                if inStep || wait == 2 {
                    let listed = Review((list.services ?? []).filter { entry in waiting.contains { $0.id == entry.service.id } }).count
                    count = listed > 0 ? listed : waiting.reduce(0) { $0 + $1.pending }
                    return
                }
            } catch is CancellationError { return } catch {
                if Task.isCancelled { return }
                count = waiting.reduce(0) { $0 + $1.pending }
                return
            }
        }
    }

    // MARK: Deploying

    /// The list has what was being typed too: Deploy takes it along.
    private func review() {
        Task {
            await Saving.done()
            reviewing = true
        }
    }

    private func deploy(_ waiting: [CanvasService]) {
        guard !working, !waiting.isEmpty else { return }
        working = true
        problems = []
        Task {
            let result = await project.deployChanges(of: waiting.map(\.id), note: nil)
            working = false
            problems = result.problems
            if result.started { arrive() }
        }
    }

    /// From inside a service its deployments are where the work is seen.
    private func arrive() {
        guard let only, route.place.service == only, let item = project.item(only), ServicePlace.of(item).contains(.deployments) else { return }
        route.go { $0.servicePlace = .deployments; $0.section = nil }
    }
}

extension ProjectModel {
    /// Deploys what waits in these services, and says what did not start.
    func deployChanges(of services: [UUID], note: String?) async -> (started: Bool, problems: [String]) {
        struct Body: Encodable, Sendable { let services: [UUID]; let message: String? }
        struct Answer: Decodable, Sendable {
            struct Started: Decodable, Sendable {
                enum Key: CodingKey { case serviceId }
                let service: UUID
                let deployment: Deployment

                init(from decoder: Decoder) throws {
                    service = try decoder.container(keyedBy: Key.self).decode(UUID.self, forKey: .serviceId)
                    deployment = try Deployment(from: decoder)
                }
            }
            struct Failure: Decodable, Sendable { let name: String; let error: String }
            let deployments: [Started]?
            let failed: [Failure]?
        }
        await Saving.done()
        #if os(iOS)
        // A phone asks for its owner before it changes what runs (ADR 0075).
        guard await OwnerCheck.confirm("Deploy \(Format.plural(services.count, "service"))") else { return (false, []) }
        #endif
        do {
            let answer: Answer = try await client.call("POST", "/projects/\(id.uuidString)/changes/deploy", query: query, body: Body(services: services, message: note))
            for started in answer.deployments ?? [] { show(started: started.deployment, of: started.service) }
            Task { await loadServices() }
            return (!(answer.deployments ?? []).isEmpty, (answer.failed ?? []).map { "\($0.name): \($0.error)" })
        } catch {
            return (false, [error.said])
        }
    }
}
