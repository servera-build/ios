import SwiftUI

/// An empty installation, or an empty workspace of someone with projects elsewhere: the first thing
/// can be added right here.
struct FirstApp: View {
    var workspace: String?
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(\.isWide) private var wide

    var body: some View {
        let mayAdd = AddSurface.mayAdd(nil, session, model)
        VStack(spacing: wide ? 32 : 24) {
            Text(workspace.map { "Nothing in \($0) yet" } ?? (mayAdd ? "Put your first app online" : "No projects yet"))
                .type(wide ? .display : .heading, .semibold)
                .foregroundStyle(.fg)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if mayAdd { AddSurface().onPane(radius: Corner.dialog) }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .modifier(InTheMiddle(on: !mayAdd))
    }
}

private struct InTheMiddle: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.containerRelativeFrame(.vertical) { height, _ in height * 0.7 } } else { content }
    }
}
