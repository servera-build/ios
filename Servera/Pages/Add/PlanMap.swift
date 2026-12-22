import SwiftUI

/// The project a Compose file becomes, before any of it exists: the map's own dots, lines, eye and
/// keys (ServiceMap), with cards that say what each service will be.
struct PlanMap: View {
    let services: [ComposeService]
    let positions: [String: [Double]]
    /// What the bar and the pill cover.
    let room: EdgeInsets
    let open: (String) -> Void
    @State private var eye: MapEye
    @State private var cards: MapCards
    @State private var hands: MapHands
    @State private var names = Names()
    @Environment(Route.self) private var route
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isEnabled) private var enabled

    init(services: [ComposeService], positions: [String: [Double]], room: EdgeInsets, open: @escaping (String) -> Void) {
        self.services = services
        self.positions = positions
        self.room = room
        self.open = open
        let eye = MapEye(), cards = MapCards()
        _eye = State(initialValue: eye)
        _cards = State(initialValue: cards)
        _hands = State(initialValue: MapHands(eye: eye, cards: cards))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            MapDots(eye: eye)
            PlanWorld(services: services.map { (names.id($0.name), $0) }, lines: lines, eye: eye, cards: cards, open: open)
                .modifier(Looked(eye: eye))
                .opacity(eye.ready ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .clipped()
        .modifier(MapHandling(hands: hands))
        #if os(macOS)
        .background { if enabled, !services.isEmpty { MapKeys(cards: cards, walk: { go(cards.step($0)) }, step: { go(cards.step(back: $0)) }, open: openFocused, leave: {}) } }
        #endif
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            read(over: 0)
            eye.see(size, clear: room)
        }
        .onChange(of: items) { was, now in
            read(over: 0.52)
            // Everything again when other services stand on the map, never for a keystroke.
            if was.map(\.id) != now.map(\.id) { eye.showAll(over: was.isEmpty ? 0 : 0.28) }
        }
        .onChange(of: route.mapLook) { if let look = route.mapLook { self.look(look.kind) } }
        .onChange(of: still, initial: true) { eye.still = still }
        .onAppear {
            let press = { (id: UUID) in if let name = names.name(id) { open(name) } }
            hands.open = press
            hands.openDisk = press
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Services")
    }

    /// The map knows its cards by an id; a planned service has only its name yet.
    private final class Names {
        private var known: [String: UUID] = [:]

        func id(_ name: String) -> UUID {
            if let id = known[name] { return id }
            let new = UUID()
            known[name] = new
            return new
        }

        func name(_ id: UUID) -> String? { known.first { $0.value == id }?.key }
    }

    private var items: [MapLayout.Item] {
        services.map { s in
            let at = positions[s.name] ?? []
            return MapLayout.Item(id: names.id(s.name), x: at.first ?? 0, y: at.count > 1 ? at[1] : 0, volume: !(s.volumes ?? []).isEmpty)
        }
    }

    private var lines: [Connection] {
        services.flatMap { s in (s.uses ?? []).map { Connection(from: names.id(s.name), to: names.id($0)) } }
    }

    private func read(over seconds: Double) {
        cards.read(items, over: still ? 0 : seconds)
        eye.bounds = cards.bounds
    }

    private func look(_ kind: Route.MapLook.Kind) {
        switch kind {
        case .closer: eye.zoom(by: 1.25)
        case .farther: eye.zoom(by: 1 / 1.25)
        case .actual: eye.zoom(to: 1, about: CGPoint(x: eye.size.width / 2, y: eye.size.height / 2), over: 0.22)
        case .all: eye.showAll(over: 0.28)
        }
    }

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
}

private struct PlanWorld: View {
    let services: [(id: UUID, service: ComposeService)]
    let lines: [Connection]
    let eye: MapEye
    let cards: MapCards
    let open: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let scale = eye.drawn
        ZStack(alignment: .topLeading) {
            MapLines(connections: lines, cards: cards, scale: scale)
            ForEach(services, id: \.id) { id, service in
                if let at = cards.places[id] {
                    PlannedCard(service: service, sizes: CardSizes(scale: scale), hovered: cards.hovered == id, pressed: cards.pressed == id, ringed: cards.ringed && cards.focused == id) { open(service.name) }
                        .onHover { inside in if inside { cards.hovered = id } else if cards.hovered == id { cards.hovered = nil } }
                        .transition(still ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                        .offset(x: at.x * scale, y: at.y * scale)
                        .zIndex(1)
                }
            }
        }
        .animation(.settle, value: services.map(\.id))
    }
}

/// A service that is not there yet, as its card will look (ServiceCard). It is only looked at: the map
/// takes every press.
private struct PlannedCard: View {
    let service: ComposeService
    let sizes: CardSizes
    let hovered: Bool
    let pressed: Bool
    let ringed: Bool
    /// What VoiceOver does instead of a press.
    let open: () -> Void

    var body: some View {
        let s = sizes.scale, volumes = service.volumes ?? []
        ZStack(alignment: .top) {
            if let first = volumes.first {
                DiskWords(disk: .init(id: UUID(), name: "", text: volumes.count > 1 ? "\(first.path)  +\(volumes.count - 1)" : first.path, path: nil), sizes: sizes)
                    .padding(.top, 20 * s)
                    .frame(width: sizes.width, height: 53 * s)
                    .background(.surface2, in: .rect(bottomLeadingRadius: sizes.corner, bottomTrailingRadius: sizes.corner, style: .continuous))
                    .padding(.top, 60 * s)
                    .help(volumes.map(\.path).joined(separator: "\n"))
            }
            words
                .frame(width: sizes.width, height: sizes.height)
                .background {
                    MapGround(sizes: sizes, lift: hovered ? 1 : 0, rim: sizes.distance <= .far && service.line.warns ? .workLight : hovered ? .borderStrong : .border)
                        .animation(.surface, value: hovered)
                }
                .overlay {
                    if ringed {
                        RoundedRectangle(cornerRadius: sizes.corner + 4 * sizes.rim, style: .continuous).stroke(.fg, lineWidth: 2 * sizes.rim).padding(-4 * sizes.rim)
                    }
                }
                .scaleEffect(pressed ? 0.985 : 1)
                .animation(.press, value: pressed)
        }
        .frame(width: sizes.width, height: (volumes.isEmpty ? MapLayout.cardHeight : MapLayout.withVolume) * s, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([service.shownName, service.line.text, reached?.label].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .accessibilityIdentifier("planned-\(service.name)")
    }

    private var reached: (icon: Icons, label: String)? {
        guard service.build == nil else { return nil }
        return switch service.public {
        case "domain": (.globe, "Gets a domain")
        case "tcp": (.ethernetPort, "Gets a TCP proxy")
        default: nil
        }
    }

    /// As much as can be read from where the map is seen (CardWords).
    private var words: some View {
        let s = sizes.scale, distance = sizes.distance, line = service.line
        return HStack(spacing: 14 * s) {
            if distance != .names {
                service.icon(size: 28 * sizes.logo).frame(width: 32 * sizes.logo, height: 32 * sizes.logo)
            }
            if distance != .away {
                VStack(alignment: distance == .names ? .center : .leading, spacing: 0) {
                    Text(service.shownName).font(.system(size: sizes.name, weight: .semibold)).tracking(-0.01 * sizes.name).foregroundStyle(.fg).lineLimit(1)
                    if distance >= .middle {
                        Text(line.text).font(.system(size: sizes.line)).foregroundStyle(line.warns ? .warning : .fgMuted)
                            .lineLimit(distance == .near && line.warns ? 2 : 1)
                            .padding(.top, 0.25 * sizes.line)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: distance == .names ? .center : .leading)
            }
            if let reached, distance >= .middle { Icon(reached.icon, size: 16 * sizes.state).foregroundStyle(.fgSubtle).help(reached.label) }
        }
        .padding(.leading, (distance == .away ? 0 : distance == .names ? 12 : 18) * s)
        .padding(.trailing, (distance == .away ? 0 : distance == .names ? 12 : 16) * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
