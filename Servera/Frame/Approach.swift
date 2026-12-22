import SwiftUI

/// A card as the page that grows out of it needs to know it: where it is, and what it looks like.
struct CardPlace {
    var rect: CGRect
    /// The corners of its upper and of its lower edge.
    var top: CGFloat = Corner.card
    var bottom: CGFloat = Corner.card
    var ink: Ink = .surface
    /// What it says, to lie on the ground while that is still the card, or is it again.
    var face: AnyView?
}

/// Where the cards of a page are right now, for the page that grows out of one of them.
@MainActor
@Observable
final class CardFrames {
    @ObservationIgnored fileprivate var places: [AnyHashable: CardPlace] = [:]
    /// Cards whose page is on its way out of them or back: until it lands it is the card.
    fileprivate(set) var away: Set<AnyHashable> = []
    /// Asked for a card that is not marked on its own: the map knows where all of its are.
    @ObservationIgnored private var finder: (owner: ObjectIdentifier, find: (AnyHashable) -> CardPlace?)?
    nonisolated static let space = "stage"

    func find(for owner: AnyObject, _ find: @escaping (AnyHashable) -> CardPlace?) { finder = (ObjectIdentifier(owner), find) }
    /// One map may be there before the other has left.
    func stopFinding(for owner: AnyObject) { if finder?.owner == ObjectIdentifier(owner) { finder = nil } }

    fileprivate func place(_ id: AnyHashable) -> CardPlace? { finder?.find(id) ?? places[id] }
}

extension EnvironmentValues {
    @Entry var cardFrames: CardFrames?
}

private struct CardMark<Face: View>: ViewModifier {
    let id: AnyHashable
    let face: Face
    @Environment(\.cardFrames) private var cards

    func body(content: Content) -> some View {
        content
            .opacity(cards?.away.contains(id) == true ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CardFrames.space)) } action: { cards?.places[id] = CardPlace(rect: $0, ink: .pane, face: AnyView(face)) }
            .onDisappear { cards?.places[id] = nil }
    }
}

extension View {
    /// This card is what its page grows out of and goes back into.
    func card(_ id: some Hashable) -> some View { modifier(CardMark(id: AnyHashable(id), face: self)) }
}

/// Coming closer (docs/design.md, "Coming closer"): the card that was pressed grows until it is the
/// page, and what was around it moves past; going back it shrinks to its place. It can be turned
/// around at any moment and goes on from where it is, and another card can be pressed while one is
/// still on its way back. From one neighbour to the next only the page changes. Without the card in
/// sight, or with less motion asked for, the page fades in.
struct Approach<ID: Hashable, Stage: View, Near: View>: View {
    /// What is open, or nil for the stage alone.
    let open: ID?
    /// The name of its card on the stage.
    let card: (ID) -> AnyHashable
    let stage: Stage
    let near: (ID) -> Near

    @State private var cards = CardFrames()
    @State private var crossings: [Crossing<ID>] = []
    /// How much nearer the stage has come, about the card: a scale and what keeps the card in place.
    @State private var push = Push()
    /// The page covers the stage: the stage rests.
    @State private var covered = false
    @Environment(\.accessibilityReduceMotion) private var still

    init(open: ID?, card: @escaping (ID) -> some Hashable, @ViewBuilder stage: () -> Stage, @ViewBuilder near: @escaping (ID) -> Near) {
        self.open = open
        self.card = { AnyHashable(card($0)) }
        self.stage = stage()
        self.near = near
        // A window that opens on a page opens there, without the way to it.
        _crossings = State(initialValue: open.map { [Crossing(shows: $0, landed: true)] } ?? [])
        _covered = State(initialValue: open != nil)
    }

    var body: some View {
        GeometryReader { geo in
            let whole = CGRect(x: -geo.safeAreaInsets.leading, y: -geo.safeAreaInsets.top,
                               width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                               height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
            ZStack(alignment: .topLeading) {
                stage
                    .environment(\.cardFrames, cards)
                    .frame(width: geo.size.width, height: geo.size.height)
                    // The cards are measured where they rest, not where the way there takes them.
                    .coordinateSpace(.named(CardFrames.space))
                    .scaleEffect(push.scale, anchor: .topLeading)
                    .offset(push.offset)
                    .opacity(covered ? 0 : 1)
                    .allowsHitTesting(open == nil)
                    .accessibilityHidden(open != nil)
                ForEach(crossings) { crossing in
                    CrossingView(crossing: crossing, open: crossing.shows == open && crossing.id == crossings.last?.id, whole: whole, size: geo.size, still: still,
                                 landed: { land(crossing.id) }, left: { drop(crossing.id) }) { near(crossing.shows).id(crossing.shows).transition(.opacity) }
                }
            }
            .onChange(of: open) { was, now in travel(from: was, to: now, in: whole) }
        }
    }

    private func travel(from was: ID?, to now: ID?, in whole: CGRect) {
        covered = false
        guard let now else {
            // Its card may have moved behind it.
            guard let last = crossings.indices.last else { return }
            crossings[last].place = place(crossings[last].shows, in: whole)
            crossings[last].landed = false
            cards.away = Set(crossings.filter { $0.place != nil }.map { card($0.shows) })
            withAnimation(still || crossings[last].place == nil ? nil : Motion.leaving) { push = Push() }
            return
        }
        if let last = crossings.indices.last, was != nil || crossings[last].shows == now {
            // A neighbour, or the same one again: it was on its way back and turns around.
            withAnimation(.surface) { crossings[last].shows = now }
            if was != nil { covered = crossings[last].landed; return }
        } else {
            crossings.append(Crossing(shows: now, place: place(now, in: whole)))
        }
        let place = crossings.last?.place
        cards.away = Set(crossings.filter { $0.place != nil }.map { card($0.shows) })
        if let place, !still { withAnimation(.travel) { push = Push(about: CGPoint(x: place.rect.midX, y: place.rect.midY)) } }
    }

    /// Where a card is, when any of it is in the window.
    private func place(_ id: ID, in whole: CGRect) -> CardPlace? {
        guard !still, let place = cards.place(card(id)), place.rect.width > 0, place.rect.intersects(whole) else { return nil }
        return place
    }

    private func land(_ id: UUID) {
        guard let at = crossings.firstIndex(where: { $0.id == id }) else { return }
        crossings[at].landed = true
        // Whatever was still on its way back is behind it now.
        crossings.removeFirst(at)
        covered = true
    }

    private func drop(_ id: UUID) {
        crossings.removeAll { $0.id == id }
        cards.away = Set(crossings.filter { $0.place != nil }.map { card($0.shows) })
    }
}

private extension Motion {
    static let leaving = Curve(0.4, 0, 0.2, 1).over(0.32)
}

private struct Push {
    var scale: CGFloat = 1
    var offset: CGSize = .zero

    init() {}
    init(about p: CGPoint) {
        scale = 1.18
        offset = CGSize(width: p.x * (1 - scale), height: p.y * (1 - scale))
    }
}

/// One page on its way out of its card, there, or on its way back.
private struct Crossing<ID: Hashable>: Identifiable {
    let id = UUID()
    var shows: ID
    /// Where its card is; nil when it is not in the window.
    var place: CardPlace?
    var landed = false
}

private struct CrossingView<ID: Hashable, Page: View>: View {
    let crossing: Crossing<ID>
    let open: Bool
    /// The window, and the part of it the bars leave.
    let whole: CGRect
    let size: CGSize
    let still: Bool
    let landed: () -> Void
    let left: () -> Void
    let page: Page
    /// The ground is the window, or on its way there.
    @State private var grown: Bool
    @State private var pageShows: Bool
    @State private var faceShows: Bool
    /// It takes presses: not yet the second half of the double click that opened it.
    @State private var takes: Bool
    /// Counts the turns: the end of a way that was not gone to its end says nothing.
    @State private var turn = 0

    init(crossing: Crossing<ID>, open: Bool, whole: CGRect, size: CGSize, still: Bool, landed: @escaping () -> Void, left: @escaping () -> Void, @ViewBuilder page: () -> Page) {
        self.crossing = crossing
        self.open = open
        self.whole = whole
        self.size = size
        self.still = still
        self.landed = landed
        self.left = left
        self.page = page()
        _grown = State(initialValue: crossing.landed)
        _pageShows = State(initialValue: crossing.landed)
        _faceShows = State(initialValue: !crossing.landed)
        _takes = State(initialValue: crossing.landed)
    }

    var body: some View {
        let card = crossing.place
        let rect = grown || card == nil ? whole : card!.rect
        let shape = GroundShape(rect: rect, top: grown ? 0 : card?.top ?? 0, bottom: grown ? 0 : card?.bottom ?? 0)
        ZStack(alignment: .topLeading) {
            if let card, !(crossing.landed && open) {
                GroundShadow(rect: rect, top: grown ? 0 : card.top, bottom: grown ? 0 : card.bottom, far: grown)
            }
            shape.fill(.bg)
            if let card {
                shape.fill(card.ink).opacity(grown ? 0 : 1)
                if let face = card.face {
                    // As large as the card is: laid out again on the way, its words would wander.
                    face.frame(width: card.rect.width, height: card.rect.height).offset(x: rect.midX - card.rect.width / 2, y: rect.midY - card.rect.height / 2)
                        .opacity(faceShows ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            ZStack { page }
                .frame(width: size.width, height: size.height)
                // One picture, so that nothing on it shows through itself while it comes in.
                .compositingGroup()
                .opacity(pageShows ? 1 : 0)
                .clipShape(shape)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .opacity(card == nil && !pageShows ? 0 : 1)
        .allowsHitTesting(open && takes)
        .accessibilityHidden(!open)
        .onAppear {
            guard !grown else { return }
            // The page is made first and moves then: made on the way, it would take the first and
            // fastest part of the way with it.
            Task {
                try? await Task.sleep(for: .milliseconds(12))
                if turn == 0 { come() }
            }
        }
        .onChange(of: open) { if open { come() } else { leave() } }
    }

    private func come() {
        turn += 1
        let now = turn, arrive = { if turn == now { landed() } }
        takes = false
        Task {
            try? await Task.sleep(for: .seconds(Motion.doubleClick))
            if turn == now { takes = true }
        }
        guard crossing.place != nil else {
            grown = true
            faceShows = false
            withAnimation(.easeOut(duration: 0.22)) { pageShows = true } completion: { arrive() }
            return
        }
        withAnimation(.easeOut(duration: 0.12)) { faceShows = false }
        withAnimation(.easeOut(duration: 0.24).delay(0.06)) { pageShows = true }
        withAnimation(.travel) { grown = true } completion: { arrive() }
    }

    private func leave() {
        turn += 1
        let now = turn, go = { if turn == now { left() } }
        guard crossing.place != nil else {
            withAnimation(.easeOut(duration: 0.14)) { pageShows = false } completion: { go() }
            return
        }
        withAnimation(.easeOut(duration: 0.14)) { pageShows = false }
        withAnimation(.easeInOut(duration: 0.14).delay(0.1)) { faceShows = true }
        withAnimation(Motion.leaving) { grown = false } completion: { go() }
    }
}

/// The ground between a card and the window.
private struct GroundShape: Shape {
    var rect: CGRect
    var top: CGFloat
    var bottom: CGFloat

    var animatableData: AnimatablePair<CGRect.AnimatableData, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(rect.animatableData, AnimatablePair(top, bottom)) }
        set { rect.animatableData = newValue.first; top = newValue.second.first; bottom = newValue.second.second }
    }

    func path(in _: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous).path(in: rect)
    }
}

/// From a card's shadow to that of something held over the page.
private struct GroundShadow: View {
    let rect: CGRect
    let top: CGFloat
    let bottom: CGFloat
    let far: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let spread: CGFloat = far ? 0 : min(12, rect.height / 4)
        ZStack(alignment: .topLeading) {
            GroundShape(rect: rect.insetBy(dx: spread, dy: spread), top: top, bottom: bottom).fill(.black)
                .shadow(color: .black.opacity(scheme == .dark ? 0.8 : 0.2), radius: far ? 40 : 12, y: far ? 24 : 8)
            GroundShape(rect: rect.insetBy(dx: -1, dy: -1), top: top + (far ? 0 : 1), bottom: bottom + (far ? 0 : 1)).fill(.border)
        }
        .allowsHitTesting(false)
    }
}
