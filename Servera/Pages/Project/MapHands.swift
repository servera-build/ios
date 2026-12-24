import SwiftUI

/// What fingers, a trackpad and a mouse do to the map. It knows where the cards are, so one place
/// decides what a press means: nothing is pressed twice, and a card that was carried does not open.
@MainActor
final class MapHands {
    let eye: MapEye
    let cards: MapCards
    /// Whether this person may move cards.
    var mayMove = false
    var open: (UUID) -> Void = { _ in }
    var openDisk: (UUID) -> Void = { _ in }
    /// Cards were put somewhere new.
    var put: ([UUID: CGPoint]) -> Void = { _ in }

    /// Where in the card it is held, and where on the glass the hand is.
    private var grip: CGPoint?
    private var hand: CGPoint = .zero
    private let drift = FrameClock()

    init(eye: MapEye, cards: MapCards) {
        self.eye = eye
        self.cards = cards
    }

    func hit(_ p: CGPoint) -> (id: UUID, disk: Bool)? { cards.hit(eye.camera.world(p)) }

    /// A press that was neither a drag nor a hold. `fingers`: a card smaller than a finger is come
    /// nearer to first.
    func tap(_ p: CGPoint, fingers: Bool = false) {
        guard let hit = hit(p) else { cards.focus(nil, loud: false); return }
        if fingers, eye.camera.scale < MapDistance.finger, let box = cards.box(hit.id) { eye.approach(box, over: 0.44); return }
        if hit.disk { openDisk(hit.id) } else { open(hit.id) }
    }

    func comeCloser(_ p: CGPoint) { eye.zoom(to: eye.camera.scale * 1.6, about: p, over: 0.32) }

    // MARK: Carrying a card

    func lift(_ id: UUID, at p: CGPoint) {
        guard mayMove, let box = cards.box(id) else { return }
        eye.hold()
        let w = eye.camera.world(p)
        grip = CGPoint(x: w.x - box.minX, y: w.y - box.minY)
        hand = p
        cards.lift(id)
    }

    func carry(to p: CGPoint) {
        hand = p
        follow()
        // At the window's edge the map comes along.
        if speed() != .zero, !drift.runs {
            var was = CACurrentMediaTime()
            drift.run { [weak self] now in
                guard let self, self.cards.held != nil else { return false }
                let speed = self.speed(), t = CGFloat(min(max(now - was, 0), 0.05))
                was = now
                if speed != .zero { self.eye.pan(by: CGSize(width: speed.width * t, height: speed.height * t)); self.follow() }
                return speed != .zero
            }
        }
    }

    private func follow() {
        guard let grip else { return }
        let w = eye.camera.world(hand)
        cards.carry(to: CGPoint(x: w.x - grip.x, y: w.y - grip.y))
    }

    private func speed() -> CGSize {
        func pull(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            v < low + 40 ? min(1, (low + 40 - v) / 40) * 600 : v > high - 40 ? -min(1, (v - high + 40) / 40) * 600 : 0
        }
        return CGSize(width: pull(hand.x, 0, eye.size.width), height: pull(hand.y, eye.room.top - 40, eye.size.height - eye.room.bottom + 40))
    }

    func drop() {
        drift.stop()
        grip = nil
        guard cards.held != nil else { return }
        let saves = cards.drop(over: eye.still ? 0 : 0.32)
        if !saves.isEmpty { put(saves) }
    }
}

#if os(macOS)
/// Two fingers or a wheel move the map, with ⌘ or a pinch they come closer; the pointer pressed on
/// the ground moves it too, and on a card the card.
struct MapHandling: ViewModifier {
    let hands: MapHands
    @State private var press: Press?
    @State private var pinched: CGFloat = 1
    @State private var ground: (at: CGPoint, time: Date)?

    private struct Press {
        let id: UUID?
        var last: CGPoint
        var moved = false
    }

    func body(content: Content) -> some View {
        content
            .gesture(DragGesture(minimumDistance: 0).onChanged(pressed).onEnded(released))
            .simultaneousGesture(MagnifyGesture(minimumScaleDelta: 0)
                .onChanged { hands.eye.pinch(by: $0.magnification / pinched, about: $0.startLocation); pinched = $0.magnification }
                .onEnded { _ in pinched = 1 })
            .background(MacScrollCatcher { event, point in scrolled(event, at: point); return true })
    }

    private func pressed(_ value: DragGesture.Value) {
        guard var now = press else {
            hands.eye.hold()
            let hit = hands.hit(value.startLocation)
            press = Press(id: hit?.id, last: value.startLocation)
            if let hit, !hit.disk { hands.cards.pressed = hit.id }
            return
        }
        if !now.moved, hypot(value.translation.width, value.translation.height) > 4 {
            now.moved = true
            hands.cards.pressed = nil
            if let id = now.id { hands.lift(id, at: value.startLocation) }
        }
        if now.moved {
            if hands.cards.held != nil {
                hands.carry(to: value.location)
            } else {
                hands.eye.pan(by: CGSize(width: value.location.x - now.last.x, height: value.location.y - now.last.y))
            }
            now.last = value.location
        }
        press = now
    }

    private func released(_ value: DragGesture.Value) {
        defer { press = nil; hands.cards.pressed = nil }
        guard let press else { return }
        if hands.cards.held != nil { hands.drop(); return }
        if press.moved { hands.eye.fling(value.velocity); return }
        hands.tap(value.location)
        guard press.id == nil else { return }
        // Twice on the ground comes closer.
        if let was = ground, Date.now.timeIntervalSince(was.time) < NSEvent.doubleClickInterval, hypot(was.at.x - value.location.x, was.at.y - value.location.y) < 6 {
            ground = nil
            hands.comeCloser(value.location)
        } else {
            ground = (value.location, .now)
        }
    }

    private func scrolled(_ event: NSEvent, at point: CGPoint) {
        if event.modifierFlags.contains(.command) {
            hands.eye.pinch(by: exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)), about: point)
        } else {
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            hands.eye.pan(by: CGSize(width: event.scrollingDeltaX * step, height: event.scrollingDeltaY * step))
        }
    }
}
#else
/// One finger moves the map and lets it run on, two come closer about the point between them, and
/// two taps on the ground do too. A finger that rests on a card a moment has it, and takes it along;
/// one that goes on resting asks for its menu.
struct MapHandling: ViewModifier {
    let hands: MapHands
    @State private var bumps = 0

    func body(content: Content) -> some View {
        content
            .gesture(TouchWatch(hands: hands))
            .gesture(PanMap(hands: hands))
            .gesture(PinchMap(hands: hands))
            .gesture(TapMap(hands: hands, twice: false))
            .gesture(TapMap(hands: hands, twice: true))
            .gesture(HoldCard(hands: hands) { bumps += 1 })
            .sensoryFeedback(.impact(weight: .medium), trigger: bumps)
    }
}

/// Lets the map's own gestures work together, and keeps the ways back out of a page from taking a
/// finger that moves the map. The left edge of the window stays the way back's.
@MainActor
final class MapTouches: NSObject, UIGestureRecognizerDelegate {
    let hands: MapHands
    /// Which touches it takes: any, those on a card, or those beside one.
    enum Where { case anywhere, card, ground }
    let place: Where
    private let space: UIGestureRecognizerRepresentableCoordinateSpaceConverter

    init(_ hands: MapHands, _ place: Where = .anywhere, space: UIGestureRecognizerRepresentableCoordinateSpaceConverter) {
        self.hands = hands
        self.place = place
        self.space = space
    }

    func hit(_ touch: UITouch) -> (id: UUID, disk: Bool)? { hands.hit(space.convert(globalPoint: touch.location(in: nil), to: .local)) }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gesture is UIPanGestureRecognizer, let window = gesture.view?.window, window.bounds.width < Size.wide, touch.location(in: window).x < 20 { return false }
        guard place != .anywhere else { return true }
        return (hit(touch) != nil) == (place == .card)
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        !(gesture is UIPanGestureRecognizer && hands.cards.held != nil)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other.delegate is MapTouches || !(other is UIPanGestureRecognizer)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        if gesture is UIPinchGestureRecognizer { return Self.closesByPinching(other) }
        return gesture is UIPanGestureRecognizer && other is UIPanGestureRecognizer && !(other.delegate is MapTouches) && !(other is UIScreenEdgePanGestureRecognizer)
    }

    /// A page that grew out of its card (`navigationTransition(.zoom)`) is closed by two fingers drawn
    /// together, which on the map means farther away. SwiftUI has no switch for it, and its class is not
    /// public: it is known by the name the system gives it.
    static func closesByPinching(_ other: UIGestureRecognizer) -> Bool {
        other.name?.hasSuffix("ZoomInteractiveDismissPinch") == true
    }
}

/// A finger that comes down stops whatever moves, and the card under it gives a little.
private struct TouchWatch: UIGestureRecognizerRepresentable {
    let hands: MapHands

    final class Watch: UIGestureRecognizer {
        var map: MapTouches?
        private var hands: MapHands? { map?.hands }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let hands, let touch = touches.first else { return }
            hands.eye.hold()
            if numberOfTouches <= 1, let hit = map?.hit(touch), !hit.disk { hands.cards.pressed = hit.id }
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {}
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { hands?.cards.pressed = nil; state = .failed }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { hands?.cards.pressed = nil; state = .failed }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> MapTouches { MapTouches(hands, space: converter) }

    func makeUIGestureRecognizer(context: Context) -> Watch {
        let watch = Watch()
        watch.map = context.coordinator
        watch.cancelsTouchesInView = false
        watch.delegate = context.coordinator
        return watch
    }
}

private struct PanMap: UIGestureRecognizerRepresentable {
    let hands: MapHands
    func makeCoordinator(converter: CoordinateSpaceConverter) -> MapTouches { MapTouches(hands, space: converter) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 2
        pan.allowedScrollTypesMask = .all
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed:
            hands.cards.pressed = nil
            let d = pan.translation(in: pan.view)
            pan.setTranslation(.zero, in: pan.view)
            hands.eye.pan(by: CGSize(width: d.x, height: d.y))
        case .ended:
            let v = pan.velocity(in: pan.view)
            hands.eye.fling(CGSize(width: v.x, height: v.y))
        default: break
        }
    }
}

private struct PinchMap: UIGestureRecognizerRepresentable {
    let hands: MapHands
    func makeCoordinator(converter: CoordinateSpaceConverter) -> MapTouches { MapTouches(hands, space: converter) }

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let pinch = UIPinchGestureRecognizer()
        pinch.delegate = context.coordinator
        return pinch
    }

    func handleUIGestureRecognizerAction(_ pinch: UIPinchGestureRecognizer, context: Context) {
        guard pinch.state == .began || pinch.state == .changed, pinch.numberOfTouches > 1 else { return }
        hands.cards.pressed = nil
        hands.eye.pinch(by: pinch.scale, about: context.converter.localLocation)
        pinch.scale = 1
    }
}

private struct TapMap: UIGestureRecognizerRepresentable {
    let hands: MapHands
    /// Twice, on the ground.
    let twice: Bool
    func makeCoordinator(converter: CoordinateSpaceConverter) -> MapTouches { MapTouches(hands, twice ? .ground : .card, space: converter) }

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let tap = UITapGestureRecognizer()
        tap.numberOfTapsRequired = twice ? 2 : 1
        tap.delegate = context.coordinator
        return tap
    }

    func handleUIGestureRecognizerAction(_ tap: UITapGestureRecognizer, context: Context) {
        guard tap.state == .ended, hands.cards.held == nil else { return }
        let p = context.converter.localLocation
        if twice { hands.comeCloser(p) } else { hands.tap(p, fingers: true) }
    }
}

private struct HoldCard: UIGestureRecognizerRepresentable {
    let hands: MapHands
    let bump: () -> Void

    @MainActor
    final class Coordinator {
        let touches: MapTouches
        var began: (at: CGPoint, time: Date)?
        var carries = false
        var asked: Task<Void, Never>?
        init(_ hands: MapHands, _ converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter) { touches = MapTouches(hands, .card, space: converter) }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(hands, converter) }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 0.18
        hold.allowableMovement = 8
        hold.delegate = context.coordinator.touches
        return hold
    }

    func handleUIGestureRecognizerAction(_ hold: UILongPressGestureRecognizer, context: Context) {
        let p = context.converter.localLocation, state = context.coordinator
        switch hold.state {
        case .began:
            guard hands.mayMove, let hit = hands.hit(p), !hit.disk else { return }
            state.began = (p, .now)
            state.carries = false
            hands.lift(hit.id, at: p)
            bump()
            // From here on the system shows the card's menu: the card goes back under it.
            state.asked = Task { [hands] in
                try? await Task.sleep(for: .milliseconds(330))
                guard !Task.isCancelled, !state.carries else { return }
                state.began = nil
                hands.drop()
            }
        case .changed:
            guard let began = state.began else { return }
            if !state.carries, hypot(p.x - began.at.x, p.y - began.at.y) > 6 { state.carries = true; state.asked?.cancel() }
            if state.carries { hands.carry(to: p) }
        case .ended, .cancelled, .failed:
            state.asked?.cancel()
            guard state.began != nil else { return }
            state.began = nil
            hands.drop()
            if state.carries { bump() }
        default: break
        }
    }
}
#endif
