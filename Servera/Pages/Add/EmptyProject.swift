import SwiftUI

/// What stands on the map of a project with nothing in it: Add itself.
struct EmptyProject: View {
    let project: ProjectModel
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide
    @State private var height: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            if AddSurface.mayAdd(project, session, model) {
                AddSurface(project: project, leave: { route.farther() })
                    .clipShape(.rect(cornerRadius: Corner.dialog, style: .continuous))
                    .background { RoundedRectangle(cornerRadius: Corner.dialog, style: .continuous).fill(.surface).depth(.raised, radius: Corner.dialog) }
                    .onOver()
                    // It leaves as one: its shadow does not show through it.
                    .compositingGroup()
                    .frame(maxWidth: 640)
                    .padding(.horizontal, wide ? 32 : 12)
                    .padding(.top, max(wide ? 16 : 8, (height - AddSurface.height) * 0.38))
                    .padding(.bottom, wide ? 24 : 8)
            } else {
                Text("Nothing here yet").type(.lead).foregroundStyle(.fgMuted).frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
}
