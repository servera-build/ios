import SwiftUI

/// Where the cards of a page are right now, for the page that grows out of one of them.
@MainActor
final class CardFrames {
    fileprivate(set) var frames: [AnyHashable: CGRect] = [:]
    nonisolated static let space = "stage"
}

extension EnvironmentValues {
    @Entry var cardFrames: CardFrames?
}

private struct CardMark: ViewModifier {
    let id: AnyHashable
    @Environment(\.cardFrames) private var cards

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CardFrames.space)) } action: { cards?.frames[id] = $0 }
            .onDisappear { cards?.frames[id] = nil }
    }
}

extension View {
    /// This card is what its page grows out of and goes back into.
    func card(_ id: some Hashable) -> some View { modifier(CardMark(id: AnyHashable(id))) }
}

/// Coming closer (docs/design.md, "Coming closer"): the card that was pressed grows until it is the
/// page, and what was around it moves past; going back shrinks it into the card again. From one
/// neighbour to the next it only changes over. Without the card in sight, or with less motion asked
/// for, the page fades in.
struct Approach<ID: Hashable, Stage: View, Near: View>: View {
    /// What is open, or nil for the stage alone.
    let open: ID?
    /// The name of its card on the stage.
    let card: (ID) -> AnyHashable
    let stage: Stage
    let near: (ID) -> Near

    @State private var cards = CardFrames()
    /// What is drawn: what is open, or what is on its way out.
    @State private var shown: ID?
    @State private var origin: CGRect?
    @State private var progress: CGFloat = 0
    /// What is open now, for what ends later: `open` there is what it was when the way began.
    @State private var latest: ID?
    /// The page covers the stage: the stage rests.
    @State private var covered = false
    @Environment(\.accessibilityReduceMotion) private var still

    init(open: ID?, card: @escaping (ID) -> some Hashable, @ViewBuilder stage: () -> Stage, @ViewBuilder near: @escaping (ID) -> Near) {
        self.open = open
        self.card = { AnyHashable(card($0)) }
        self.stage = stage()
        self.near = near
        // A window that opens on a page opens there, without the way to it.
        _shown = State(initialValue: open)
        _progress = State(initialValue: open == nil ? 0 : 1)
        _covered = State(initialValue: open != nil)
        _latest = State(initialValue: open)
    }

    var body: some View {
        GeometryReader { geo in
            let bounds = CGRect(x: -geo.safeAreaInsets.leading, y: -geo.safeAreaInsets.top,
                                width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                                height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
            ZStack {
                stage
                    .environment(\.cardFrames, cards)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .modifier(Passing(progress: still ? 0 : progress, about: anchor(in: geo.size)))
                    .opacity(covered ? 0 : 1)
                    .allowsHitTesting(open == nil)
                    .accessibilityHidden(open != nil)
                if let shown {
                    near(shown)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .modifier(Growing(progress: progress, from: origin, to: bounds))
                        .allowsHitTesting(open != nil)
                        .id(shown)
                        .transition(.opacity)
                }
            }
            .coordinateSpace(.named(CardFrames.space))
        }
        .onChange(of: open) { was, now in travel(from: was, to: now) }
    }

    private func anchor(in size: CGSize) -> UnitPoint {
        guard let origin, size.width > 0, size.height > 0 else { return .center }
        return UnitPoint(x: origin.midX / size.width, y: origin.midY / size.height)
    }

    private func travel(from was: ID?, to now: ID?) {
        latest = now
        switch (was, now) {
        case (nil, let now?):
            origin = cards.frames[card(now)]
            progress = 0
            shown = now
            // The page is made first and moves then: made on the way, it would take the first and
            // fastest part of the way with it.
            Task {
                try? await Task.sleep(for: .milliseconds(12))
                guard latest == now else { return }
                withAnimation(origin == nil || still ? .surface : .travel) { progress = 1 } completion: { if latest != nil { covered = true } }
            }
        case (_, nil):
            covered = false
            if let shown { origin = cards.frames[card(shown)] ?? origin }
            withAnimation(origin == nil || still ? .surface : Motion.Curve(0.4, 0, 0.2, 1).over(0.32)) { progress = 0 } completion: {
                if latest == nil { shown = nil }
            }
        case (_, let now?):
            withAnimation(.surface) { shown = now }
            progress = 1
        }
    }
}

/// What is around the card moves past while one comes closer to it.
private struct Passing: ViewModifier {
    let progress: CGFloat
    let about: UnitPoint

    func body(content: Content) -> some View {
        content.scaleEffect(1 + 0.18 * progress, anchor: about)
    }
}

/// The page's ground, from the card's to the whole window's, with the page coming in on it.
private struct Growing: ViewModifier, Animatable {
    var progress: CGFloat
    let from: CGRect?
    let to: CGRect

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            // One picture, so that no card shows its own shadow through itself while the page comes in.
            .compositingGroup()
            .opacity(from == nil ? progress : max(0, min(1, (progress - 0.15) / 0.6)))
            .background { Rectangle().fill(.bg).ignoresSafeArea().opacity(from == nil ? progress : min(1, progress / 0.12)) }
            .clipShape(GrowingShape(progress: progress, from: from ?? to, to: to))
    }
}

private struct GrowingShape: Shape {
    var progress: CGFloat
    let from: CGRect
    let to: CGRect

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in _: CGRect) -> Path {
        // Nothing to round or to cut once it is there.
        if progress >= 1 { return Path(to.insetBy(dx: -40, dy: -40)) }
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        let rect = CGRect(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY), width: mix(from.width, to.width), height: mix(from.height, to.height))
        return Path(roundedRect: rect, cornerRadius: mix(Corner.card, 0), style: .continuous)
    }
}
