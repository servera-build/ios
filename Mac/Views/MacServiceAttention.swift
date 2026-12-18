import SwiftUI

/// A service's own "needs attention" items on its Overview (Attention.tsx): amber, each saying what
/// is wrong and opening the tab, and the settings section, where it is fixed.
struct MacServiceAttention: View {
    let context: ServiceContext
    let items: [ProjAttention]
    let showTab: (PanelTab) -> Void
    @State private var hovered: ProjAttention?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MacOverviewHeading("Needs Attention").padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element) { index, item in
                    if index > 0 { Rectangle().fill(DS.border).frame(height: 1) }
                    Button { open(item) } label: { row(item) }
                        .buttonStyle(.plain)
                        .background(hovered == item ? DS.surface3 : .clear)
                        .onHover { hovered = $0 ? item : (hovered == item ? nil : hovered) }
                        .animation(.dsHover, value: hovered)
                }
            }
            .background(DS.surface2)
            .clipShape(.rect(cornerRadius: DS.Radius.panel, style: .continuous))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Needs attention")
    }

    private func row(_ item: ProjAttention) -> some View {
        HStack(alignment: .top, spacing: 12) {
            DSIcon(.triangleExclamationPoint, size: 16).foregroundStyle(DS.warning).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = item.detail, !detail.isEmpty {
                    Text(detail).ds(DS.Text.caption, leading: .snug).foregroundStyle(DS.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                Text(item.place)
                DSIcon(.chevronRight, size: 14)
            }
            .ds(DS.Text.caption, .medium)
            .foregroundStyle(hovered == item ? DS.fg : DS.fgMuted)
            .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(.rect)
    }

    /// The tab where it is fixed, scrolled to its section (openAttention.ts).
    private func open(_ item: ProjAttention) {
        if let section = item.section { MacLinks.shared.serviceSection = (context.service.id, section) }
        showTab(PanelTab(slug: item.tab) ?? .overview)
    }
}
