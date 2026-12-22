import SwiftUI

/// Where code, images and messages come from or go to, by its own logo in its own colours, bare on
/// the surface. GitHub's is one colour and takes the text's; what has no logo has a mark.
struct BrandLogo: View {
    let brand: String
    var size: CGFloat = 20

    init(_ brand: String, size: CGFloat = 20) {
        self.brand = brand
        self.size = size
    }

    var body: some View {
        Group {
            switch brand {
            case "github": Image("logo-github").renderingMode(.template).resizable().scaledToFit().foregroundStyle(.fg)
            case "gitlab", "gitea", "forgejo", "docker", "slack", "discord", "telegram": Image("brand-\(brand)").resizable().scaledToFit()
            case "email": Icon(.mail, size: size).foregroundStyle(.fg)
            case "webhook": Icon(.webhook, size: size).foregroundStyle(.fg)
            case "git": Icon(.gitBranch, size: size).foregroundStyle(.fgMuted)
            default: Icon(.package, size: size).foregroundStyle(.fgMuted)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
