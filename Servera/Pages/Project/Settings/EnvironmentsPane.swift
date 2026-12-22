import SwiftUI

/// The project's environments, and the previews its pull requests get.
struct EnvironmentsPane: View {
    let project: ProjectModel
    var body: some View { OldProjectPane(project: project, sections: [.environments, .previews]) }
}
