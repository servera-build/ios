import SwiftUI

/// The variables every service of the project can use, in the environment in view.
struct SharedVariablesPane: View {
    let project: ProjectModel
    var body: some View { VariablesEditor(project).id(project.environmentID) }
}
