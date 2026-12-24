import SwiftUI

/// The projects the workspace saved as templates, for who may delete them. They are used from Add.
struct TemplatesDialog: View {
    let workspace: UUID
    let shelf: AddShelf
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: SavedTemplate?

    private var templates: [SavedTemplate] { shelf.saved[workspace]?.data ?? [] }

    var body: some View {
        DialogFrame("Templates") {
            #if os(macOS)
            DialogScroll { rows }.padding(.vertical, -6)
            #else
            rows.padding(.vertical, -6)
            #endif
        }
        .dialog(item: $deleting, size: .small) { template in
            DeleteTemplateDialog(template: template) { try await shelf.delete(template, from: workspace) }
        }
        // With the last one gone from it, the list has nothing left to do.
        .onChange(of: templates.isEmpty) { if templates.isEmpty { dismiss() } }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(templates) { template in
                if template.id != templates.first?.id { Hairline() }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.name).type(.body, .medium).foregroundStyle(.fg)
                        Text(template.about).type(.caption).foregroundStyle(.fgMuted).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    IconButton(.trash2, "Delete \(template.name)…") { deleting = template }.padding(.trailing, -10)
                }
                .padding(.vertical, 8)
                .frame(minHeight: Size.row)
            }
        }
    }
}
