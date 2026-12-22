import SwiftUI

/// The place an older screen opens a service's data by: the new page.
struct DatabaseTab: View {
    let context: ServiceContext
    @Environment(InstallationModel.self) private var model

    var body: some View { DataPage(project: model.open(context.projectID), item: context.item, place: Place()) }
}
