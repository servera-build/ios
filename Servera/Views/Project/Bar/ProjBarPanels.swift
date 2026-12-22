import SwiftUI

/// What in the environment works but needs a person, by service (ProjectLayout.tsx, AttentionButton):
/// each item opens its service where it is fixed.
struct ProjAttentionList: View {
    let context: ProjectContext
    let items: [ProjCanvas.Item]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.service.name).font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                        CardList {
                            ForEach(item.attention ?? [], id: \.self) { a in
                                Button { open(item, a) } label: { row(a) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle("Needs Attention")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ a: ProjAttention) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.ui.footnote).foregroundStyle(Theme.warning).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(a.title).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).fixedSize(horizontal: false, vertical: true)
                if let detail = a.detail, !detail.isEmpty {
                    Text(detail).font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 3) {
                Text(a.place)
                Image(systemName: "chevron.right").font(.ui.caption2.weight(.semibold))
            }
            .font(.ui.caption)
            .foregroundStyle(Theme.fgSubtle)
            .padding(.top, 2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(.rect)
    }

    /// Opens the service's panel on the tab where the item is fixed.
    private func open(_ item: ProjCanvas.Item, _ a: ProjAttention) {
        dismiss()
        #if os(macOS)
        // The settings section where it is fixed comes into view (openAttention.ts).
        if let section = a.section { MacLinks.shared.serviceSection = (item.id, section) }
        #endif
        model.open(Destination(installationID: context.installation.id, projectID: context.project.id,
                               environmentID: context.environmentID, serviceID: item.id,
                               tab: PanelTab(slug: a.tab) ?? .overview))
    }
}

/// The environment's recent activity (ActivityFeed.tsx, ADR 0056): changes deployed together with
/// their note, and the other deployments of each service, newest first.
struct ProjActivityFeed: View {
    let context: ProjectContext
    let canvas: ProjCanvas?
    @State private var sets: [ProjChangeSets.ChangeSet]?
    @State private var failure: String?
    @State private var open: Set<UUID> = []

    private enum Item: Identifiable {
        case set(ProjChangeSets.ChangeSet)
        case deploy(String, ProjCanvas.Item.Deployment)

        var id: UUID { switch self { case .set(let s): s.id; case .deploy(_, let d): d.id } }
        var at: Date { switch self { case .set(let s): s.createdAt; case .deploy(_, let d): d.createdAt } }
    }

    var body: some View {
        ScrollView {
            Group {
                if let sets {
                    let items = items(sets)
                    if items.isEmpty {
                        ProjEmpty(text: "Nothing has happened here yet.")
                    } else {
                        // A plain list, as the dashboard's feed: no box, no dividers.
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(items) { item in
                                switch item {
                                case .set(let set): setRow(set)
                                case .deploy(let name, let d): deployRow(name, d)
                                }
                            }
                        }
                    }
                } else if let failure {
                    LoadableView(state: Loadable<Int>.failed(failure), retry: load) { _ in EmptyView() }
                } else {
                    OldSkeletonRows(rows: 5)
                }
            }
            .padding(16)
        }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            let answer: ProjChangeSets = try await context.client.get("/projects/\(context.project.id.uuidString)/change-sets", query: context.query)
            sets = answer.changeSets
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func items(_ sets: [ProjChangeSets.ChangeSet]) -> [Item] {
        let deploys = (canvas?.services ?? []).compactMap { s -> Item? in
            guard let d = s.deployment, d.changeSetId == nil else { return nil }
            return .deploy(s.service.name, d)
        }
        return Array((sets.map(Item.set) + deploys).sorted { $0.at > $1.at }.prefix(20))
    }

    private func deployRow(_ name: String, _ d: ProjCanvas.Item.Deployment) -> some View {
        let status = projDeploymentStatus(d.status)
        let trigger = triggerName(d.trigger)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            ProjDot(tone: status.tone, busy: status.busy)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(Text(name).fontWeight(.medium)) \(Text(status.label.lowercased()).foregroundStyle(Theme.fgMuted))")
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                Text([trigger, projRelative(d.createdAt)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgSubtle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 10)
    }

    // The status a change set shows: the one that needs a look first.
    private static let order = ["failed", "crashed", "queued", "waiting", "moving", "building", "deploying", "active", "removed"]

    private func setRow(_ set: ProjChangeSets.ChangeSet) -> some View {
        let status = set.deployments.map(\.status).min { (Self.order.firstIndex(of: $0) ?? 99) < (Self.order.firstIndex(of: $1) ?? 99) } ?? "removed"
        let names = Dictionary((canvas?.services ?? []).map { ($0.id, $0.service.name) }, uniquingKeysWith: { a, _ in a })
        let services = set.summary.isEmpty ? set.deployments.map { names[$0.serviceId] ?? "a service" } : set.summary.map(\.name)
        let count = set.summary.reduce(0) { $0 + $1.settings.count + $1.variables.count + $1.shared.count }
        let title = set.message.isEmpty ? "Changes to \(services.joined(separator: ", "))" : set.message
        let line = [set.author ?? "", set.message.isEmpty ? "" : services.joined(separator: ", "),
                    count > 0 ? projPlural(count, "change") : "", projRelative(set.createdAt)].filter { !$0.isEmpty }.joined(separator: " · ")
        let expanded = open.contains(set.id)
        let info = projDeploymentStatus(status)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                guard count > 0 else { return }
                withAnimation(.snappy) { if expanded { open.remove(set.id) } else { open.insert(set.id) } }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    ProjDot(tone: info.tone, busy: info.busy)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.ui.subheadline.weight(set.message.isEmpty ? .regular : .medium))
                            .foregroundStyle(Theme.fg)
                            .lineLimit(expanded ? nil : 1)
                        Text(line).font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if count > 0 {
                        Image(systemName: "chevron.right")
                            .font(.ui.caption2.weight(.semibold))
                            .foregroundStyle(Theme.fgSubtle)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(count > 0 ? .isButton : [])
            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(set.summary, id: \.serviceId) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            if set.summary.count > 1 { Text(s.name).font(.ui.caption.weight(.medium)).foregroundStyle(Theme.fgMuted) }
                            ForEach(s.settings, id: \.path) { f in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(ProjSetting.label(f.path)).foregroundStyle(Theme.fg)
                                    Spacer(minLength: 8)
                                    Text("\(ProjSetting.value(f.path, f.from) ?? "not set") → \(ProjSetting.value(f.path, f.to) ?? "not set")")
                                        .font(.ui.caption.monospaced())
                                        .foregroundStyle(Theme.fgMuted)
                                        .lineLimit(1)
                                }
                            }
                            ForEach(Array((s.variables + s.shared).enumerated()), id: \.offset) { i, v in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(v.key).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg)
                                    Spacer(minLength: 8)
                                    Text((i >= s.variables.count ? "shared, " : "") + v.change).foregroundStyle(Theme.fgMuted)
                                }
                            }
                        }
                    }
                }
                .font(.ui.caption)
                .padding(.leading, 20)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 10)
    }
}

/// Where alerts go (ProjectLayout.tsx, NotificationsButton): through the project's webhooks, until an
/// inbox exists. Shown on a wide window, as the dashboard shows it beside a laptop's bar.
struct ProjNotificationsNote: View {
    let openWebhooks: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Notifications").font(.ui.headline).foregroundStyle(Theme.fg)
            Text("Deploys, crashes and recoveries are sent through this project’s webhooks.")
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fgMuted)
                .multilineTextAlignment(.center)
            Button("Set up webhooks", action: openWebhooks)
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(Theme.fg)
        }
        .padding(24)
        .frame(width: 300)
    }
}
