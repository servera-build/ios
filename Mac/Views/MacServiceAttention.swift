import SwiftUI

/// A service's own "needs attention" items on its Overview (Attention.tsx): amber, each saying what
/// is wrong and opening the tab, and the settings section, where it is fixed.
struct MacServiceAttention: View {
    let context: ServiceContext
    let items: [ProjAttention]
    let showTab: (PanelTab) -> Void
    @State private var hovered: ProjAttention?

    var body: some View {
        HomeSection("Needs Attention") {
            CardList {
                ForEach(items, id: \.self) { item in
                    Button { open(item) } label: { row(item) }
                        .buttonStyle(.plain)
                        .background(hovered == item ? Theme.fg.opacity(0.04) : .clear)
                        .onHover { hovered = $0 ? item : (hovered == item ? nil : hovered) }
                }
            }
        }
    }

    private func row(_ item: ProjAttention) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.warning).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = item.detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 3) {
                Text(item.place)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(hovered == item ? Theme.fg : Theme.fgMuted)
            .padding(.top, 2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(.rect)
    }

    /// The tab where it is fixed, scrolled to its section (openAttention.ts).
    private func open(_ item: ProjAttention) {
        if let section = item.section { MacLinks.shared.serviceSection = (context.service.id, section) }
        showTab(PanelTab(slug: item.tab) ?? .overview)
    }
}
