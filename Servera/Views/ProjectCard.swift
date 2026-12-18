import SwiftUI

/// A project as the dashboard's Projects page shows it: its logo and name, a glance at the services
/// it runs on a dotted ground, and how its environments are doing.
struct ProjectCard: View {
    let project: ProjectSummary
    let installation: Installation
    let onStar: () -> Void
    /// Opens a service from its tile (the Mac, as the dashboard's tiles do); nil, the whole card is one button.
    var openService: ((UUID) -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ProjectLogo(address: project.logo, installation: installation, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .font(.ui.body.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if let description = project.description, !description.isEmpty {
                        Text(description)
                            .font(.ui.footnote)
                            .foregroundStyle(Theme.fgMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                StarButton(on: project.favorite ?? false, name: project.name, action: onStar)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 12)

            PreviewGround(services: project.preview ?? [], openService: openService)

            HStack(spacing: 12) {
                EnvLine(environments: project.environments ?? [])
                Spacer(minLength: 8)
                Text(relativeTime(project.lastActivity))
                    .foregroundStyle(Theme.fgSubtle)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .font(.ui.footnote)
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 6)
        }
        .padding(10)
        .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: Theme.panel).strokeBorder(Theme.border, lineWidth: 1))
        .contentShape(.rect(cornerRadius: Theme.panel))
        .accessibilityElement(children: .combine)
    }
}

/// The dotted ground with a tile for each service, as many as fit, the rest as "+N".
private struct PreviewGround: View {
    let services: [ServicePreview]
    var openService: ((UUID) -> Void)?

    var body: some View {
        let fit = fitPreview(services, slots: 8)
        ZStack {
            RoundedRectangle(cornerRadius: Theme.card).fill(Theme.bg.opacity(0.7))
            DottedGround().clipShape(.rect(cornerRadius: Theme.card))
            if services.isEmpty {
                Text("No services yet")
                    .font(.ui.footnote)
                    .foregroundStyle(Theme.fgSubtle)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Theme.surface2, in: .capsule)
            } else {
                CenteredFlow(spacing: 12) {
                    ForEach(fit.shown) { service in
                        if let openService {
                            ServiceTile(service: service)
                                .contentShape(.rect(cornerRadius: Theme.card))
                                .onTapGesture { openService(service.id) }
                                .hoverTip("\(service.name) · \(ServiceTile.state(service.status))")
                        } else {
                            ServiceTile(service: service)
                        }
                    }
                    if fit.more > 0 { MoreTile(count: fit.more) }
                }
                .frame(maxWidth: 260)
                .padding(.horizontal, 24)
            }
        }
        .frame(height: 172)
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// The services a preview of `slots` tiles shows. With more, the last tile is "+N"; failing and
/// deploying services are among those shown, in their order.
func fitPreview(_ services: [ServicePreview], slots: Int) -> (shown: [ServicePreview], more: Int) {
    guard services.count > slots else { return (services, 0) }
    let room = slots - 1
    func rank(_ s: ServicePreview) -> Int {
        s.status == "failed" || s.status == "crashed" ? 0 : PreviewDot.tone(s.status) != nil ? 1 : 2
    }
    let keep = Set(services.enumerated().sorted { rank($0.element) < rank($1.element) || (rank($0.element) == rank($1.element) && $0.offset < $1.offset) }
        .prefix(room).map(\.element.id))
    return (services.filter { keep.contains($0.id) }, services.count - room)
}

enum PreviewDot {
    /// A dot only for what needs an eye: red when failing, amber while on its way.
    static func tone(_ status: String?) -> Color? {
        switch status {
        case "failed", "crashed": Theme.danger
        case "queued", "building", "deploying": Theme.warning
        default: nil
        }
    }
}

private struct ServiceTile: View {
    let service: ServicePreview

    var body: some View {
        let tone = PreviewDot.tone(service.status)
        ServiceIcon(service, size: 28)
            .frame(width: 48, height: 48)
            .background(Theme.surface, in: .rect(cornerRadius: Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.borderStrong, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            .opacity(service.status == nil || service.status == "removed" ? 0.6 : 1)
            .overlay(alignment: .topTrailing) {
                if let tone {
                    StatusPip(tone: tone, pulsing: tone == Theme.warning)
                        .offset(x: 4, y: -4)
                }
            }
            .accessibilityLabel("\(service.name), \(Self.state(service.status))")
    }

    static func state(_ status: String?) -> String {
        switch status {
        case nil: "not deployed"
        case "active": "online"
        case "removed": "stopped"
        case let other?: other
        }
    }
}

private struct StatusPip: View {
    let tone: Color
    let pulsing: Bool
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(tone)
            .frame(width: 12, height: 12)
            .opacity(pulsing && dim ? 0.4 : 1)
            .overlay(Circle().strokeBorder(Theme.surface2, lineWidth: 2).padding(-2))
            .onAppear {
                guard pulsing else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true }
            }
    }
}

private struct MoreTile: View {
    let count: Int

    var body: some View {
        Text("+\(count)")
            .font(.ui.subheadline.weight(.medium).monospacedDigit())
            .foregroundStyle(Theme.fgMuted)
            .frame(width: 48, height: 48)
            .background(Theme.surface2, in: .rect(cornerRadius: Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
            .accessibilityLabel("\(count) more")
    }
}

/// "production · 4/4 online", or what is wrong there; other environments as "+1".
struct EnvLine: View {
    let environments: [EnvironmentSummary]

    var body: some View {
        if let main {
            HStack(spacing: 6) {
                Circle().fill(tone).frame(width: 6, height: 6)
                Text("\(Text(main.name).foregroundStyle(Theme.fg))\(Text(" · \(text)").foregroundStyle(main.failing > 0 ? Theme.danger : Theme.fgMuted))")
                    .lineLimit(1)
                if environments.count > 1 {
                    Text("+\(environments.count - 1)").foregroundStyle(Theme.fgSubtle)
                }
            }
        } else {
            Text("No environments").foregroundStyle(Theme.fgSubtle)
        }
    }

    private var main: EnvironmentSummary? {
        guard let first = environments.first else { return nil }
        let worst = environments.max { ($0.failing, $0.deploying) < ($1.failing, $1.deploying) } ?? first
        return worst.failing > 0 || worst.deploying > 0 ? worst : first
    }

    private var tone: Color {
        guard let main else { return Theme.fgSubtle }
        if main.failing > 0 { return Theme.danger }
        if main.deploying > 0 { return Theme.warning }
        return main.services > 0 && main.running == main.services ? Theme.success : Theme.fgSubtle
    }

    private var text: String {
        guard let main else { return "" }
        if main.failing > 0 { return "\(main.failing) failed" }
        if main.deploying > 0 { return "deploying" }
        if main.services == 0 { return "no services" }
        return "\(main.running)/\(main.services) online"
    }
}

private struct StarButton: View {
    let on: Bool
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: on ? "star.fill" : "star")
                .font(.system(size: 17))
                .foregroundStyle(on ? Theme.warning : Theme.fgSubtle)
                .frame(width: 36, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Remove \(name) from favorites" : "Add \(name) to favorites")
    }
}

/// A card's shape while projects load.
struct ProjectCardSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                SkeletonBlock(radius: Theme.control).frame(width: 32, height: 32)
                SkeletonBlock().frame(width: 120, height: 14)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 12)
            SkeletonBlock(radius: Theme.card).frame(height: 172).opacity(0.5)
            SkeletonBlock().frame(width: 160, height: 12)
                .padding(.horizontal, 12)
                .padding(.top, 14)
                .padding(.bottom, 8)
        }
        .padding(10)
        .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: Theme.panel).strokeBorder(Theme.border, lineWidth: 1))
    }
}
