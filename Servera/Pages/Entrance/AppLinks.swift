import SwiftUI

enum AppLinks {
    static let privacy = URL(string: "https://servera.build/privacy")!
    static let support = URL(string: "https://servera.build/support")!
}

/// The privacy policy and the support page, which the App Store asks to be reachable in the app.
struct LegalLinks: View {
    var body: some View {
        HStack(spacing: 18) {
            Link("Privacy", destination: AppLinks.privacy)
            Link("Support", destination: AppLinks.support)
        }
        .type(.caption)
        .foregroundStyle(.fgSubtle)
    }
}
