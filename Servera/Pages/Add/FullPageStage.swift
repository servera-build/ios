import SwiftUI

/// A page that takes the whole window for a while: making a project, bringing one in, or what an agent asks.
struct FullPageStage: View {
    let page: FullPage
    @Environment(Route.self) private var route

    var body: some View {
        switch page {
        case .newProject: NewProjectPage()
        case .importCompose(let project): ComposeImportPage(into: project)
        case .importRailway: RailwayImportPage()
        case .question(let id): ApprovePage(id: id) { next in if let next { route.settle { $0.page = .question(next) } } else { route.farther() } }
        }
    }
}
