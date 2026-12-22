import SwiftUI

/// A page that takes the whole window for a while: making a project, or bringing one in.
struct FullPageStage: View {
    let page: FullPage

    var body: some View {
        switch page {
        case .newProject: NewProjectPage()
        case .importCompose(let project): ComposeImportPage(into: project)
        case .importRailway: RailwayImportPage()
        }
    }
}
