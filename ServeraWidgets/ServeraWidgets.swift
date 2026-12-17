import SwiftUI
import WidgetKit

/// The app's widgets: how the installation in view is doing, and a deploy started on the phone as
/// a Live Activity (ADRs 0075 and 0077 in servera-build/servera).
@main
struct ServeraWidgets: WidgetBundle {
    var body: some Widget {
        StatusWidget()
        DeployActivityWidget()
    }
}
