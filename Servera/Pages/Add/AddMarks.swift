import SwiftUI

/// What stands at the start of a row, 20 points large: a line drawing, or the thing's own logo in its
/// own colours, bare.
struct AddMark: View {
    let mark: AddItem.Mark
    var size: CGFloat = 20

    var body: some View {
        switch mark {
        case .icon(let icon): Icon(icon, size: size).foregroundStyle(.fgMuted)
        case .done: DrawnCheck(size: size).foregroundStyle(.success)
        case .choice(let choice): Icon(choice.icon, size: size).foregroundStyle(.fgMuted)
        case .provider(let provider): ProviderLogo(provider: provider, size: size)
        case .database(let database): ServiceIcon(kind: "database", template: database.key, icon: database.icon, sourceType: nil, repo: nil, image: nil, size: size)
        case .template(let icon): TemplateMark(icon: icon, size: size)
        case .image(let image): ServiceIcon(kind: "app", template: nil, icon: nil, sourceType: "image", repo: nil, image: image, size: size)
        }
    }
}

extension AddChoice {
    var icon: Icons {
        switch self {
        case .git: .gitBranch
        case .folder: .folder
        case .database: .database
        case .template: .layoutGrid
        case .image: .container
        case .function: .braces
        case .cron: .clock
        case .bucket: .archive
        case .compose: .fileCode2
        case .railway: .trainFront
        case .dokploy: .arrowRightLeft
        case .empty: .squareDashed
        case .prompt: .bot
        }
    }
}

/// What a choice is about, said by the logos of what is behind it.
struct AddChoiceLogos: View {
    let choice: AddChoice
    private let size: CGFloat = 18

    var body: some View {
        HStack(spacing: 12) {
            switch choice {
            case .git: ForEach([AddProvider.github, .gitlab, .gitea], id: \.self) { ProviderLogo(provider: $0, size: size) }
            case .database: ForEach(["postgres", "mysql", "redis", "mongo"], id: \.self) { ServiceIcon(kind: "database", template: $0, icon: $0, sourceType: nil, repo: nil, image: nil, size: size) }
            case .template: ForEach(["wordpress", "ghost", "n8n", "grafana"], id: \.self) { TemplateMark(icon: $0, size: size) }
            case .image: Image("logo-docker").resizable().scaledToFit().frame(width: 20, height: 20)
            default: EmptyView()
            }
        }
        .accessibilityHidden(true)
    }
}

/// Where a repository is, by its own logo in its own colours; GitHub's is one colour and takes the
/// text's, and a server nobody knows is a branch.
private struct ProviderLogo: View {
    let provider: AddProvider
    let size: CGFloat

    var body: some View {
        Group {
            switch provider {
            case .github: Image("logo-github").resizable().renderingMode(.template).scaledToFit().foregroundStyle(.fg)
            case .git: Icon(.gitBranch, size: size).foregroundStyle(.fgMuted)
            case .gitea: ProviderShape(d: Self.gitea, box: 24).fill(Color(.sRGB, red: 0x60 / 255, green: 0x99 / 255, blue: 0x26 / 255))
            case .gitlab: ZStack { ForEach(Self.gitlab, id: \.d) { ProviderShape(d: $0.d, box: 25).fill(Shade($0.hex).color) } }
            case .forgejo:
                ZStack {
                    ForEach(Self.forgejo, id: \.d) { part in
                        ProviderShape(d: part.d, box: 212).stroke(Shade(part.hex).color, lineWidth: part.width * size / 212)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// GitLab's logo (gitlab-org/gitlab, app/assets/images/logo.svg, MIT).
    private static let gitlab: [(hex: UInt32, d: String)] = [
        (0xE24329, "m24.507 9.5-.034-.09L21.082.562a.896.896 0 0 0-1.694.091l-2.29 7.01H7.825L5.535.653a.898.898 0 0 0-1.694-.09L.451 9.411.416 9.5a6.297 6.297 0 0 0 2.09 7.278l.012.01.03.022 5.16 3.867 2.56 1.935 1.554 1.176a1.051 1.051 0 0 0 1.268 0l1.555-1.176 2.56-1.935 5.197-3.89.014-.01A6.297 6.297 0 0 0 24.507 9.5Z"),
        (0xFC6D26, "m24.507 9.5-.034-.09a11.44 11.44 0 0 0-4.56 2.051l-7.447 5.632 4.742 3.584 5.197-3.89.014-.01A6.297 6.297 0 0 0 24.507 9.5Z"),
        (0xFCA326, "m7.707 20.677 2.56 1.935 1.555 1.176a1.051 1.051 0 0 0 1.268 0l1.555-1.176 2.56-1.935-4.743-3.584-4.755 3.584Z"),
        (0xFC6D26, "M5.01 11.461a11.43 11.43 0 0 0-4.56-2.05L.416 9.5a6.297 6.297 0 0 0 2.09 7.278l.012.01.03.022 5.16 3.867 4.745-3.584-7.444-5.632Z"),
    ]
    /// Forgejo's logo (Caesar Schinas, CC BY-SA 4.0).
    private static let forgejo: [(hex: UInt32, width: CGFloat, d: String)] = [
        (0xFF6600, 25, "M64 174V76a50 50 0 0 1 50-50h20"),
        (0xD40000, 25, "M64 174v-30a50 50 0 0 1 50-50h20"),
        (0xFF6600, 15, "M130 26a18 18 0 1 0 36 0a18 18 0 1 0 -36 0z"),
        (0xD40000, 15, "M130 94a18 18 0 1 0 36 0a18 18 0 1 0 -36 0z"),
        (0xD40000, 15, "M46 186a18 18 0 1 0 36 0a18 18 0 1 0 -36 0z"),
    ]
    private static let gitea = "M4.209 4.603c-.247 0-.525.02-.84.088-.333.07-1.28.283-2.054 1.027C-.403 7.25.035 9.685.089 10.052c.065.446.263 1.687 1.21 2.768 1.749 2.141 5.513 2.092 5.513 2.092s.462 1.103 1.168 2.119c.955 1.263 1.936 2.248 2.89 2.367 2.406 0 7.212-.004 7.212-.004s.458.004 1.08-.394c.535-.324 1.013-.893 1.013-.893s.492-.527 1.18-1.73c.21-.37.385-.729.538-1.068 0 0 2.107-4.471 2.107-8.823-.042-1.318-.367-1.55-.443-1.627-.156-.156-.366-.153-.366-.153s-4.475.252-6.792.306c-.508.011-1.012.023-1.512.027v4.474l-.634-.301c0-1.39-.004-4.17-.004-4.17-1.107.016-3.405-.084-3.405-.084s-5.399-.27-5.987-.324c-.187-.011-.401-.032-.648-.032zm.354 1.832h.111s.271 2.269.6 3.597C5.549 11.147 6.22 13 6.22 13s-.996-.119-1.641-.348c-.99-.324-1.409-.714-1.409-.714s-.73-.511-1.096-1.52C1.444 8.73 2.021 7.7 2.021 7.7s.32-.859 1.47-1.145c.395-.106.863-.12 1.072-.12zm8.33 2.554c.26.003.509.127.509.127l.868.422-.529 1.075a.686.686 0 0 0-.614.359.685.685 0 0 0 .072.756l-.939 1.924a.69.69 0 0 0-.66.527.687.687 0 0 0 .347.763.686.686 0 0 0 .867-.206.688.688 0 0 0-.069-.882l.916-1.874a.667.667 0 0 0 .237-.02.657.657 0 0 0 .271-.137 8.826 8.826 0 0 1 1.016.512.761.761 0 0 1 .286.282c.073.21-.073.569-.073.569-.087.29-.702 1.55-.702 1.55a.692.692 0 0 0-.676.477.681.681 0 1 0 1.157-.252c.073-.141.141-.282.214-.431.19-.397.515-1.16.515-1.16.035-.066.218-.394.103-.814-.095-.435-.48-.638-.48-.638-.467-.301-1.116-.58-1.116-.58s0-.156-.042-.27a.688.688 0 0 0-.148-.241l.516-1.062 2.89 1.401s.48.218.583.619c.073.282-.019.534-.069.657-.24.587-2.1 4.317-2.1 4.317s-.232.554-.748.588a1.065 1.065 0 0 1-.393-.045l-.202-.08-4.31-2.1s-.417-.218-.49-.596c-.083-.31.104-.691.104-.691l2.073-4.272s.183-.37.466-.497a.855.855 0 0 1 .35-.077z"
}

/// An SVG path on a square of its own units.
struct ProviderShape: Shape {
    let d: String
    let box: CGFloat

    func path(in rect: CGRect) -> Path {
        let scale = rect.width / box
        return DSSVGPath.parse(d).applying(CGAffineTransform(scaleX: scale, y: scale))
    }
}
