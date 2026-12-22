import SwiftUI

/// The place the older settings open a database's own rows by: the new pane.
struct DatabaseSettingsSection: View {
    let context: ServiceContext
    @Environment(InstallationModel.self) private var model

    var body: some View { DatabasePane(project: model.open(context.projectID), item: context.item) }
}
