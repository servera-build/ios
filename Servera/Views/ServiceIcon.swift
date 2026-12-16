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
        case let .mark(icon):
            TemplateMark(icon: icon, size: size)
        case let .symbol(name):
            Image(systemName: name)
                .font(.system(size: size * 0.66, weight: .regular))
                .foregroundStyle(Theme.fg)
                .frame(width: size, height: size)
        }
    }

    private enum Mark {
        case logo(String, lift: Bool)
        case github
        case mark(String)
        case symbol(String)
    }

    private static let logos: [String: (String, Bool)] = [
        "postgres": ("logo-postgresql", false),
        "redis": ("logo-redis", false),
        "valkey": ("logo-redis", false),
        "mysql": ("logo-mysql", true),
        "mariadb": ("logo-mariadb", true),
        "mongo": ("logo-mongodb", false),
    ]

    private var mark: Mark {
        if kind == "bucket" { return .symbol("archivebox") }
        if let logo = Self.logos[template ?? ""] ?? Self.logos[icon ?? ""] { return .logo(logo.0, lift: logo.1) }
        // The mark of the template an app came from (stacks.go sets its icon), as the dashboard's.
        if let icon, TemplateMark.has(icon) || remote?.mark(icon) != nil { return .mark(icon) }
        if sourceType == "image", let logo = Self.logo(ofImage: image) { return .logo(logo.0, lift: logo.1) }
        if kind == "database" { return .symbol("cylinder") }
        switch sourceType {
        case "repo":
            return (repo ?? "").contains("gitlab") ? .symbol("arrow.triangle.branch") : .github
        case "image": return .logo("logo-docker", lift: false)
        case "code": return .symbol("curlybraces")
        default: return .symbol("shippingbox")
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
                  repo: preview.repo, image: nil, size: size)
    }

    init(_ item: CanvasService, size: CGFloat = 28) {
        let source = item.config?.source
        self.init(kind: item.service.kind, template: item.service.template, icon: item.service.icon,
                  sourceType: source?.type, repo: source?.repo, image: source?.image, size: size)
    }
}

/// A project's logo, or, without one, the Servera mark drawn as an outline on a quiet square.
struct ProjectLogo: View {
    let address: String?
    let installation: Installation
    var size: CGFloat = 32

    @State private var image: UIImage?

    private var radius: CGFloat { size >= 32 ? Theme.control : 6 }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(.rect(cornerRadius: radius))
                    .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.border, lineWidth: 1))
            } else {
                RoundedRectangle(cornerRadius: radius)
                    .fill(Theme.surface3)
                    .frame(width: size, height: size)
                    .overlay {
                        MarkOutline()
                            .stroke(Theme.fgSubtle, style: StrokeStyle(lineWidth: size >= 48 ? 0.9 : 1.4, lineJoin: .round))
                            .frame(width: size * 0.72, height: size * 0.72)
                    }
            }
        }
        .accessibilityHidden(true)
        .task(id: address) {
            guard let address, !address.isEmpty else { image = nil; return }
            if let data = try? await installation.client().data(at: address) { image = UIImage(data: data) }
        }
    }
}

/// How long ago something happened, in the dashboard's words: "32 min ago", "9 hr ago".
func relativeTime(_ date: Date, now: Date = .now) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    switch seconds {
    case ..<60: return "just now"
    case ..<3600: return "\(Int(seconds / 60)) min ago"
    case ..<86_400: return "\(Int(seconds / 3600)) hr ago"
    case ..<(86_400 * 30):
        let days = Int(seconds / 86_400)
        return days == 1 ? "yesterday" : "\(days) days ago"
    default:
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
