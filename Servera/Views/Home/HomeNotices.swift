import SwiftUI

// What the Projects page says above the cards, for the installation's administrator, in the
// dashboard's order: a newer release or a recent upgrade (UpdateNotice), what is left to set up
// (SetupChecklist), and that backups stay on this server (OffsiteNotice).

/// The three notices above the projects; each shows only when it has something to say.
struct HomeNotices: View {
    /// Changes when the projects reload, so the notices follow what was just set up.
    let refresh: Int
    let openSettings: (SetPane) -> Void
    let openStep: (HomeWelcomeStep) -> Void
    @Environment(Session.self) private var session
    @State private var version: HomeVersionInfo?
    @State private var checklist: HomeChecklist?

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            if session.isAdmin {
                if let version { HomeUpdateNotice(version: version, openUpdates: { openSettings(.updates) }) { self.version = $0 } }
                if let checklist {
                    // This Mac's own installation (ADR 0099) is asked for none of it to begin with.
                    if session.installation.local == nil {
                        HomeSetupChecklist(checklist: checklist, openStep: openStep) { self.checklist = $0 }
                    }
                    HomeOffsiteNotice(checklist: checklist, openBackups: { openSettings(.backups) }) { self.checklist = $0 }
                }
            }
        }
        .task(id: "\(refresh)-\(session.isAdmin)") { await load() }
    }

    private func load() async {
        guard session.isAdmin else { return }
        #if DEBUG
        // UI tests show every notice (-homePreviewNotices YES): the local installation has none to show.
        if UserDefaults.standard.bool(forKey: "homePreviewNotices") {
            version = .preview
            checklist = HomeChecklist(dismissed: true, items: [], offsiteNotice: true)
            return
        }
        #endif
        if let v: HomeVersionInfo = try? await session.client.get("/system/version") { version = v }
        if let c: HomeChecklist = try? await session.client.get("/setup/checklist") { checklist = c }
    }
}

#if DEBUG
extension HomeVersionInfo {
    /// A newer release for the notice's look in UI tests.
    static let preview = HomeVersionInfo(
        current: "v0.1.0-rc.22", updateAvailable: true, mustUpdate: false,
        behind: [Release(version: "v0.1.0-rc.23", notes: "### Added\n- **Pair a phone.** …\n- **Workspaces.** …", publishedAt: .now)],
        latest: Release(version: "v0.1.0-rc.23", notes: "### Added\n- **Pair a phone.** …\n- **Workspaces.** …", publishedAt: .now),
        installed: nil, upgradedAt: nil, notice: nil)
}
#endif

/// A newer release, which can be put aside until the next one unless the installation is two
/// releases behind or the release fixes a security issue; or, once after an upgrade, what it
/// brought. Both lead to Settings → Updates.
struct HomeUpdateNotice: View {
    let version: HomeVersionInfo
    let openUpdates: () -> Void
    let changed: (HomeVersionInfo) -> Void
    @Environment(Session.self) private var session
    @State private var busy = false

    var body: some View {
        switch HomeReleaseNotes.notice(version) {
        case .available?:
            if let latest = version.latest {
                let behind = version.behind?.count ?? 0
                let security = (version.behind ?? []).contains { HomeReleaseNotes.fixesSecurity($0.notes) }
                let must = version.mustUpdate
                notice(
                    tone: must ? Theme.warning : Theme.fg,
                    icon: must ? "exclamationmark.triangle" : "sparkles",
                    title: must && behind >= 2 ? "Servera is \(behind) releases behind" : "Servera \(latest.version) is available",
                    detail: must && behind >= 2
                        ? "\(version.current) → \(latest.version). One upgrade takes you to the newest."
                        : security ? "It fixes a security issue."
                        : HomeReleaseNotes.summary(latest.notes).homeNonEmpty ?? "Released \(latest.publishedAt?.formatted(.dateTime.day().month(.abbreviated).year()) ?? "")"
                ) {
                    Button("Update", action: openUpdates).buttonStyle(HomeCompactButton(primary: true))
                    if !must {
                        close(label: "Not now") { DismissBody(dismissed: latest.version, seen: nil) }
                    }
                }
            }
        case .upgraded?:
            notice(tone: Theme.success, icon: "checkmark.circle", title: "Updated to \(version.current)",
                   detail: HomeReleaseNotes.summary(version.installed?.notes ?? "").homeNonEmpty ?? "See what it brought in its notes.") {
                Button("What’s New", action: openUpdates).buttonStyle(HomeCompactButton())
                close(label: "Close") { DismissBody(dismissed: nil, seen: version.current) }
            }
        case nil:
            EmptyView()
        }
    }

    struct DismissBody: Encodable, Sendable {
        let dismissed: String?
        let seen: String?
    }

    private func notice<Actions: View>(tone: Color, icon: String, title: String, detail: String,
                                       @ViewBuilder actions: () -> Actions) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                text(tone: tone, icon: icon, title: title, detail: detail)
                Spacer(minLength: 8)
                HStack(spacing: 6) { actions() }
            }
            VStack(alignment: .leading, spacing: 12) {
                text(tone: tone, icon: icon, title: title, detail: detail)
                HStack(spacing: 6) { actions() }.padding(.leading, 34)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func text(tone: Color, icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.ui.title3).foregroundStyle(tone).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui.body.weight(.semibold)).foregroundStyle(Theme.fg)
                Text(detail).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func close(label: String, body: @escaping () -> DismissBody) -> some View {
        Button {
            Task {
                busy = true
                defer { busy = false }
                if let v: HomeVersionInfo = try? await session.client.post("/system/version/notice", body: body()) { changed(v) }
            }
        } label: {
            Image(systemName: "xmark").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fgSubtle).frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(label)
    }
}

/// "Finish setting up", read from the real state: what is left of the first-run steps, each
/// opening its step. It goes when everything is done or when dismissed.
struct HomeSetupChecklist: View {
    let checklist: HomeChecklist
    let openStep: (HomeWelcomeStep) -> Void
    let changed: (HomeChecklist) -> Void
    @Environment(Session.self) private var session
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let done = checklist.items.filter(\.done).count
        if !checklist.dismissed, done < checklist.items.count {
            let left = checklist.items.filter { !$0.done }.compactMap { entry in HomeSetupItem.all[entry.id].map { (id: entry.id, item: $0) } }
            let finished = checklist.items.filter(\.done).compactMap { HomeSetupItem.all[$0.id]?.title }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    HStack(spacing: 8) {
                        Text("Finish setting up").font(.ui.body.weight(.semibold)).foregroundStyle(Theme.fg)
                        Text("\(done) of \(checklist.items.count)").font(.ui.body).foregroundStyle(Theme.fgMuted).monospacedDigit()
                    }
                    ProgressView(value: Double(done), total: Double(checklist.items.count))
                        .tint(Theme.success)
                        .frame(width: 72)
                        .accessibilityHidden(true)
                    Spacer()
                    Button {
                        Task {
                            struct Body: Encodable, Sendable { let dismissed: Bool }
                            if let c: HomeChecklist = try? await session.client.call("PUT", "/setup/checklist", body: Body(dismissed: true)) {
                                withAnimation(.snappy) { changed(c) }
                            }
                        }
                    } label: {
                        Image(systemName: "xmark").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fgSubtle).frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss the setup list")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: sizeClass == .regular ? 260 : 300), spacing: 12, alignment: .top)],
                          alignment: .leading, spacing: 0) {
                    ForEach(left, id: \.id) { entry in
                        Button { openStep(entry.item.step) } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Circle().strokeBorder(Theme.borderStrong, lineWidth: 1.5).frame(width: 18, height: 18).padding(.top, 1)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.item.title).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                                    Text(entry.item.why).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.ui.caption2.weight(.semibold)).foregroundStyle(Theme.fgSubtle).padding(.top, 3)
                            }
                            .padding(.vertical, 10)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if !finished.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "checkmark").font(.ui.caption2.weight(.bold)).foregroundStyle(Theme.success)
                        Text("Done: \(finished.joined(separator: ", "))").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Finish setting up")
        }
    }
}

/// Databases run and nothing is copied off this server, so losing it loses their data: said once,
/// plainly, until off-site backups are set up or the administrator keeps backups another way. While
/// the setup list shows (it has an off-site step), this stays out of the way.
struct HomeOffsiteNotice: View {
    let checklist: HomeChecklist
    let openBackups: () -> Void
    let changed: (HomeChecklist) -> Void
    @Environment(Session.self) private var session
    @State private var busy = false

    var body: some View {
        let setupShows = !checklist.dismissed && checklist.items.contains { !$0.done }
        if checklist.offsiteNotice, !setupShows {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Circle().fill(Theme.warning).frame(width: 10, height: 10)
                        Text("Backups stay on this server only").font(.ui.body.weight(.semibold)).foregroundStyle(Theme.fg)
                        HomeInfoButton(text: "Servera backs up every database each day, on this server. An off-site destination (S3-compatible storage or SFTP) gets encrypted copies, and for Postgres every minute of changes, so they survive losing the server.")
                    }
                    Text("If this server is lost, its backups go with it.")
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                        .padding(.leading, 20)
                }
                HStack(spacing: 8) {
                    Button(busy ? "Working…" : "I Back Up Elsewhere") {
                        Task {
                            struct Body: Encodable, Sendable { let offsiteNoticeDismissed: Bool }
                            busy = true
                            defer { busy = false }
                            if let c: HomeChecklist = try? await session.client.call("PUT", "/setup/checklist", body: Body(offsiteNoticeDismissed: true)) {
                                withAnimation(.snappy) { changed(c) }
                            }
                        }
                    }
                    .buttonStyle(HomeCompactButton(quiet: true))
                    .disabled(busy)
                    Button("Add Destination", action: openBackups).buttonStyle(HomeCompactButton())
                }
                .padding(.leading, 20)
            }
            .accessibilityElement(children: .contain)
        }
    }
}

/// The dashboard's size="md" buttons in a row of actions: the accent for the primary one, a quiet
/// surface for the rest, no surface at all for a ghost.
struct HomeCompactButton: ButtonStyle {
    var primary = false
    var quiet = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui.subheadline.weight(.medium))
            .foregroundStyle(primary ? Theme.accentFg : quiet ? Theme.fgMuted : Theme.fg)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background {
                if primary {
                    RoundedRectangle(cornerRadius: Theme.control).fill(Theme.accent.opacity(configuration.isPressed ? 0.85 : 1))
                } else if !quiet || configuration.isPressed {
                    RoundedRectangle(cornerRadius: Theme.control).fill(configuration.isPressed ? Theme.surface3 : Theme.surface2)
                }
            }
            .overlay {
                if !primary, !quiet { RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1) }
            }
            .fixedSize()
    }
}

/// A release's notes in a line (lib/releaseNotes.ts): the bold lead of each entry, Added first.
enum HomeReleaseNotes {
    enum Kind { case available, upgraded }

    static func headlines(_ notes: String) -> [String] {
        let order = ["added", "changed", "fixed", "security"]
        var bySection: [String: [String]] = [:]
        var section = ""
        for line in notes.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if let match = line.firstMatch(of: /^#{2,4}\s+(.+?)\s*$/) {
                section = String(match.1).lowercased()
                continue
            }
            guard let match = line.firstMatch(of: /^[-*]\s+\*\*(.+?)\*\*/), order.contains(section) else { continue }
            var lead = String(match.1).trimmingCharacters(in: .whitespaces)
            if lead.hasSuffix(".") || lead.hasSuffix(":") { lead.removeLast() }
            lead = lead.trimmingCharacters(in: .whitespaces)
            if lead.count > 48 { continue }
            bySection[section, default: []].append(lead)
        }
        return order.flatMap { bySection[$0] ?? [] }
    }

    /// "Functions · Functions scale to zero · 3 more": a release in about `budget` characters.
    static func summary(_ notes: String, max: Int = 3, budget: Int = 60) -> String {
        let all = headlines(notes)
        var shown: [String] = []
        for h in all.prefix(max) {
            if !shown.isEmpty, (shown + [h]).joined(separator: " · ").count > budget { break }
            shown.append(h)
        }
        if all.count - shown.count == 1, (shown + [all[shown.count]]).joined(separator: " · ").count <= budget + 24 {
            shown.append(all[shown.count])
        }
        let rest = all.count - shown.count
        return (shown + (rest > 0 ? ["\(rest) more"] : [])).joined(separator: " · ")
    }

    static func fixesSecurity(_ notes: String) -> Bool {
        notes.split(separator: "\n").contains { $0.firstMatch(of: /^#{2,4}\s+Security\s*$/) != nil }
    }

    /// Which notice shows, if any: a newer release first, then an upgrade of the last two weeks.
    static func notice(_ v: HomeVersionInfo, now: Date = .now) -> Kind? {
        if v.updateAvailable, let latest = v.latest, v.mustUpdate || v.notice?.dismissed != latest.version { return .available }
        if v.installed != nil, let at = v.upgradedAt, v.notice?.seen != v.current, now.timeIntervalSince(at) < 14 * 86_400 { return .upgraded }
        return nil
    }
}

extension String {
    /// The string, or nil when it is empty.
    var homeNonEmpty: String? { isEmpty ? nil : self }
}
