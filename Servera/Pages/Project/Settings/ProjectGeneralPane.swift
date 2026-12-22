import SwiftUI

/// The project itself: its picture, its name, and deleting it.
struct ProjectGeneralPane: View {
    let project: ProjectModel
    var body: some View { OldProjectPane(project: project, sections: [.general, .danger]) }
}
