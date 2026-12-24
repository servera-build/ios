import SwiftUI

/// A service's mark, chosen as the dashboard's ServiceIcon chooses it: a database's logo, then the
/// logo of a known image, then what its source is (a repository, an image, code). Bare, never on a
/// tile of its own.
struct ServiceIcon: View {
    let kind: String
    let template: String?
    let icon: String?
    let sourceType: String?
    let repo: String?
    let image: String?
    var size: CGFloat = 28

    @Environment(\.colorScheme) private var scheme
    @Environment(RemoteMarks.self) private var remote: RemoteMarks?

    var body: some View {
        switch mark {
        case let .logo(name, lift):
            Image(name)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                // Logos drawn in dark ink are lifted on the dark appearance, as on the dashboard.
                .brightness(lift && scheme == .dark ? 0.45 : 0)
        case .github:
            Image("logo-github")
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.82, height: size * 0.82)
                .foregroundStyle(Theme.fg)
                .frame(width: size, height: size)
        case .gitlab:
            Image("brand-gitlab")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.82, height: size * 0.82)
                .foregroundStyle(Theme.fg)
                .frame(width: size, height: size)
        case let .mark(icon):
            TemplateMark(icon: icon, size: size)
        case let .glyph(icon):
            DSIcon(icon, size: size * 0.75, stroke: 1.75)
                .foregroundStyle(Theme.fg)
                .frame(width: size, height: size)
        }
    }

    private enum Mark {
        case logo(String, lift: Bool)
        case github, gitlab
        case mark(String)
        case glyph(Icons)
    }

    private static let logos: [String: (String, Bool)] = [
        "postgres": ("logo-postgresql", false),
        "redis": ("logo-redis", false),
        "valkey": ("logo-redis", false),
        "mysql": ("logo-mysql", true),
        "mariadb": ("logo-mariadb", true),
        "mongo": ("logo-mongodb", false),
        "nginx": ("logo-nginx", false),
        "rabbitmq": ("logo-rabbitmq", false),
        "adminer": ("logo-adminer", true),
    ]

    private var mark: Mark {
        if kind == "bucket" { return .glyph(.archive) }
        if let logo = Self.logos[template ?? ""] ?? Self.logos[icon ?? ""] { return .logo(logo.0, lift: logo.1) }
        // The mark of the template an app came from (stacks.go sets its icon), as the dashboard's.
        if let icon, TemplateMark.has(icon) || remote?.mark(icon) != nil { return .mark(icon) }
        if sourceType == "image", let logo = Self.logo(ofImage: image) { return .logo(logo.0, lift: logo.1) }
        if kind == "database" { return .glyph(.database) }
        switch sourceType {
        case "repo":
            // A bare "owner/name" is GitHub's; a server nobody knows is a branch.
            let repo = (repo ?? "").lowercased()
            return repo.contains("gitlab") ? .gitlab : repo.contains("://") && !repo.contains("github") ? .glyph(.gitBranch) : .github
        case "image": return .logo("logo-docker", lift: false)
        case "code": return .glyph(.braces)
        case "http": return .glyph(.globe)
        default: return .glyph(.box)
        }
    }

    /// The logo for an image name: postgres:18, bitnami/redis, … (an app running a known image).
    private static func logo(ofImage image: String?) -> (String, Bool)? {
        let name = (image ?? "").lowercased().split(separator: "@").first.map(String.init) ?? ""
        let bare = name.split(separator: ":").first.map(String.init) ?? ""
        for (key, logo) in logos where bare.split(separator: "/").contains(where: { $0.contains(key) }) {
            return logo
        }
        return nil
    }
}

extension ServiceIcon {
    init(_ preview: ServicePreview, size: CGFloat = 28) {
        self.init(kind: preview.kind, template: preview.template, icon: preview.icon, sourceType: preview.sourceType,
                  repo: preview.repo, image: preview.image, size: size)
    }

    init(_ item: CanvasService, size: CGFloat = 28) {
        let source = item.config?.source
        self.init(kind: item.service.kind, template: item.service.template, icon: item.service.icon,
                  sourceType: source?.type, repo: source?.repo, image: source?.image, size: size)
    }
}

/// A project's own logo. Without one there is nothing: the same mark beside every name would say
/// nothing.
struct ProjectLogo: View {
    let address: String?
    let installation: Installation
    var size: CGFloat = 32

    @State private var image: UIImage?

    var body: some View {
        if let address, !address.isEmpty {
            let shape = RoundedRectangle(cornerRadius: size >= 32 ? Corner.control : Corner.xs, style: .continuous)
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { Color.clear }
            }
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.border, lineWidth: image == nil ? 0 : 1))
            .accessibilityHidden(true)
            .task(id: address) {
                if let data = try? await installation.client().data(at: address) { image = UIImage(data: data) }
            }
        }
    }
}
