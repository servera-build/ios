import SwiftUI

/// Settings → Cloudflare (CloudflareSection.tsx): the API token that lets Servera set up custom
/// domains; connected, each zone the token can edit with the custom domains Servera serves in it.
struct SetCloudflarePane: View {
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var model
    @State private var state: Loadable<SetCloudflare> = .loading
    @State private var replacing = false
    @State private var disconnecting = false
    @State private var open: Set<String>?
    @State private var toast: Toast?

    var body: some View {
        SetPaneBody(pane: .cloudflare) {
            LoadableView(state: state, skeletonRows: 3, retry: load) { st in
                VStack(alignment: .leading, spacing: 28) {
                    status(st)
                    if !st.connected || replacing {
                        SetCloudflareTokenForm(replacing: replacing) { fresh in
                            state = .loaded(fresh)
                            replacing = false
                        } cancel: { replacing = false }
                    }
                    if st.connected, st.error == nil, !st.zones.isEmpty { zones(st) }
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .toast($toast)
    }

    private func status(_ st: SetCloudflare) -> some View {
        let domains = st.domains ?? []
        let detail = !st.connected ? "Connect a token and custom domains on Cloudflare are set up from Servera, in one step you confirm."
            : st.error ?? "\(setCount(st.zones.count, "domain", "domains")) on Cloudflare, with \(domains.isEmpty ? "none" : "\(domains.count)") of your custom domains in \(st.zones.count == 1 ? "it" : "them")."
        return SetStatus(tone: !st.connected ? Theme.fgSubtle : st.error != nil ? Theme.warning : Theme.success,
                         title: !st.connected ? "Not connected" : st.error != nil ? "Cloudflare does not answer" : "Connected to Cloudflare",
                         detail: detail) {
            if st.connected, !replacing {
                HStack(spacing: 8) {
                    SmallButton(title: "Replace Token") { replacing = true }
                    Button("Disconnect") { disconnecting = true }
                        .font(.ui.subheadline.weight(.medium))
                        .foregroundStyle(Theme.fgMuted)
                        .confirmationDialog("Disconnect Cloudflare?", isPresented: $disconnecting, titleVisibility: .visible) {
                            Button("Disconnect", role: .destructive) { Task { await disconnect() } }
                        } message: {
                            Text("Servera forgets the token. Records it already set up stay in Cloudflare and keep working; Move Back needs the token, so connect again before moving a domain back. Delete the token in Cloudflare too if you no longer need it.")
                        }
                }
            }
        }
    }

    @ViewBuilder
    private func zones(_ st: SetCloudflare) -> some View {
        let domains = st.domains ?? []
        let used = st.zones.filter { z in domains.contains { $0.zone == z } }
        let unused = st.zones.filter { !used.contains($0) }
        // One zone in use opens by itself; with more, each opens on a tap.
        let opened = open ?? (used.count == 1 ? Set(used) : [])
        if !used.isEmpty {
            SetSection("In use", count: used.count,
                       info: "Domains on Cloudflare with custom domains of your services. Open one to see them; a domain's row opens its service. Set up by Servera: Servera made its DNS records and can put the old ones back from the service's settings.") {
                CardList {
                    ForEach(used, id: \.self) { z in
                        zone(z, domains.filter { $0.zone == z }, expanded: opened.contains(z)) {
                            var next = opened
                            if next.contains(z) { next.remove(z) } else { next.insert(z) }
                            withAnimation(.snappy) { open = next }
                        }
                    }
                }
            }
        }
        if !unused.isEmpty {
            SetSection("Not used yet", count: unused.count,
                       info: "Domains the token can edit that no service here uses. Add a custom domain under one of them to a service, and Servera offers to set up its DNS.") {
                CardList {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 4) {
                        ForEach(unused, id: \.self) { z in
                            Label(z, systemImage: "globe").font(.ui.subheadline).foregroundStyle(Theme.fgMuted).lineLimit(1)
                                .padding(.vertical, 6)
                        }
                    }
                    .padding(.horizontal, KitInset.row)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private func zone(_ zone: String, _ domains: [SetCloudflareDomain], expanded: Bool, toggle: @escaping () -> Void) -> some View {
        // Waiting for DNS after Servera set it up is on its way; one pointing elsewhere needs someone.
        let pending = domains.filter { !$0.live }
        let blocked = pending.filter { !$0.setUpByServera }.count
        let summary = pending.isEmpty ? (domains.count == 1 ? "Live" : "All live")
            : blocked > 0 ? "\(blocked) not pointed here" : "\(pending.count) waiting for DNS"
        return VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Image(systemName: "globe").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(zone).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                        Text(domains.count == 1 ? "1 domain" : "\(domains.count) domains").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                    }
                    Spacer(minLength: 8)
                    SetStateLabel(text: summary, tone: pending.isEmpty ? Theme.success : blocked > 0 ? Theme.warning : Theme.change)
                }
                .padding(.horizontal, KitInset.row)
                .padding(.vertical, 12)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(domains) { d in domainRow(d) }
                }
                .padding(.bottom, 6)
            }
        }
    }

    private func domainRow(_ d: SetCloudflareDomain) -> some View {
        Button {
            model.open(Destination(installationID: session.installation.id, projectID: d.projectId, environmentID: d.environmentId,
                                   serviceID: d.serviceId, tab: .settings))
        } label: {
            HStack(spacing: 10) {
                Rectangle().fill(Theme.borderStrong).frame(width: 1).padding(.leading, 23)
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.hostname).font(.ui.footnote.monospaced()).foregroundStyle(Theme.fg).lineLimit(1)
                    HStack(spacing: 6) {
                        ServiceIcon(kind: d.serviceKind, template: d.serviceTemplate, icon: d.serviceIcon, sourceType: d.sourceType,
                                    repo: d.repo, image: nil, size: 14)
                        Text("\(d.projectName) / \(d.serviceName)\(d.environmentName == "production" ? "" : " · \(d.environmentName)")")
                            .font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
                    }
                    domainState(d)
                }
                .padding(.vertical, 8)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
            }
            .padding(.trailing, 16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// Where the domain stands, in words: what was found the last time its DNS was checked.
    private func domainState(_ d: SetCloudflareDomain) -> some View {
        let (label, tone): (String, Color) = d.live ? (d.setUpByServera ? "Live, set up by Servera" : "Live", Theme.success)
            : d.setUpByServera ? ("Set up by Servera, waiting for DNS", Theme.change)
            : d.dnsState == "elsewhere" ? ("Points elsewhere", Theme.warning)
            : d.dnsState == "missing" ? ("No DNS record yet", Theme.warning)
            : d.dnsState == "error" ? ("Could not be checked", Theme.danger)
            : ("Not checked yet", Theme.fgSubtle)
        return HStack(spacing: 6) {
            SetDot(tone: tone)
            Text(label).font(.ui.caption).foregroundStyle(Theme.fgMuted)
        }
    }

    private func load() async {
        state = setApply(await setFetch(session.client, "/settings/cloudflare"), to: state)
    }

    private func disconnect() async {
        do {
            try await session.client.delete("/settings/cloudflare")
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// Connecting (or replacing) the token: the steps to make one, then the field.
private struct SetCloudflareTokenForm: View {
    let replacing: Bool
    let saved: (SetCloudflare) -> Void
    let cancel: () -> Void
    @Environment(Session.self) private var session
    @State private var token = ""
    @State private var busy = false
    @State private var done = false
    @State private var failure: String?

    var body: some View {
        SetSection(replacing ? "Replace the token" : "Connect",
                   info: "Servera stores the token encrypted and never shows it again. It needs only these two permissions, on the domains you serve from Servera.") {
            VStack(alignment: .leading, spacing: 16) {
                SetSteps(steps: [
                    "In Cloudflare, open [API Tokens](https://dash.cloudflare.com/profile/api-tokens) → **Create Custom Token**.",
                    "Permissions: **Zone → Zone → Read** and **Zone → DNS → Edit**.",
                    "Zone Resources: the domains you serve from Servera.",
                ])
                #if os(macOS)
                // The field and its buttons on one line, as the dashboard's form.
                HStack(alignment: .bottom, spacing: 8) {
                    SetField(label: "API token", text: $token, mono: true, secure: true, error: failure)
                    buttons.padding(.bottom, failure == nil ? 0 : 22)
                }
                #else
                SetField(label: "API token", text: $token, mono: true, secure: true, error: failure)
                buttons
                #endif
            }
        }
        .sensoryFeedback(.success, trigger: done) { _, new in new }
    }

    private var buttons: some View {
                HStack(spacing: 10) {
                    if replacing {
                        Button("Cancel") {
                            token = ""
                            cancel()
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                    Button {
                        Task { await save() }
                    } label: {
                        if busy { ProgressView().tint(Theme.accentFg) } else { Text(done ? "Connected" : replacing ? "Replace" : "Connect") }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                }
                #if os(macOS)
                .fixedSize()
                #endif
    }

    private func save() async {
        busy = true
        failure = nil
        defer { busy = false }
        do {
            struct Body: Encodable, Sendable { let token: String }
            let fresh: SetCloudflare = try await session.client.call("PUT", "/settings/cloudflare", body: Body(token: token))
            token = ""
            done = true
            saved(fresh)
        } catch {
            failure = error.localizedDescription
        }
    }
}
