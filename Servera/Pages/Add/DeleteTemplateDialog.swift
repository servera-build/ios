import SwiftUI

/// Whether a saved template should go, wherever it is listed.
struct DeleteTemplateDialog: View {
    let template: SavedTemplate
    let delete: () async throws -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        QuestionFrame("Delete \(template.name)?", text: "It cannot be put back. Projects created from it stay as they are.", action: "Delete") {
            try await delete()
            dismiss()
        }
    }
}
