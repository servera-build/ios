import SwiftUI

/// Who is told when something happens in the project.
struct WebhooksPane: View {
    let project: ProjectModel
    var body: some View { OldProjectPane(project: project, sections: [.webhooks]) }
}
