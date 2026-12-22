import SwiftUI

/// The project as a map (docs/design.md, "The map"): its services where they were put, and who uses
/// whom. Dots, lines and cards are one world under one eye (MapEye), moved by hand (MapHands) or by
/// the keys. Pressing a card comes closer to it.
struct ServiceMap: View {
    let project: ProjectModel
    let services: [CanvasService]
    /// What the bar and the pills cover.
    let room: EdgeInsets
    let mayChange: Bool
    /// Counts up to show everything again.
    var refit = 0
    @State private var eye: MapEye
    @State private var cards: MapCards
    @State private var hands: MapHands
    @State private var moments = DeployMoments()
    @State private var pulses: [UUID: [Double]] = [:]
    @State private var origin: CGPoint = .zero
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.cardFrames) private var frames
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase

    init(project: ProjectModel, services: [CanvasService], room: EdgeInsets, mayChange: Bool, refit: Int = 0) {
        self.project = project
        self.services = services
        self.room = room
        self.mayChange = mayChange
        self.refit = refit
        let eye = MapEye(), cards = MapCards()
        _eye = State(initialValue: eye)
        _cards = State(initialValue: cards)
        _hands = State(initialValue: MapHands(eye: eye, cards: cards))
    }

    /// Nothing lies over the map.
    private var watched: Bool { route.place.near == nil && route.place.page == nil }

    var body: some View {
        ZStack(alignment: .topLeading) {
            MapDots(eye: eye)
            MapWorld(faces: faces, connections: project.connections, eye: eye, cards: cards, watched: watched, mayChange: mayChange, project: project, services: services)
                .modifier(Looked(eye: eye))
                .opacity(eye.ready ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .clipped()
        .modifier(MapHandling(hands: hands))
        #if os(macOS)
        .overlay(alignment: .bottomLeading) { if !services.isEmpty { MapZoom(zoom: look) } }
        .background { if watched { MapKeys(cards: cards, walk: walk, step: step, open: openFocused, leave: { cards.focus(nil, loud: false) }) } }
        #endif
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            read(over: 0)
            eye.see(size, clear: room)
        }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(CardFrames.space)).origin } action: { origin = $0 }
        .onChange(of: room) { eye.see(eye.size, clear: room) }
        .onChange(of: refit) { read(over: 0.52); eye.showAll(over: 0.44) }
        .onChange(of: services.map(MapLayout.Item.init)) { was, now in changed(from: was, to: now) }
        .onChange(of: services.map { DeployKey($0) }, initial: true) { moments.read(services, seen: phase == .active) }
        .onChange(of: phase) { moments.read(services, seen: phase == .active) }
        .onChange(of: route.mapLook) { if let look = route.mapLook { self.look(look.kind) } }
        .onChange(of: still, initial: true) { eye.still = still }
        .onChange(of: mayChange, initial: true) { hands.mayMove = mayChange }
        .onChange(of: route.place.near) { was, now in crossed(from: was, to: now) }
        .onAppear(perform: connect)
        .onDisappear { frames?.stopFinding(for: cards) }
        // Behind an open page the map moves to its card, so going back always ends at one that is
        // seen whole.
        .task(id: route.place.near) {
            guard let near = route.place.near, let box = box(near) else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { eye.bring(box, over: 0) }
        }
        .task(id: PulseKey(environment: project.environmentID, watched: watched && phase != .background)) {
            while watched, phase != .background, !Task.isCancelled {
                await readPulses()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Services")
    }

    private var faces: [CardFace] {
        // The project's own: what is asked for a card later was handed over when the map appeared.
        (project.services ?? services).map { CardFace($0, installation: project.installation, phase: moments.phase($0, seen: phase == .active), pulse: pulses[$0.id]) }
    }

    // MARK: What the hands do

    private func connect() {
        hands.open = { id in
            cards.last = id
            route.open(service: id)
        }
        hands.openDisk = { id in
            if let disk = project.item(id)?.volumes?.first?.id { route.open(volume: disk) }
        }
        hands.put = put
        frames?.find(for: cards, place)
    }

    /// Where a card is, for the page that grows out of it.
    private func place(_ card: AnyHashable) -> CardPlace? {
        let seen = { (box: CGRect) in eye.camera.screen(box).offsetBy(dx: origin.x, dy: origin.y) }
        let s = eye.camera.scale, corner = Corner.card * s, sizes = CardSizes(scale: s)
        for face in faces {
            guard let box = cards.box(face.id) else { continue }
            if card == Near.service(face.id).card {
                let quiet = AnyView(CardWords(face: face, sizes: sizes))
                return CardPlace(rect: seen(CGRect(x: box.minX, y: box.minY, width: box.width, height: MapLayout.cardHeight)), top: corner, bottom: corner, face: quiet)
            }
            if let disk = face.disk, card == Near.volume(disk.id).card {
                return CardPlace(rect: seen(CGRect(x: box.minX, y: box.minY + MapLayout.cardHeight, width: box.width, height: box.height - MapLayout.cardHeight)), top: 0, bottom: corner,
                                 ink: .surface2, face: AnyView(DiskWords(disk: disk, sizes: sizes)))
            }
        }
        return nil
    }

    private func box(_ near: Near) -> CGRect? {
        switch near {
        case .service(let id): cards.goal(id)
        case .volume(let id): services.first { ($0.volumes ?? []).contains { $0.id == id } }.flatMap { cards.goal($0.id) }
        }
    }

    /// Going back leaves the keys on the card that was open.
    private func crossed(from was: Near?, to now: Near?) {
        if case .service(let id) = now { cards.last = id }
        let id = switch was {
        case .service(let id): id
        case .volume(let id): project.item(volume: id)?.id
        case nil: nil as UUID?
        }
        guard now == nil, let id else { cards.focus(nil, loud: false); return }
        #if os(macOS)
        cards.focus(id, loud: NSApp.currentEvent.map { [.keyDown, .keyUp].contains($0.type) } ?? false)
        #else
        cards.focus(id, loud: false)
        #endif
    }

    // MARK: From the server

    private func read(over seconds: Double) {
        cards.read(services.map(MapLayout.Item.init), over: still ? 0 : seconds)
        eye.bounds = cards.bounds
    }

    /// Cards that were moved elsewhere glide to their places. One that was added is brought into view.
    private func changed(from was: [MapLayout.Item], to now: [MapLayout.Item]) {
        read(over: 0.52)
        let new = Set(now.map(\.id)).subtracting(was.map(\.id))
        if was.isEmpty { eye.showAll(over: 0); return }
        if new.contains(where: { cards.goal($0).map { !eye.isSeen($0) } ?? false }) { eye.showAll(over: watched ? 0.44 : 0) }
    }

    private func put(_ saves: [UUID: CGPoint]) {
        eye.bounds = cards.bounds
        Task {
            var lost: [UUID] = []
            for (id, p) in saves {
                do { try await project.client.patch("/services/\(id.uuidString)", body: ["canvasX": Double(p.x), "canvasY": Double(p.y)]) } catch {
                    if lost.isEmpty { toasts.fail(error) }
                    lost.append(id)
                }
            }
            await project.loadServices()
            if !lost.isEmpty { cards.forget(lost); eye.bounds = cards.bounds }
        }
    }

    private func look(_ kind: Route.MapLook.Kind) {
        switch kind {
        case .closer: eye.zoom(by: 1.25)
        case .farther: eye.zoom(by: 1 / 1.25)
        case .actual: eye.zoom(to: 1, about: CGPoint(x: eye.size.width / 2, y: eye.size.height / 2), over: 0.22)
        case .all: eye.showAll(over: 0.28)
        }
    }

    // MARK: The keys

    private func walk(_ way: MapLayout.Way) { go(cards.step(way)) }
    private func step(_ back: Bool) { go(cards.step(back: back)) }

    private func go(_ id: UUID?) {
        guard let id else { return }
        cards.focus(id, loud: true)
        if let box = cards.goal(id) { eye.bring(box, over: 0.28) }
    }

    private func openFocused() -> Bool {
        guard let id = cards.focused, cards.ringed else { return false }
        hands.open(id)
        return true
    }

    // MARK: The last hour

    private struct PulseKey: Equatable { let environment: UUID?; let watched: Bool }

    private struct Series: Decodable, Sendable {
        struct Line: Decodable, Sendable { let id: String; let values: [Double?]? }
        let series: [Line]?
    }

    private func readPulses() async {
        var query = project.query
        query["metric"] = "requests"
        query["since"] = "1h"
        guard let answer: Series = try? await project.client.get("/projects/\(project.id.uuidString)/observability", query: query) else { return }
        var out: [UUID: [Double]] = [:]
        for line in answer.series ?? [] {
            // The minute still running holds part of its requests: it would always look like a drop.
            let values = (line.values ?? []).dropLast().map { $0 ?? 0 }
            if values.count > 1, values.contains(where: { $0 > 0 }), let id = UUID(uuidString: line.id) { out[id] = values }
        }
        if out != pulses { pulses = out }
    }
}

/// What the way of a deploy depends on.
private struct DeployKey: Equatable {
    let id: UUID
    let doing: String?
    let state: String
    let next, now, failed: UUID?
    let status: DeploymentStatus?

    init(_ item: CanvasService) {
        id = item.id
        doing = item.condition.doing
        state = item.condition.is
        (next, now, failed, status) = (item.next?.id, item.deployment?.id, item.failed?.id, item.deployment?.status)
    }
}

/// The world as the eye sees it. Only this follows every frame of a move: what stands in the world is
/// not laid out again for it.
private struct Looked: ViewModifier {
    let eye: MapEye
    @Environment(\.displayScale) private var pixels

    func body(content: Content) -> some View {
        let camera = eye.camera, stretch = camera.scale / eye.drawn
        // At rest it stands on whole pixels, so that its text is sharp.
        let on = { (v: CGFloat) in stretch == 1 ? (v * pixels).rounded() / pixels : v }
        content
            .frame(width: 0, height: 0, alignment: .topLeading)
            .scaleEffect(stretch, anchor: .topLeading)
            .offset(x: on(camera.offset.x), y: on(camera.offset.y))
    }
}

/// The dots cards stand on. They are for near: from afar the cards stand on nothing but the page.
private struct MapDots: View {
    let eye: MapEye

    var body: some View {
        let camera = eye.camera, gap = MapLayout.dot * eye.drawn, stretch = camera.scale / eye.drawn
        let first = { (v: CGFloat) in let r = v.truncatingRemainder(dividingBy: gap * stretch); return r > 0 ? r - gap * stretch : r }
        let strength = min(max(2.5 * camera.scale - 1, 0), 1)
        if strength > 0 {
            Dots(gap: gap, radius: 0.75 * eye.drawn).fill(.canvasDot)
                .padding(.trailing, -2 * gap - 90).padding(.bottom, -2 * gap - 90)
                .scaleEffect(stretch, anchor: .topLeading)
                .offset(x: first(camera.offset.x), y: first(camera.offset.y))
                .opacity(strength)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private struct Dots: Shape {
        let gap: CGFloat
        let radius: CGFloat

        func path(in rect: CGRect) -> Path {
            Path { path in
                for y in stride(from: 0, through: rect.height, by: gap) {
                    for x in stride(from: 0, through: rect.width, by: gap) {
                        path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                    }
                }
            }
        }
    }
}

/// The cards and the lines between them, laid out at the size they are drawn.
private struct MapWorld: View {
    let faces: [CardFace]
    let connections: [Connection]
    let eye: MapEye
    let cards: MapCards
    let watched: Bool
    let mayChange: Bool
    let project: ProjectModel
    let services: [CanvasService]
    @Environment(\.cardFrames) private var frames
    @Environment(\.zoomCards) private var zooms
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let scale = eye.drawn, away = frames?.away ?? []
        ZStack(alignment: .topLeading) {
            MapLines(connections: connections, cards: cards, scale: scale)
            ForEach(faces, id: \.id) { face in
                if let at = cards.places[face.id] {
                    let held = cards.held == face.id
                    ServiceCard(face: face, scale: scale, hovered: cards.hovered == face.id, pressed: cards.pressed == face.id, held: held,
                                ringed: cards.ringed && cards.focused == face.id, away: away.contains(Near.service(face.id).card),
                                diskAway: face.disk.map { away.contains(Near.volume($0.id).card) } ?? false, many: faces.count > 12, watched: watched,
                                open: { disk in open(face, disk) })
                        .equatable()
                        .contextMenu {
                            if let item = services.first(where: { $0.id == face.id }) {
                                #if os(macOS)
                                OpenInWindow(place: place(face.id))
                                if mayChange { Divider() }
                                #endif
                                ServiceActionItems(project: project, item: item)
                            }
                        }
                        .modifier(PhoneZoom(face: face, scale: scale, space: zooms))
                        .onHover { inside in if inside { cards.hovered = face.id } else if cards.hovered == face.id { cards.hovered = nil } }
                        .transition(still ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                        .offset(x: at.x * scale, y: at.y * scale)
                        .zIndex(held ? 2 : 1)
                }
            }
        }
        .animation(.settle, value: faces.map(\.id))
    }

    private func open(_ face: CardFace, _ disk: Bool) {
        cards.last = face.id
        if disk, let id = face.disk?.id { route.open(volume: id) } else { route.open(service: face.id) }
    }

    @Environment(Route.self) private var route

    #if os(macOS)
    private func place(_ id: UUID) -> Place {
        var place = route.place
        place.leaveService()
        place.service = id
        place.servicePlace = .overview
        return place
    }
    #endif
}

/// On a phone the system's own zoom takes a card, or the disk under it, to its page.
private struct PhoneZoom: ViewModifier {
    let face: CardFace
    let scale: CGFloat
    let space: Namespace.ID?

    func body(content: Content) -> some View {
        #if os(iOS)
        if let space {
            content
                .overlay(alignment: .topLeading) { source(Near.service(face.id).card, y: 0, height: MapLayout.cardHeight, space) { CardWords(face: face, sizes: CardSizes(scale: scale)).background(.surface) } }
                .overlay(alignment: .topLeading) {
                    if let disk = face.disk {
                        source(Near.volume(disk.id).card, y: MapLayout.cardHeight, height: MapLayout.withVolume - MapLayout.cardHeight, space) { DiskWords(disk: disk, sizes: CardSizes(scale: scale)).background(.surface2) }
                    }
                }
        } else { content }
        #else
        content
        #endif
    }

    #if os(iOS)
    /// It lies unseen on the card, so that the card itself is never taken off the map.
    private func source(_ id: AnyHashable, y: CGFloat, height: CGFloat, _ space: Namespace.ID, @ViewBuilder words: () -> some View) -> some View {
        words()
            .frame(width: MapLayout.cardWidth * scale, height: height * scale)
            .clipShape(.rect(cornerRadius: Corner.card * scale, style: .continuous))
            .matchedTransitionSource(id: id, in: space) { $0.clipShape(.rect(cornerRadius: Corner.card * scale, style: .continuous)) }
            .offset(y: y * scale)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
    #endif
}

/// Who uses whom: dashed lines with right angles, each ending in an arrow at the service it uses.
/// They are quiet, and those of the card that is pointed at are lit and run.
private struct MapLines: View {
    let connections: [Connection]
    let cards: MapCards
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let lit = cards.lit, z = min(1, scale)
        let thick = max(1, 0.8 / z)
        let boxes = Dictionary(uniqueKeysWithValues: cards.items.compactMap { item in cards.box(item.id).map { (item.id, $0) } })
        let ways = connections.compactMap { line in boxes[line.from].flatMap { from in boxes[line.to].map { (line, MapLine(from: from, to: $0, gap: 4)) } } }
        let touched = ways.filter { $0.0.from == lit || $0.0.to == lit }.map(\.1), quiet = ways.filter { $0.0.from != lit && $0.0.to != lit }.map(\.1)
        ZStack(alignment: .topLeading) {
            // One colour of its own rather than a see-through one: lines that run together stay as light as one.
            if !quiet.isEmpty {
                line(quiet, .quietLine, 1.25 * thick, thick, phase: 0)
                arrows(quiet, .quietLine, thick)
            }
            if !touched.isEmpty {
                if still {
                    line(touched, .fg, 1.5 * thick, thick, phase: 0)
                } else {
                    TimelineView(.animation) { time in
                        line(touched, .fg, 1.5 * thick, thick, phase: time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8)
                    }
                }
                arrows(touched, .fg, thick)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func line(_ ways: [MapLine], _ ink: Ink, _ width: CGFloat, _ thick: CGFloat, phase: Double) -> some View {
        let dash = 5 * thick * scale
        return Drawn(ways, scale) { $0.path(radius: 12, short: MapLine.arrowLength, back: true) }
            .stroke(ink, style: StrokeStyle(lineWidth: width * scale, dash: [dash, dash], dashPhase: phase * 2 * dash))
            .modifier(Drawn.Place(ways, scale))
    }

    private func arrows(_ ways: [MapLine], _ ink: Ink, _ thick: CGFloat) -> some View {
        Drawn(ways, scale) { $0.arrow(thick) }.fill(ink).modifier(Drawn.Place(ways, scale))
    }

    /// Paths in the world, as a shape as large as they are and in their place: what reaches beyond its
    /// frame may be left out of the picture.
    private struct Drawn: Shape {
        let path: Path

        init(_ ways: [MapLine], _ z: CGFloat, _ draw: (MapLine) -> Path) {
            let at = Place.box(ways)
            path = ways.reduce(into: Path()) { $0.addPath(draw($1)) }.applying(CGAffineTransform(scaleX: z, y: z).translatedBy(x: -at.minX, y: -at.minY))
        }

        func path(in _: CGRect) -> Path { path }

        struct Place: ViewModifier {
            let box: CGRect

            init(_ ways: [MapLine], _ scale: CGFloat) { box = Self.box(ways).applying(CGAffineTransform(scaleX: scale, y: scale)) }

            func body(content: Content) -> some View { content.frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY) }

            nonisolated static func box(_ ways: [MapLine]) -> CGRect {
                ways.reduce(CGRect.null) { $0.union(CGRect(origin: $1.from, size: .zero)).union(CGRect(origin: $1.to, size: .zero)) }.insetBy(dx: -20, dy: -20)
            }
        }
    }
}

private extension ShapeStyle where Self == Ink {
    /// 30% of the text on the page, as a colour of its own.
    static var quietLine: Ink { Ink(Pair(Shade(0xB3B3B3), Shade(0x4C4C4D))) }
}

#if os(macOS)
/// Arrows go from card to card by where they stand, Tab as they are read; Return or Space comes
/// closer to the one the keys are on. Escape is the window's own (MacWindowParts).
private struct MapKeys: View {
    let cards: MapCards
    let walk: (MapLayout.Way) -> Void
    let step: (Bool) -> Void
    /// Opens the card the keys are on, if they are on one.
    let open: () -> Bool
    let leave: () -> Void

    var body: some View {
        ZStack {
            key(123, []) { walk(.left) }
            key(124, []) { walk(.right) }
            key(126, []) { walk(.up) }
            key(125, []) { walk(.down) }
            // From the last card, or back from the first, Tab goes on through the window.
            if cards.step(back: false) != nil { key(48, []) { step(false) } }
            if cards.step(back: true) != nil { key(48, .shift) { step(true) } }
            key(36, []) { _ = open() }
            key(76, []) { _ = open() }
            key(49, []) { _ = open() }
        }
        .accessibilityHidden(true)
    }

    private func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags, _ action: @escaping () -> Void) -> some View {
        Color.clear.macKey(code, modifiers: modifiers, action: action)
    }
}

/// Zooming by hand, for a mouse without a wheel: it shows while the pointer is over the map.
private struct MapZoom: View {
    let zoom: (Route.MapLook.Kind) -> Void
    @State private var near = false

    var body: some View {
        HStack(spacing: 0) {
            IconButton(.minus, "Zoom Out", size: 16) { zoom(.farther) }
            IconButton(.maximize, "Show Everything", size: 16) { zoom(.all) }
            IconButton(.plus, "Zoom In", size: 16) { zoom(.closer) }
        }
        .padding(4)
        .glass()
        // As high as the pill of what waits for a deploy, and on its line.
        .padding(24)
        .opacity(near ? 1 : 0)
        .allowsHitTesting(near)
        .animation(.surface, value: near)
        .background(MacHoverArea(inside: $near))
        #if DEBUG
        .onAppear { if UserDefaults.standard.string(forKey: "show") == "zoom" { near = true } }
        #endif
    }
}

/// Whether the pointer is anywhere over the view's superview: the whole map, not only the control.
private struct MacHoverArea: NSViewRepresentable {
    @Binding var inside: Bool

    func makeNSView(context: Context) -> Tracker { let view = Tracker(); view.changed = { inside = $0 }; return view }
    func updateNSView(_ view: Tracker, context: Context) {}

    final class Tracker: NSView {
        var changed: (Bool) -> Void = { _ in }
        private weak var watching: NSView?
        private var area: NSTrackingArea?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, let content = window.contentView else { return }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            content.addTrackingArea(area)
            (watching, self.area) = (content, area)
            // It may lie there already, and enters nothing then.
            if window.isKeyWindow, content.bounds.contains(content.convert(window.mouseLocationOutsideOfEventStream, from: nil)) { Task { changed(true) } }
        }
        /// A tracking area does not hold its owner, so it goes before this does.
        override func viewWillMove(toWindow next: NSWindow?) {
            super.viewWillMove(toWindow: next)
            if let area { watching?.removeTrackingArea(area) }
            area = nil
        }
        override func mouseEntered(with event: NSEvent) { changed(true) }
        override func mouseExited(with event: NSEvent) { changed(false) }
    }
}
#endif
