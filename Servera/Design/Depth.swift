import SwiftUI

private struct DepthModifier: ViewModifier {
    let depth: Depth
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let layers = scheme == .dark ? depth.dark : depth.light
        content.background {
            ZStack {
                ForEach(Array(layers.enumerated()), id: \.offset) { _, layer in
                    if layer.blur == 0 {
                        // A hairline just outside the shape.
                        RoundedRectangle(cornerRadius: radius + layer.spread, style: .continuous)
                            .stroke(layer.color.color, lineWidth: layer.spread)
                            .padding(-layer.spread / 2)
                    } else {
                        // What casts the shadow lies under the shape that has it, in its colour: while the
                        // two fade in or out together it would show through.
                        RoundedRectangle(cornerRadius: max(0, radius + layer.spread), style: .continuous)
                            .fill(.surface)
                            .padding(0.5 - layer.spread)
                            .shadow(color: layer.color.color, radius: layer.blur / 2, x: layer.x, y: layer.y)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

extension View {
    /// The design's shadow under an opaque shape with these corners.
    func depth(_ depth: Depth, radius: CGFloat) -> some View {
        modifier(DepthModifier(depth: depth, radius: radius))
    }

    /// A pane's ground (docs/design.md, "Surfaces"): grey, softly round, without a line.
    func onPane(radius: CGFloat = Corner.card) -> some View { modifier(PaneGround(radius: radius)) }

    /// What floats over the page: opaque, a step lighter in the dark, so what stands on it moves up too.
    func onOver() -> some View { environment(\.ground, .over) }
}

private struct PaneGround: ViewModifier {
    let radius: CGFloat
    @Environment(\.ground) private var ground

    func body(content: Content) -> some View {
        content
            .environment(\.ground, ground.withPane)
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .background(.pane, in: .rect(cornerRadius: radius, style: .continuous))
    }
}

/// Glass, for the menus' kin that float over a page: the pill of places, the pill of changes.
struct Glass<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        #if os(macOS)
        content.glassEffect(.regular, in: shape)
        #else
        if #available(iOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.borderStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        }
        #endif
    }
}

extension View {
    func glass(in shape: some Shape = Capsule()) -> some View { modifier(Glass(shape: shape)) }
}
