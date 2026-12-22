import SwiftUI

/// The variables every service of the project can use.
struct SharedVariablesPane: View {
    let project: ProjectModel
    var body: some View { OldProjectPane(project: project, sections: [.variables]) }
}
