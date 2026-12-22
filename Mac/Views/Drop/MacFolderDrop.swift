import SwiftUI
import UniformTypeIdentifiers

/// Where a folder dragged onto a page goes (ADR 0083): the projects page makes a new project, or
/// adds to the card it is dropped on; a project's canvas adds to the project.
enum MacDropPlace: Equatable {
    case projects(workspaceID: UUID?)
    case project(id: UUID, name: String, environmentID: UUID, environmentName: String)
}

/// A project card's frame, for the liquid to run round and the drop to land on.
struct MacDropCardKey: PreferenceKey {
    static var defaultValue: [UUID: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, b in b })
    }
}

extension View {
    /// Marks a project card as a place a dragged folder can be dropped.
    func macDropCard(_ projectID: UUID) -> some View {
        anchorPreference(key: MacDropCardKey.self, value: .bounds) { [projectID: $0] }
    }

    /// Lets a folder or a zip be dragged onto the page: the liquid shows where it can go, and the
    /// drop opens what it would become. `projects` names the cards' projects (the projects page);
    /// `otherFile` takes a single file that is not a folder or a zip (a Compose file on the canvas).
    func macFolderDrop(installation: Installation, place: MacDropPlace, projects: [ProjectSummary] = [],
                       otherFile: ((URL) -> Bool)? = nil, opened: @escaping (DropRun) -> Void) -> some View {
        modifier(MacFolderDrop(installation: installation, place: place, projects: projects, otherFile: otherFile, opened: opened))
    }
}

/// A drop read and planned, waiting for the person's word.
struct MacDropReviewItem: Identifiable {
    let id = UUID()
    let tree: any DropTree
    let plan: DropPlan
    let target: DropTarget
    /// The repository the folder is a clone of, when it is one.
    let git: DropGit?
    /// The dropped file, kept open for reading until the review ends.
    let url: URL
    let scoped: Bool
}

private struct MacFolderDrop: ViewModifier {
    let installation: Installation
    let place: MacDropPlace
    let projects: [ProjectSummary]
    let otherFile: ((URL) -> Bool)?
    let opened: (DropRun) -> Void
    @State private var sim = DropSim()
    @State private var active = false
    @State private var review: MacDropReviewItem?
    @State private var reading = false
    @State private var working = false
    @Environment(Toasts.self) private var toasts
    @Environment(\.colorScheme) private var scheme

    /// The entrance hands over a folder that needs an answer first.
    @Environment(MacFirstRun.self) private var entrance: MacFirstRun?

    func body(content: Content) -> some View {
        content
            .onChange(of: entrance?.handed, initial: true) { old, url in
                if case .projects = place, let url, old != url { dropped(url, cardID: nil) }
            }
            .overlayPreferenceValue(MacDropCardKey.self) { anchors in
                GeometryReader { proxy in
                    if active {
                        TimelineView(.animation) { timeline in
                            let _ = step(timeline.date, size: proxy.size, cards: anchors.mapValues { proxy[$0] })
                            ZStack(alignment: .topLeading) {
                                MacLiquidLayer(sim: sim, frame: sim.time, scheme: scheme)
                                dockLabel
                                cardLabel
                                #if DEBUG
                                simulatedDragImage
                                #endif
                            }
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .onDrop(of: [.fileURL], delegate: MacDropCatcher(sim: sim, place: place, wake: { active = true }, drop: dropped))
            .overlay {
                if reading {
                    HStack(spacing: 10) {
                        Spinner(size: 14)
                        Text("Reading the Folder").type(.body, .medium)
                    }
                    .foregroundStyle(.fg)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glass()
                    .transition(.opacity)
                }
            }
            .dialog(item: Binding { review } set: { if $0 == nil { finish(nil) } }, size: .large, locked: working) { item in
                MacDropReview(installation: installation, item: item, working: $working) { finish($0) }
            }
            #if DEBUG
            // A click while simulating drops the fixture "my-site" where the pointer is, as a release
            // from Finder would: for recordings, which cannot drag between apps. Inside the
            // hover below, so covering the page does not end the drag.
            .overlay {
                if UserDefaults.standard.bool(forKey: "macDropSimulate"), sim.dragging {
                    Color.clear.contentShape(.rect).onTapGesture {
                        let card = sim.snappedCard
                        let landed = sim.snappedDock || card != nil
                        sim.end(landed: landed)
                        if landed, let url = try? MacDropFixtures.write("my-site") { dropped(url, cardID: card) }
                    }
                }
            }
            // -macDropSimulate YES: the pointer drags a folder named "my-site" while over the page.
            .onContinuousHover { phase in
                guard UserDefaults.standard.bool(forKey: "macDropSimulate") else { return }
                switch phase {
                case .active(let p):
                    if !sim.dragging { active = true; sim.begin(at: p); sim.itemName = "my-site" }
                    sim.cursor = p
                case .ended:
                    sim.end()
                }
            }
            .task {
                // -macDropPath "1000,300;900,500;720,830": a folder dragged along these points of the page
                // and let go at the last, without the person's own pointer.
                // On the map with `-at "/projects/…"`, else on the projects.
                let onMap = if case .project = place { true } else { false }
                guard onMap == (UserDefaults.standard.string(forKey: "at") ?? "").hasPrefix("/projects/"),
                      let path = UserDefaults.standard.string(forKey: "macDropPath") else { return }
                let points = path.split(separator: ";").map { $0.split(separator: ",").compactMap { Double($0) } }.filter { $0.count == 2 }.map { CGPoint(x: $0[0], y: $0[1]) }
                guard var at = points.first else { return }
                try? await Task.sleep(for: .seconds(3))
                active = true
                sim.begin(at: at)
                sim.itemName = "my-site"
                for next in points.dropFirst() {
                    for i in 1...45 {
                        let t = Double(i) / 45, eased = t * t * (3 - 2 * t)
                        sim.cursor = CGPoint(x: at.x + (next.x - at.x) * eased, y: at.y + (next.y - at.y) * eased)
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                    at = next
                    try? await Task.sleep(for: .milliseconds(600))
                }
                let card = sim.snappedCard, landed = sim.snappedDock || card != nil
                sim.end(landed: landed)
                if landed, let url = try? MacDropFixtures.write(UserDefaults.standard.string(forKey: "macDropWhat") ?? "my-site") { dropped(url, cardID: card) }
            }
            .task {
                // -macDropFixture static|node|mono|compose|images|prisma|php|git|photos: a folder written in the app's
                // own container and dropped as if from Finder, for checks without a pointer.
                guard case .projects = place, let name = UserDefaults.standard.string(forKey: "macDropFixture"),
                      let url = try? MacDropFixtures.write(name) else { return }
                try? await Task.sleep(for: .seconds(1.5))
                dropped(url, cardID: nil)
            }
            #endif
    }

    /// Steps the motion; once all of it is still, the timeline stops.
    private func step(_ now: Date, size: CGSize, cards: [UUID: CGRect]) {
        sim.size = size
        sim.cards = cards
        sim.tick(now)
        if sim.settled {
            DispatchQueue.main.async { if sim.settled { active = false } }
        }
    }

    // MARK: Labels

    private var dockLabel: some View {
        let k = max(0, min(1, sim.snap.value))
        let shown = max(0, min(1, (sim.rise.value - 0.6) / 0.4))
        let text = if let reason = sim.rejection {
            reason
        } else if k > 0.5 {
            sim.otherFile ? "Import \(sim.itemName)" : "Deploy \(sim.itemName)"
        } else {
            switch place {
            case .projects: "New Project"
            case .project(_, let name, _, _): "Add to \(name)"
            }
        }
        return Text(text).type(.lead, .semibold).lineLimit(1).truncationMode(.middle)
            .contentTransition(.opacity)
            .foregroundStyle(sim.rejection == nil ? .accentFg : Ink(Pair(Shade(0xFFFFFF), Shade(0xFFFFFF))))
            .frame(maxWidth: sim.dockSize.width - 48)
            .opacity(shown)
            .scaleEffect(1 + 0.04 * max(0, sim.snap.value - 1) + 0.02 * k)
            .position(sim.dockCenter)
    }

    @ViewBuilder
    private var cardLabel: some View {
        if let id = sim.snappedCard, let rect = sim.cards[id], let project = projects.first(where: { $0.id == id }) {
            let k = max(0, min(1, sim.cardSnapValue(id)))
            Text("Add to \(project.name)")
                .type(.body, .semibold).lineLimit(1)
                .foregroundStyle(.accentFg)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(.accent, in: .capsule)
                .frame(maxWidth: rect.width - 24)
                .opacity(k)
                .scaleEffect(0.9 + 0.1 * k)
                .position(x: rect.midX, y: rect.maxY - 28)
        }
    }

    #if DEBUG
    /// What Finder draws under the pointer while a folder is dragged, for -macDropSimulate recordings.
    @ViewBuilder
    private var simulatedDragImage: some View {
        if UserDefaults.standard.bool(forKey: "macDropSimulate") || UserDefaults.standard.string(forKey: "macDropPath") != nil, sim.dragging {
            VStack(spacing: 3) {
                Image(nsImage: NSWorkspace.shared.icon(for: .folder)).resizable().frame(width: 64, height: 64)
                Text(sim.itemName).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.accentColor, in: .rect(cornerRadius: 4))
            }
            .opacity(0.8)
            .position(x: sim.cursor.x, y: sim.cursor.y + 12)
        }
    }
    #endif

    // MARK: Drop

    private func dropped(_ url: URL, cardID: UUID?) {
        if let otherFile, sim.otherFile {
            _ = otherFile(url)
            return
        }
        var target: DropTarget
        switch place {
        case .projects(let workspace):
            if let id = cardID, let project = projects.first(where: { $0.id == id }) {
                let env = (project.environments ?? []).first { $0.name == "production" } ?? project.environments?.first
                target = DropTarget(projectID: project.id, environmentID: env?.id, projectName: project.name, workspaceID: workspace)
            } else {
                target = DropTarget(workspaceID: workspace)
            }
        case .project(let id, let name, let env, _):
            target = DropTarget(projectID: id, environmentID: env, projectName: name)
        }
        if target.projectID != nil, target.environmentID == nil {
            toasts.fail("That project has no environment to add to")
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        withAnimation(.panel) { reading = true }
        let finalTarget = target
        Task {
            do {
                let (tree, plan, git) = try await Task.detached(priority: .userInitiated) { () throws -> (any DropTree, DropPlan, DropGit?) in
                    let isZip = url.pathExtension.lowercased() == "zip"
                    if isZip {
                        let tree = try ZipTree(url: url)
                        return (tree, DropPlanner.plan(tree), DropGit.read(folder: nil, tree: tree))
                    }
                    let tree = try FolderTree(url: url, prune: DropPlanner.prune)
                    return (tree, DropPlanner.plan(tree, pruned: tree.pruned), DropGit.read(folder: url, tree: tree))
                }.value
                withAnimation(.panel) { reading = false }
                review = MacDropReviewItem(tree: tree, plan: plan, target: finalTarget, git: git, url: url, scoped: scoped)
            } catch {
                withAnimation(.panel) { reading = false }
                if scoped { url.stopAccessingSecurityScopedResource() }
                toasts.fail(error)
            }
        }
    }

    private func finish(_ run: DropRun?) {
        if let review, review.scoped { review.url.stopAccessingSecurityScopedResource() }
        review = nil
        working = false
        if let run { opened(run) }
    }
}

// MARK: - Drag

/// The system's drag: where it is, and whether what it carries can be deployed.
private struct MacDropCatcher: DropDelegate {
    let sim: DropSim
    let place: MacDropPlace
    let wake: () -> Void
    let drop: (URL, UUID?) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }

    func dropEntered(info: DropInfo) {
        wake()
        sim.begin(at: info.location)
        let providers = info.itemProviders(for: [.fileURL])
        if providers.count > 1 {
            sim.rejection = "One folder at a time"
            return
        }
        providers.first?.loadURL { url in
            guard let url else { return }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let ext = url.pathExtension.lowercased()
            sim.itemName = url.deletingPathExtension().lastPathComponent
            if isDirectory || ext == "zip" {
                sim.rejection = nil
                sim.otherFile = false
            } else if ["yml", "yaml"].contains(ext) {
                sim.rejection = nil
                sim.otherFile = true
                sim.itemName = url.lastPathComponent
            } else {
                sim.rejection = "Drop a folder or a .zip"
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        sim.cursor = info.location
        return DropProposal(operation: sim.rejection == nil ? .copy : .forbidden)
    }

    func dropExited(info: DropInfo) { sim.end() }

    func performDrop(info: DropInfo) -> Bool {
        sim.cursor = info.location
        let card = sim.snappedCard
        let landed = sim.rejection == nil && (sim.snappedDock || card != nil)
        sim.end(landed: landed)
        guard landed, let provider = info.itemProviders(for: [.fileURL]).first else { return false }
        provider.loadURL { url in
            if let url { drop(url, card) }
        }
        return true
    }
}

private extension NSItemProvider {
    /// The file URL a drag carries, delivered on the main actor.
    func loadURL(_ done: @escaping @MainActor (URL?) -> Void) {
        _ = loadObject(ofClass: URL.self) { url, _ in
            Task { @MainActor in done(url) }
        }
    }
}

// MARK: - Motion

/// A damped spring stepped each frame: what gives the liquid its weight and the snap its "cuk".
struct DropSpring {
    var value: Double = 0
    var velocity: Double = 0
    var target: Double = 0
    var stiffness: Double = 170
    var damping: Double = 22

    mutating func step(_ dt: Double) {
        let force = -stiffness * (value - target) - damping * velocity
        velocity += force * dt
        value += velocity * dt
    }

    var still: Bool { abs(value - target) < 0.002 && abs(velocity) < 0.01 }
}

/// Everything the liquid moves. A plain class: the timeline redraws every frame and reads it, so
/// stepping it while drawing invalidates nothing.
@MainActor
final class DropSim {
    var dragging = false
    var cursor: CGPoint = .zero
    var size: CGSize = .zero
    var cards: [UUID: CGRect] = [:]
    var itemName = "it"
    /// Why what is dragged cannot be dropped here; nil when it can.
    var rejection: String?
    /// A single file the page takes otherwise (a Compose file on the canvas).
    var otherFile = false

    var rise = DropSpring(stiffness: 140, damping: 18)
    var assemble = DropSpring(stiffness: 120, damping: 16)
    var snap = DropSpring(stiffness: 520, damping: 13)
    var reject = DropSpring(stiffness: 200, damping: 20)
    var dropX = DropSpring(stiffness: 260, damping: 24)
    var dropY = DropSpring(stiffness: 260, damping: 24)
    var dropR = DropSpring(stiffness: 200, damping: 18)
    private var cardAssemble: [UUID: DropSpring] = [:]
    private var cardSnap: [UUID: DropSpring] = [:]
    var time: Double = 0
    private var last: Date?
    private(set) var snappedDock = false
    private(set) var snappedCard: UUID?

    static let dockFull = CGSize(width: 440, height: 60)

    /// The dock grows as the pointer nears, and swells for the moment the snap overshoots.
    var dockSize: CGSize {
        let a = max(0, assemble.value), k = max(0, snap.value)
        return CGSize(width: 320 + 100 * a + 24 * k, height: 50 + 8 * a + 4 * k)
    }

    var dockCenter: CGPoint {
        let shown = size.height - 32 - dockSize.height / 2
        let hidden = size.height + dockSize.height
        return CGPoint(x: size.width / 2, y: hidden + (shown - hidden) * rise.value)
    }

    func cardAssembleValue(_ id: UUID) -> Double { cardAssemble[id]?.value ?? 0 }
    func cardSnapValue(_ id: UUID) -> Double { cardSnap[id]?.value ?? 0 }

    var settled: Bool {
        !dragging && rise.value < 0.005 && dropR.value < 0.3 && rise.still
            && cardAssemble.values.allSatisfy { $0.value < 0.01 } && cardSnap.values.allSatisfy { $0.value < 0.01 }
    }

    func begin(at p: CGPoint) {
        dragging = true
        cursor = p
        rejection = nil
        otherFile = false
        itemName = "it"
        dropX.value = p.x
        dropY.value = p.y
        last = nil
    }

    func end(landed: Bool = false) {
        dragging = false
        if landed {
            // Poured in: the drop goes into what took it.
            dropR.value = 0
        }
        snappedDock = false
        snappedCard = nil
    }

    /// How far a point is from a rectangle's edge: negative inside.
    static func distance(_ p: CGPoint, to r: CGRect) -> Double {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        if dx == 0 && dy == 0 { return -min(p.x - r.minX, r.maxX - p.x, p.y - r.minY, r.maxY - p.y) }
        return (dx * dx + dy * dy).squareRoot()
    }

    func tick(_ now: Date) {
        let dt = min(max(now.timeIntervalSince(last ?? now), 1.0 / 240), 1.0 / 30)
        last = now
        time += dt
        let ok = dragging && rejection == nil
        let full = Self.dockFull
        let dockTarget = CGRect(x: size.width / 2 - full.width / 2, y: size.height - 32 - full.height, width: full.width, height: full.height)
        let toDock = dragging ? Self.distance(cursor, to: dockTarget) : 1e4
        // Within 300 points the dock gathers itself; over it, it snaps.
        let near = max(0, min(1, 1 - toDock / 300))
        snappedDock = ok && (snappedDock ? toDock < 26 : toDock < 4)

        var nearest: UUID?
        var nearestDistance = 1e4
        // The dock comes first: under it, and in a band above it, the cards behind it do not count.
        let overDock = toDock < 36
        if ok, !otherFile, !overDock {
            for (id, r) in cards where r.intersects(CGRect(origin: .zero, size: size)) {
                let d = Self.distance(cursor, to: r)
                if d < nearestDistance { nearestDistance = d; nearest = id }
            }
        }
        if snappedDock || overDock {
            snappedCard = nil
        } else if let s = snappedCard, ok, let r = cards[s], Self.distance(cursor, to: r) < 10 {
            nearest = s
        } else {
            snappedCard = (nearestDistance < 0 && !snappedDock) ? nearest : nil
        }

        // It makes room while a card behind it holds the drop: one target at a time.
        let covered = snappedCard.flatMap { cards[$0] }.map { $0.intersects(dockTarget) } ?? false
        rise.target = dragging && !covered ? 1 : 0
        assemble.target = dragging ? (ok ? max(0.12, near) : 0.12) : 0
        snap.target = snappedDock ? 1 : 0
        reject.target = rejection != nil && dragging ? 1 : 0
        for id in Set(cards.keys).union(cardAssemble.keys) {
            let d = ok ? Self.distance(cursor, to: cards[id] ?? .null) : 1e4
            var a = cardAssemble[id] ?? DropSpring(stiffness: 150, damping: 17)
            a.target = (id == nearest && !snappedDock) ? max(0, min(1, 1 - d / 120)) : 0
            a.step(dt)
            cardAssemble[id] = a
            var k = cardSnap[id] ?? DropSpring(stiffness: 520, damping: 13)
            k.target = snappedCard == id ? 1 : 0
            k.step(dt)
            cardSnap[id] = k
        }

        // The drop under the pointer pours itself into whatever it is over.
        var aim = cursor
        if snappedDock { aim = CGPoint(x: cursor.x * 0.35 + dockCenter.x * 0.65, y: dockCenter.y) }
        dropX.target = aim.x
        dropY.target = aim.y
        dropR.target = !dragging ? 0 : (snappedDock || snappedCard != nil) ? 5 : 15
        for p in [\DropSim.rise, \DropSim.assemble, \DropSim.snap, \DropSim.reject, \DropSim.dropX, \DropSim.dropY, \DropSim.dropR] {
            self[keyPath: p].step(dt)
        }
    }
}

// MARK: - Drawing

/// The liquid, drawn by one shader (MacLiquid.metal) as a distance field: pieces melt into each
/// other within a few points of touching, so the drop, the dock's tongue and the card's outline read
/// as one liquid.
private struct MacLiquidLayer: View {
    let sim: DropSim
    /// The frame's time: a new value each frame, so the layer is drawn again.
    let frame: Double
    let scheme: ColorScheme

    var body: some View {
        let s = sim
        let a = max(0, s.assemble.value)
        let snapped = min(1, max(0, s.snap.value))
        let c = s.dockCenter
        let size = s.dockSize
        let dock = s.rise.value > 0.01 ? SIMD4<Float>(Float(c.x), Float(c.y), Float(size.width / 2), Float(size.height / 2)) : .zero

        // The tongue: liquid drawn out of the dock where it is nearest the drop, toward it.
        let drop = CGPoint(x: s.dropX.value, y: s.dropY.value)
        let capR = size.height / 2
        let q = CGPoint(x: min(max(drop.x, c.x - size.width / 2 + capR), c.x + size.width / 2 - capR), y: c.y)
        let dx = drop.x - q.x, dy = drop.y - q.y
        let length = max((dx * dx + dy * dy).squareRoot(), 0.001)
        let dir = CGVector(dx: dx / length, dy: dy / length)
        let gap = length - capR
        let pull = max(0, min(1, 1 - gap / 200)) * (1 - snapped) * min(1, s.rise.value) * (1 - min(1, s.reject.value))
        let out = gap * 0.6 * pow(pull, 1.4)
        let base = CGPoint(x: q.x + dir.dx * (capR - 10), y: q.y + dir.dy * (capR - 10))
        let tip = CGPoint(x: q.x + dir.dx * (capR + out), y: q.y + dir.dy * (capR + out))
        let tongueR: Float = pull > 0.02 ? Float(4 + 9 * pull) : 0

        // The card the liquid runs round: the one with the most of it.
        var best: UUID?
        var bestValue = 0.01
        for id in s.cards.keys {
            let v = max(s.cardAssembleValue(id), s.cardSnapValue(id))
            if v > bestValue { bestValue = v; best = id }
        }
        var card = SIMD4<Float>(0, 0, 0, 0)
        var contact: Float = 0, reach: Float = 0, thickness: Float = 0
        var cardNear = 0.0
        if let id = best, let rect = s.cards[id] {
            let ca = max(0, s.cardAssembleValue(id))
            let k = max(0, s.cardSnapValue(id))
            cardNear = ca
            let swell = 1 + 1.5 * (k - min(k, 1))
            let r = rect.insetBy(dx: -5 * swell, dy: -5 * swell)
            card = SIMD4(Float(r.midX), Float(r.midY), Float(r.width / 2), Float(r.height / 2))
            contact = Float(Self.along(Self.nearest(on: r, to: drop), in: r))
            // While near, it runs at most half way round; over the card, the snap closes it.
            reach = Float(max(ca * ca * 0.42, min(k, 1) * 1.2) * (r.width + r.height) + 1)
            thickness = Float(0.9 + 1.4 * max(ca, min(k, 1)))
        }
        let near = max(a, cardNear)
        return Rectangle().fill(.white)
            .colorEffect(ShaderLibrary.liquid(
                .float4(dock.x, dock.y, dock.z, dock.w), .float(Float(size.height / 2)),
                .float4(Float(base.x), Float(base.y), Float(tip.x), Float(tip.y)), .float(tongueR), .float(Float(6 + 22 * pull)),
                .float4(card.x, card.y, card.z, card.w), .float(Float(Corner.card + 5)), .float(contact), .float(reach), .float(thickness),
                .float2(Float(drop.x), Float(drop.y)), .float(Float(max(0, s.dropR.value))), .float(Float(8 + 34 * near)),
                .color(Ink.accent.color()), .color(Ink.dangerStrong.color()), .float(Float(max(0, min(1, s.reject.value))))))
            .allowsHitTesting(false)
    }

    /// The point of the rectangle's edge nearest to p.
    static func nearest(on r: CGRect, to p: CGPoint) -> CGPoint {
        let x = min(max(p.x, r.minX), r.maxX), y = min(max(p.y, r.minY), r.maxY)
        if r.contains(p) {
            let edges = [(p.x - r.minX, CGPoint(x: r.minX, y: y)), (r.maxX - p.x, CGPoint(x: r.maxX, y: y)),
                         (p.y - r.minY, CGPoint(x: x, y: r.minY)), (r.maxY - p.y, CGPoint(x: x, y: r.maxY))]
            return edges.min { $0.0 < $1.0 }!.1
        }
        return CGPoint(x: x, y: y)
    }

    /// How far along the edge (clockwise from the top left) a point on it is, as the shader measures.
    static func along(_ p: CGPoint, in r: CGRect) -> Double {
        if abs(p.y - r.minY) < 0.5 { return p.x - r.minX }
        if abs(p.x - r.maxX) < 0.5 { return r.width + p.y - r.minY }
        if abs(p.y - r.maxY) < 0.5 { return r.width + r.height + r.maxX - p.x }
        return 2 * r.width + r.height + r.maxY - p.y
    }
}

#if DEBUG
/// Folders like the ones people drop, written where the sandboxed app may read them.
enum MacDropFixtures {
    static func write(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "drop-fixtures/\(name)")
        try? FileManager.default.removeItem(at: root)
        let files: [String: String]
        switch name {
        case "static":
            files = ["index.html": "<!doctype html><h1>Hello from a dropped folder</h1>", "style.css": "h1{color:#333}"]
        case "node":
            files = ["package.json": #"{"name":"node-app","scripts":{"start":"node server.js"},"dependencies":{"express":"^4.19.2"}}"#,
                     "server.js": #"const app=require("express")();app.get("/",(_,r)=>r.send("greeting="+process.env.GREETING));app.listen(process.env.PORT||3000)"#,
                     ".env": "GREETING=hello\nSECRET_TOKEN=\"abc 123\"\n", "server.pem": "-----BEGIN PRIVATE KEY-----",
                     "node_modules/left-pad/index.js": "x", ".git/HEAD": "ref"]
        case "mono":
            files = ["apps/web/package.json": #"{"name":"web","scripts":{"start":"node index.js"}}"#,
                     "apps/web/index.js": #"require("http").createServer((q,s)=>s.end("web")).listen(process.env.PORT||3000)"#,
                     "apps/api/Dockerfile": "FROM python:3.12-slim\nCOPY . .\nCMD [\"python\",\"-m\",\"http.server\",\"8000\"]\n",
                     "apps/api/main.py": "print(1)", "packages/ui/package.json": #"{"name":"ui"}"#]
        case "compose":
            files = ["docker-compose.yml": "services:\n  web:\n    build:\n      context: ./web\n      dockerfile: Dockerfile\n  cache:\n    image: redis:7\n",
                     "web/Dockerfile": "FROM python:3.12-slim\nWORKDIR /app\nCOPY . .\nCMD [\"python\",\"-m\",\"http.server\",\"8000\"]\n",
                     "web/index.html": "<h1>compose web</h1>"]
        case "images":
            files = ["compose.yaml": "services:\n  web:\n    image: traefik/whoami:v1.10\n  cache:\n    image: redis:7\n"]
        case "prisma":
            files = ["package.json": #"{"name":"prisma-app","scripts":{"start":"node index.js"}}"#,
                     "prisma/schema.prisma": "datasource db {\n  provider = \"postgresql\"\n  url = env(\"DATABASE_URL\")\n}\n",
                     ".env.example": "DATABASE_URL=postgresql://user:pass@localhost:5432/db\nAPI_KEY=your-key-here\nPORT=3000\n",
                     ".env": "PORT=3000\n",
                     "index.js": #"require("http").createServer((q,s)=>s.end("db="+(process.env.DATABASE_URL||"none").split("@")[1]+" key="+process.env.API_KEY)).listen(process.env.PORT||3000)"#]
        case "git":
            files = ["package.json": #"{"name":"shop","scripts":{"start":"node index.js"}}"#, "index.js": "console.log(1)",
                     ".git/config": "[remote \"origin\"]\n\turl = git@github.com:acme/shop.git\n",
                     ".git/HEAD": "ref: refs/heads/main\n",
                     ".git/refs/heads/main": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n",
                     ".git/refs/remotes/origin/main": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\n"]
        case "my-site":
            files = ["index.html": """
                <!doctype html><html><head><meta charset="utf-8"><title>My site</title>
                <style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0b0b0c;color:#f4f4f5;font:500 20px system-ui}</style>
                </head><body><h1>Deployed from a folder</h1></body></html>
                """]
        case "php":
            files = ["index.php": #"<?php echo "Hello from PHP " . PHP_VERSION;"#]
        default:
            files = ["a.jpg": "not a picture", "b.txt": "nope"]
        }
        for (path, body) in files {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(body.utf8).write(to: url)
        }
        return root
    }
}
#endif
