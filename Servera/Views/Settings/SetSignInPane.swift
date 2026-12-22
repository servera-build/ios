import SwiftUI

/// Settings → Sign-in (SignInSection.tsx): the identity providers people sign in with, the redirect
/// URI to register, and whether passwords stay for everyone. The server keeps every change here to
/// a dashboard session, so the actions open the dashboard.
struct SetSignInPane: View {
    @Environment(Session.self) private var session
    @State private var state: Loadable<SetSignInSettings> = .loading
    @State private var dashboard: SetDashboardOnly?

    var body: some View {
        SetPaneBody(pane: .signin) {
            SetSection(title: "Identity providers",
                       info: "People sign in with an account they already have: Google, Microsoft, Okta, Keycloak, any OpenID Connect or SAML provider, or GitHub through this installation's GitHub App. A new person needs an invitation, unless a provider's e-mail domain or groups give them a workspace.") {
                SmallButton(title: "Add Provider") { dashboard = SetDashboardOnly(title: "Add Provider", pane: "signin") }
            } content: {
                LoadableView(state: state, skeletonRows: 2, retry: load) { s in
                    VStack(alignment: .leading, spacing: 18) {
                        CardList {
                            if s.providers.isEmpty { OldEmptyRow(text: "None yet: everyone signs in with a password.") }
                            ForEach(s.providers) { row($0) }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Redirect URI").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                            SetCopyField(value: s.redirectUri, label: "Copy the redirect URI")
                            Text("Give this to the provider when you register Servera there.").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                        }
                    }
                }
            }
            if let s = state.value, !s.providers.isEmpty {
                SetSection("Passwords") {
                    CardList {
                        // The words beside the switch, not as its label: the Mac's switch shows no label.
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    SetDot(tone: s.policy.providersOnly ? Theme.success : Theme.fgSubtle)
                                    Text("Only through identity providers").font(.ui.subheadline).foregroundStyle(Theme.fg)
                                }
                                Text("The installation's administrators keep their password, in case a provider is down.")
                                    .font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 12)
                            Toggle("Only through identity providers",
                                   isOn: Binding(get: { s.policy.providersOnly },
                                                 set: { _ in dashboard = SetDashboardOnly(title: "Only through identity providers", pane: "signin") }))
                                .labelsHidden()
                                .tint(Theme.success)
                        }
                        .padding(.horizontal, KitInset.row)
                        .padding(.vertical, 12)
                    }
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .dashboardOnly($dashboard)
    }

    private func row(_ p: SetSignInProvider) -> some View {
        SetItemRow(title: p.name, detail: detail(p)) {
            switch p.kind {
            case "github": SetMark(name: "logo-github")
            case "saml": SetMark(name: "checkmark.shield", tone: Theme.fgMuted)
            default: SetMark(name: "key", tone: Theme.fgMuted)
            }
        } trailing: {
            SetMoreMenu(label: "More for \(p.name)") { menu(p) }
        }
        .contextMenu { menu(p) }
    }

    @ViewBuilder
    private func menu(_ p: SetSignInProvider) -> some View {
        Button("Edit", systemImage: "pencil") { dashboard = SetDashboardOnly(title: "Edit \(p.name)", pane: "signin") }
        Button("Remove", systemImage: "trash", role: .destructive) { dashboard = SetDashboardOnly(title: "Remove \(p.name)", pane: "signin") }
    }

    private func detail(_ p: SetSignInProvider) -> String {
        var line = p.kind == "github" ? "GitHub, through the installation's app"
            : p.kind == "saml" ? "SAML · \(Self.host(p.samlMetadataUrl).isEmpty ? "metadata pasted" : Self.host(p.samlMetadataUrl))"
            : Self.host(p.issuer)
        if !p.allowedDomains.isEmpty { line += " · " + p.allowedDomains.map { "@" + $0 }.joined(separator: ", ") }
        if let id = p.joinWorkspaceId {
            line += " · joins \(session.workspaces.first { $0.id == id }?.name ?? "a workspace") as \(p.joinRole)"
        }
        if !p.groupMappings.isEmpty { line += " · \(setCount(p.groupMappings.count, "group", "groups"))" }
        if p.scim { line += " · SCIM" }
        return line
    }

    private static func host(_ address: String?) -> String {
        guard let address, !address.isEmpty else { return "" }
        return URL(string: address)?.host() ?? address
    }

    private func load() async {
        state = setApply(await setFetch(session.client, "/settings/sign-in"), to: state)
    }
}
