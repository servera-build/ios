#if DEBUG
import ActivityKit
import SwiftUI
import WidgetKit

/// Every widget and the Live Activity in all their states, for pictures: `-widgets home|large|tinted|
/// standby|lock|activity`. The Home Screen, the Lock Screen and StandBy have the last word.
struct WidgetGallery: View {
    let page: String

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                switch page {
                case "large": ForEach([Glance.sample, .many], id: \.headline) { home($0, .systemLarge, 364, 382) }
                case "tinted": states(mode: .accented)
                case "standby": standby
                case "lock": lock
                case "activity": activity
                case "island": island
                default: states(mode: .fullColor)
                }
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(LinearGradient(colors: [Color(red: 0.35, green: 0.45, blue: 0.62), Color(red: 0.62, green: 0.5, blue: 0.55)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private func states(mode: WidgetRenderingMode) -> some View {
        ForEach(Array([Glance.sample, .one, .two, .many, .unknown, .out].enumerated()), id: \.offset) { index, glance in
            if index.isMultiple(of: 2) {
                HStack(spacing: 22) {
                    home(glance, .systemSmall, 170, 170, mode)
                    home([Glance.one, .named, .out][index / 2], .systemSmall, 170, 170, mode)
                }
            }
            home(glance, .systemMedium, 364, 170, mode)
        }
    }

    private func home(_ glance: Glance, _ family: WidgetFamily, _ width: CGFloat, _ height: CGFloat, _ mode: WidgetRenderingMode = .fullColor) -> some View {
        StatusView(glance: glance, family: family)
            .environment(\.widgetRenderingMode, mode)
            .padding(16)
            .frame(width: width, height: height)
            .background {
                if mode == .fullColor { Rectangle().fill(.bg) } else { Rectangle().fill(.ultraThinMaterial) }
            }
            .environment(\.colorScheme, mode == .fullColor ? scheme : .dark)
            .clipShape(.rect(cornerRadius: 26, style: .continuous))
    }

    @Environment(\.colorScheme) private var scheme

    private var standby: some View {
        ForEach([Glance.sample, .one, .many], id: \.headline) { glance in
            StatusView(glance: glance, family: .systemSmall, grounded: false).frame(width: 150, height: 150).padding(30).background(.black).environment(\.colorScheme, .dark)
        }
    }

    private var lock: some View {
        ForEach(Array([Glance.sample, .one, .two, .many, .unknown, .out].enumerated()), id: \.offset) { _, glance in
            VStack(spacing: 6) {
                StatusView(glance: glance, family: .accessoryInline).font(.system(size: 15, weight: .medium))
                HStack(spacing: 18) {
                    StatusView(glance: glance, family: .accessoryCircular).frame(width: 72, height: 72).background(.white.opacity(0.16)).clipShape(.circle)
                    StatusView(glance: glance, family: .accessoryRectangular).frame(width: 160, height: 72)
                }
            }
            .environment(\.widgetRenderingMode, .vibrant)
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
        }
    }

    private static let phases = ["queued", "building", "deploying", "active", "failed", "crashed", "cancelled", "skipped", "removed"]

    private var activity: some View {
        ForEach(Self.phases, id: \.self) { phase in
            DeployLine(attributes: .sample(phase == "deploying" ? "storefront-checkout-worker" : "api"), state: .init(phase: phase, since: Date.now.timeIntervalSince1970))
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .background(.bg, in: .rect(cornerRadius: 26, style: .continuous))
                .padding(.horizontal, 14)
        }
    }

    private var island: some View {
        ForEach(Self.phases.prefix(7), id: \.self) { phase in
            HStack {
                Mark().frame(width: 18, height: 18).foregroundStyle(.white)
                Spacer()
                ActivityRing(phase: DeployPhase(phase), size: 20)
            }
            .padding(.horizontal, 9)
            .frame(width: 210, height: 37)
            .background(.black, in: .capsule)
            .environment(\.colorScheme, .dark)
        }
    }
}

private extension DeployAttributes {
    static func sample(_ service: String) -> DeployAttributes {
        let id = UUID(), begun = Date.now.addingTimeInterval(-72)
        return DeployAttributes(installationID: id, projectID: id, environmentID: id, serviceID: id, deploymentID: id, service: service,
                                installation: "storefront", started: begun, begun: begun)
    }
}

private extension Glance {
    static let trouble: [Need] = [
        .init(id: "1", title: "api is down", reason: "It ran out of memory: it used 512 MB, the most it may.", place: "Storefront", broken: true, address: "/"),
        .init(id: "2", title: "pay.acme.dev does not answer", reason: "Its DNS record points to another server.", place: "Checkout", broken: true, address: "/"),
        .init(id: "3", title: "The last backup of postgres failed", reason: "No space left on the backup storage.", place: "Storefront", broken: false, address: "/"),
        .init(id: "4", title: "hel1-b is almost full", reason: "4.1 GB of 80 GB is free. Builds stop when it is full.", place: "", broken: false, address: "/"),
    ]
    static let one = Glance(state: .needs, count: 1, needs: [trouble[0]])
    static let named = Glance(name: "servera.example.com", state: .needs, count: 1, needs: [trouble[0]])
    static let two = Glance(name: "servera.example.com", state: .needs, count: 2, needs: Array(trouble[1...2]))
    static let many = Glance(state: .needs, count: 12, needs: trouble)
    static let unknown = Glance(name: "servera.example.com", state: .unknown, why: "Servera does not answer")
    static let out = Glance(state: .notConnected, why: "Open Servera to connect")
}
#endif
