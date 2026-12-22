import SwiftUI

/// The keys that open this project alone.
struct AccessPane: View {
    let project: ProjectModel
    var body: some View { OldProjectPane(project: project, sections: [.tokens]) }
}
