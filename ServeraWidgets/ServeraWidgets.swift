import SwiftUI
import WidgetKit

/// The app's widgets: how the installation in view is doing (ADR 0075 in servera-build/servera).
@main
struct ServeraWidgets: WidgetBundle {
    var body: some Widget {
        StatusWidget()
    }
}
