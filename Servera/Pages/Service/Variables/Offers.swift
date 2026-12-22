import SwiftUI

/// A field whose `$` may open the list of what its value can lead to.
struct Offer {
    let typed: TypedText
    let bounds: Anchor<CGRect>
    /// In a text of many lines the list stands at the line, not at the field.
    let lines: Bool
}

struct OfferPlace: PreferenceKey {
    static var defaultValue: [Offer] { [] }
    static func reduce(value: inout [Offer], nextValue: () -> [Offer]) { value += nextValue() }
}

extension View {
    /// Shows the list of the field that is typed in, over everything here: under the field, or above it
    /// where the window ends.
    func showsOffers() -> some View { modifier(OfferLayer()) }
}

private struct OfferLayer: ViewModifier {
    /// The page is as long as the list needs, or a press at its end would not arrive.
    @State private var reach: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .frame(minHeight: reach, alignment: .top)
            .overlayPreferenceValue(OfferPlace.self) { offers in
                GeometryReader { geo in
                    if let offer = offers.first(where: { $0.typed.focused }), offer.typed.offers {
                        let field = geo[offer.bounds]
                        let place = offer.lines ? offer.typed.place.offsetBy(dx: field.minX, dy: field.minY) : field
                        let seen = geo.bounds(of: .scrollView) ?? CGRect(origin: .zero, size: geo.size)
                        // The pill of changes floats over the foot of a page.
                        let below = seen.maxY - (offer.lines ? 8 : 80) - place.maxY - 6, above = place.minY - 6 - seen.minY - 8
                        let wanted = OfferList.height(offer.typed.matches.count)
                        let under = below >= min(wanted, 190) || below >= above
                        let height = max(OfferList.height(2), min(wanted, under ? below : above))
                        let width = min(max(320, offer.lines ? 0 : min(place.width, 440)), geo.size.width - 16)
                        let y = under ? place.maxY + 6 : place.minY - 6 - height
                        OfferList(typed: offer.typed)
                            .frame(width: width, height: height)
                            .background { RoundedRectangle(cornerRadius: Corner.menu, style: .continuous).fill(.surface).depth(.float, radius: Corner.menu) }
                            .onOver()
                            .onHover { offer.typed.listed = $0 }
                            .offset(x: min(max(place.minX, 0), max(0, (offer.lines ? field.maxX - 8 : geo.size.width) - width)), y: y)
                            .transition(.opacity)
                            .onChange(of: y + height + 8, initial: true) { _, end in reach = end > geo.size.height ? end : reach }
                            .onDisappear { reach = 0; offer.typed.listed = false }
                    }
                }
            }
    }
}

/// The variables a value can lead to, the likeliest first.
struct OfferList: View {
    let typed: TypedText
    /// In a sheet it stands on the page itself, and the finger chooses.
    var plain = false
    @Environment(\.dynamicTypeSize) private var size

    #if os(macOS)
    private static let row: CGFloat = 36
    #else
    private static let row: CGFloat = 44
    #endif

    static func height(_ count: Int) -> CGFloat { min(CGFloat(count) * row + 12, 7.5 * row + 12) }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(typed.matches.enumerated()), id: \.element.id) { i, match in
                        Button { typed.take(match.candidate) } label: {
                            HStack(spacing: 10) {
                                ReferenceMark(service: service(match.candidate), size: 16)
                                (Text(match.candidate.scope + "\u{200B}").foregroundStyle(.fgMuted) + Text(match.candidate.key.replacingOccurrences(of: "_", with: "_\u{200B}")).foregroundStyle(.fg))
                                    .type(.caption, mono: true).lineLimit(size.isAccessibilitySize ? 3 : 1).truncationMode(.middle)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .frame(minHeight: Self.row)
                            .background { if i == typed.active, !plain { RoundedRectangle(cornerRadius: Corner.control - 2, style: .continuous).fill(.surface3) } }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .onHover { if $0 { typed.active = i } }
                        .accessibilityLabel(match.candidate.scope + match.candidate.key)
                        .accessibilityAddTraits(i == typed.active ? .isSelected : [])
                    }
                }
                .padding(plain ? 0 : 6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: typed.active) { _, i in if typed.matches.indices.contains(i) { reader.scrollTo(typed.matches[i].id) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Variables to reference")
    }

    private func service(_ c: References.Candidate) -> References.Scope? {
        typed.references?.service(id: c.kind == .service ? c.service : c.kind == .shared ? nil : typed.service)
    }
}

/// Whose variable a reference leads to: the service's mark, or a globe for what all of them share.
struct ReferenceMark: View {
    let service: References.Scope?
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let service {
                ServiceIcon(kind: service.kind, template: service.template, icon: service.icon, sourceType: service.sourceType, repo: service.repo, image: nil, size: size)
            } else {
                Icon(.globe, size: size).foregroundStyle(.fgMuted)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
