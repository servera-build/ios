import SwiftUI

/// Add in the project in view (⌘N): over a laptop's page where Search floats too, on a phone a sheet.
struct AddLayer: View {
    let project: ProjectModel
    var start: String?
    let close: () -> Void
    @State private var window = CGSize.zero

    var body: some View {
        FloatLayer(inset: EdgeInsets(top: window.height * 0.12, leading: 16, bottom: 16, trailing: 16), dims: true, close: close) {
            AddSurface(project: project, start: start, done: close, leave: close)
                .frame(width: min(640, max(320, window.width - 32)))
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { window = $0 }
    }
}

#if os(iOS)
/// Add on a phone: a sheet of one size, whatever is asked.
struct AddSheet: View {
    var project: ProjectModel?
    var start: String?
    var leave: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        AddSurface(project: project, start: start, done: { dismiss() }, leave: { dismiss() })
            .padding(.top, 8)
            .frame(maxHeight: .infinity, alignment: .top)
            .environment(\.ground, .over)
            .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
            .presentationDetents(size > .xxLarge ? [.large] : [.height(AddSurface.height + 16)])
            .presentationCornerRadius(Corner.dialog)
            .modifier(ToastLayer())
    }
}
#endif
