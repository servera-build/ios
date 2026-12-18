import SwiftUI

/// Settings → Sign-in (SignInSection.tsx): the identity providers people sign in with (OpenID
/// Connect, SAML and GitHub), the redirect URI to register, and whether passwords stay for everyone
/// or only the administrators. Every change asks for the password first (IdentityGate, ADR 0079).
struct SetSignInPane: View {
    @Environment(Session.self) private var session
    @Environment(IdentityGate.self) private var gate
    @State private var state: Loadable<SetSignInSettings> = .loading
    @State private var editing: SetSignInEdit?
    @State private var removing: SetSignInProvider?
    @State private var policyBusy = false
    @State private var policyPending: Bool?
    @State private var toast: Toast?

    var body: some View {
        SetPaneBody(pane: .signin) {
            SetSection(title: "Identity providers",
                       info: "People sign in with an account they already have: Google, Microsoft, Okta, Keycloak, any OpenID Connect or SAML provider, or GitHub through this installation's GitHub App. A new person needs an invitation, unless a provider's e-mail domain or groups give them a workspace.") {
                SmallButton(title: "Add Provider") { editing = SetSignInEdit(provider: nil) }
                    .disabled(state.value == nil)
            } content: {
                LoadableView(state: state, skeletonRows: 2, retry: load) { s in
                    VStack(alignment: .leading, spacing: 18) {
                        CardList {
                            if s.providers.isEmpty { EmptyRow(text: "None yet: everyone signs in with a password.") }
                            ForEach(s.providers) { row($0) }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Redirect URI").font(.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                            SetCopyField(value: s.redirectUri, label: "Copy the redirect URI")
                            Text("Give this to the provider when you register Servera there.").font(.caption).foregroundStyle(Theme.fgSubtle)
                        }
                    }
                }
            }
            if let s = state.value, !s.providers.isEmpty {
                SetSection("Passwords") { passwords(s) }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .toast($toast)
        .sheet(item: $editing) { edit in
            if let s = state.value {
                SetSignInProviderSheet(provider: edit.provider, redirectUri: s.redirectUri, samlEntityId: s.samlEntityId,
                                       samlAcsUrl: s.samlAcsUrl) { saved in
                    editing = nil
                    toast = Toast(text: "\(saved.name) saved")
                    Task { await load() }
                } onSCIMChanged: {
                    Task { await load() }
                }
                .identityGate()
            }
        }
    }

    // MARK: Providers

    private func row(_ p: SetSignInProvider) -> some View {
        SetItemRow(title: p.name, detail: detail(p)) {
            SetSignInMark(kind: p.kind)
        } trailing: {
            #if os(macOS)
            // The dashboard's two buttons, where there is room for them.
            SmallButton(title: "Edit") { editing = SetSignInEdit(provider: p) }
            Button { removing = p } label: { Image(systemName: "trash").foregroundStyle(Theme.fgMuted) }
                .buttonStyle(.plain)
                .help("Remove \(p.name)")
                .accessibilityLabel("Remove \(p.name)")
            #else
            SetMoreMenu(label: "More for \(p.name)") { menu(p) }
            #endif
        }
        .contextMenu { menu(p) }
        .setConfirm($removing, id: p.id, title: "Remove \(p.name)?", action: "Remove",
                    message: "People who signed in with it sign in another way from now on. Their accounts stay.") {
            Task { await remove(p) }
        }
    }

    @ViewBuilder
    private func menu(_ p: SetSignInProvider) -> some View {
        Button("Edit", systemImage: "pencil") { editing = SetSignInEdit(provider: p) }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) { removing = p }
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

    // MARK: Passwords

    private func passwords(_ s: SetSignInSettings) -> some View {
        let on = policyPending ?? s.policy.providersOnly
        return CardList {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        SetDot(tone: on ? Theme.success : Theme.fgSubtle)
                        Text("Only through identity providers").font(.subheadline).foregroundStyle(Theme.fg)
                    }
                    Text("The installation's administrators keep their password, in case a provider is down.")
                        .font(.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("Only through identity providers", isOn: Binding(get: { on }, set: { value in Task { await setPolicy(value) } }))
                    .labelsHidden()
                    .accessibilityIdentifier("providers-only")
            }
            .tint(Theme.success)
            .disabled(policyBusy)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: Calls

    private func load() async {
        state = setApply(await setFetch(session.client, "/settings/sign-in"), to: state)
    }

    private func setPolicy(_ on: Bool) async {
        policyBusy = true
        policyPending = on
        defer {
            policyBusy = false
            policyPending = nil
        }
        do {
            let p: SetSignInPolicy = try await gate.run {
                try await session.client.call("PUT", "/settings/sign-in/policy", body: SetSignInPolicy(providersOnly: on))
            }
            await load()
            toast = Toast(text: p.providersOnly ? "Passwords are for administrators only" : "Everyone can sign in with a password")
        } catch where !error.cancelled {
            toast = Toast(text: error.localizedDescription, failed: true)
        } catch {}
    }

    private func remove(_ p: SetSignInProvider) async {
        do {
            try await gate.run { try await session.client.delete("/settings/sign-in/providers/\(p.id.uuidString)") }
            toast = Toast(text: "\(p.name) removed")
            await load()
        } catch where !error.cancelled {
            toast = Toast(text: error.localizedDescription, failed: true)
        } catch {}
    }
}

/// The provider sheet's subject: a new one (nil) or one to change.
private struct SetSignInEdit: Identifiable {
    let id = UUID()
    let provider: SetSignInProvider?
}

/// A provider's mark, bare: GitHub's own, a shield for SAML, a key for OpenID Connect.
private struct SetSignInMark: View {
    let kind: String

    var body: some View {
        switch kind {
        case "github": SetMark(name: "logo-github")
        case "saml": SetMark(name: "checkmark.shield", tone: Theme.fgMuted)
        default: SetMark(name: "key", tone: Theme.fgMuted)
        }
    }
}

// MARK: - Adding or changing a provider

/// The providers the form knows by name (SignInSection.tsx, Preset): each fills the issuer from what
/// that provider calls it (a tenant, an Okta domain, a Keycloak realm) and says where Servera is
/// registered there. Anything else is a plain OpenID Connect issuer.
private enum SetSignInPreset: String, CaseIterable, Identifiable {
    case google, microsoft, okta, keycloak, oidc, saml, github
    var id: String { rawValue }

    var label: String {
        switch self {
        case .google: "Google"
        case .microsoft: "Microsoft Entra ID"
        case .okta: "Okta"
        case .keycloak: "Keycloak"
        case .oidc: "Another OpenID Connect provider"
        case .saml: "SAML 2.0 (ADFS, OneLogin, Shibboleth…)"
        case .github: "GitHub"
        }
    }

    /// The name on the button it starts with.
    var name: String {
        switch self {
        case .google: "Google"
        case .microsoft: "Microsoft"
        case .okta: "Okta"
        case .keycloak: "Keycloak"
        case .github: "GitHub"
        case .oidc, .saml: ""
        }
    }

    var kind: String { self == .github ? "github" : self == .saml ? "saml" : "oidc" }

    static let guide = "https://github.com/servera-build/servera/blob/main/docs/guides/sign-in.md"
    static let googleIssuer = "https://accounts.google.com"

    /// What a saved provider was made as, read back from its issuer (presetOf).
    static func of(_ p: SetSignInProvider?) -> (preset: Self, tenant: String, oktaDomain: String, kcBase: String, realm: String) {
        guard let p else { return (.google, "", "", "", "") }
        if p.kind == "github" { return (.github, "", "", "", "") }
        if p.kind == "saml" { return (.saml, "", "", "", "") }
        let issuer = p.issuer ?? ""
        if issuer.replacingOccurrences(of: #"/$"#, with: "", options: .regularExpression) == googleIssuer { return (.google, "", "", "", "") }
        if let m = match(#"^https://login\.microsoftonline\.com/([^/]+)/v2\.0/?$"#, issuer) { return (.microsoft, m[0], "", "", "") }
        if let m = match(#"^https://([^/]+\.(?:okta|oktapreview|okta-emea)\.com)/?$"#, issuer) { return (.okta, "", m[0], "", "") }
        if let m = match(#"^(https?://.+)/realms/([^/]+)/?$"#, issuer) { return (.keycloak, "", "", m[0], m[1]) }
        return (.oidc, "", "", "", "")
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "" }
    }
}

/// One group that gives a workspace, as the form edits it.
private struct SetSignInMappingRow: Identifiable {
    let id = UUID()
    var group: String
    var workspaceId: UUID?
    var role: String
}

private let setSignInRoles = [("viewer", "Viewer"), ("member", "Member"), ("admin", "Admin")]

/// Adding or changing an identity provider (ProviderForm): a new one starts from the provider it is
/// (Google, Microsoft, Okta, Keycloak, any OpenID Connect or SAML provider, GitHub), with the steps
/// that register Servera there; then what the sign-in button says, who may use it, the workspace it
/// gives, the groups that give workspaces and, for a saved one, its SCIM token.
private struct SetSignInProviderSheet: View {
    let provider: SetSignInProvider?
    let redirectUri: String
    let samlEntityId: String
    let samlAcsUrl: String
    let onSaved: (SetSignInProvider) -> Void
    let onSCIMChanged: () -> Void
    @Environment(Session.self) private var session
    @Environment(IdentityGate.self) private var gate
    @State private var picked: Bool
    @State private var preset: SetSignInPreset
    @State private var name: String
    @State private var issuer: String
    @State private var tenant: String
    @State private var oktaDomain: String
    @State private var kcBase: String
    @State private var realm: String
    @State private var clientId: String
    @State private var secret = ""
    @State private var domains: String
    @State private var trust: Bool
    @State private var join: UUID?
    @State private var role: String
    @State private var metadataUrl: String
    @State private var metadataXml = ""
    @State private var pasteXml: Bool
    @State private var groupsClaim: String
    @State private var mappings: [SetSignInMappingRow]
    @State private var requireGroup: Bool
    @State private var tenantProblem: String?
    @State private var failure: String?
    @State private var busy = false
    @State private var app: SetGitHubStatus.App?
    @State private var scimOn: Bool
    @State private var scimToken: SetScimToken?
    @State private var makingScim = false
    @State private var stoppingScim = false
    @State private var toast: Toast?

    init(provider: SetSignInProvider?, redirectUri: String, samlEntityId: String, samlAcsUrl: String,
         onSaved: @escaping (SetSignInProvider) -> Void, onSCIMChanged: @escaping () -> Void) {
        self.provider = provider
        self.redirectUri = redirectUri
        self.samlEntityId = samlEntityId
        self.samlAcsUrl = samlAcsUrl
        self.onSaved = onSaved
        self.onSCIMChanged = onSCIMChanged
        let initial = SetSignInPreset.of(provider)
        _picked = State(initialValue: provider != nil)
        _preset = State(initialValue: initial.preset)
        _name = State(initialValue: provider?.name ?? initial.preset.name)
        _issuer = State(initialValue: provider?.issuer ?? "")
        _tenant = State(initialValue: initial.tenant)
        _oktaDomain = State(initialValue: initial.oktaDomain)
        _kcBase = State(initialValue: initial.kcBase)
        _realm = State(initialValue: initial.realm)
        _clientId = State(initialValue: provider?.clientId ?? "")
        _domains = State(initialValue: (provider?.allowedDomains ?? []).joined(separator: ", "))
        _trust = State(initialValue: provider?.trustEmail ?? false)
        _join = State(initialValue: provider?.joinWorkspaceId)
        _role = State(initialValue: provider?.joinRole ?? "member")
        _metadataUrl = State(initialValue: provider?.samlMetadataUrl ?? "")
        _pasteXml = State(initialValue: provider?.hasSamlMetadata == true && (provider?.samlMetadataUrl ?? "").isEmpty)
        _groupsClaim = State(initialValue: provider?.groupsClaim ?? "")
        _mappings = State(initialValue: (provider?.groupMappings ?? []).map { SetSignInMappingRow(group: $0.group, workspaceId: $0.workspaceId, role: $0.role) })
        _requireGroup = State(initialValue: provider?.requireGroup ?? false)
        _scimOn = State(initialValue: provider?.scim ?? false)
    }

    private var kind: String { preset.kind }

    var body: some View {
        Group {
            if picked {
                SetSheet(title: provider.map { "Edit \($0.name)" } ?? "Add an identity provider",
                         cancel: provider == nil ? "Back" : "Cancel",
                         onCancel: provider == nil ? { picked = false; failure = nil; tenantProblem = nil } : nil,
                         action: provider == nil ? "Add Provider" : "Save", actionEnabled: ready, busy: busy,
                         run: { Task { await save() } }) {
                    form
                }
            } else {
                SetSheet(title: "Add an identity provider") {
                    CardList {
                        ForEach(SetSignInPreset.allCases) { p in
                            Button { pick(p) } label: {
                                SetItemRow(title: p.label) {
                                    SetSignInMark(kind: p.kind)
                                } trailing: {
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .toast($toast)
        .presentationDetents([.large])
        #if os(macOS)
        .frame(width: 520, height: 640)
        #endif
        .task(id: preset) {
            // GitHub's steps link to the installation's app, when there is one.
            guard preset == .github, provider == nil, app == nil else { return }
            let status: SetGitHubStatus? = try? await session.client.get("/github")
            app = status?.app
        }
    }

    /// The name follows the provider until someone types their own.
    private func pick(_ p: SetSignInPreset) {
        if name.isEmpty || name == preset.name { name = p.name }
        preset = p
        picked = true
    }

    private var ready: Bool {
        func has(_ s: String) -> Bool { !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard has(name) else { return false }
        switch preset {
        case .microsoft: guard has(tenant) else { return false }
        case .okta: guard has(oktaDomain) else { return false }
        case .keycloak: guard has(kcBase), has(realm) else { return false }
        case .oidc: guard has(issuer) else { return false }
        case .saml: guard pasteXml ? (provider?.hasSamlMetadata == true || has(metadataXml)) : has(metadataUrl) else { return false }
        case .google, .github: break
        }
        if kind == "oidc" { return has(clientId) && (provider != nil || !secret.isEmpty) }
        return true
    }

    // MARK: Form

    @ViewBuilder
    private var form: some View {
        if provider == nil { steps }
        switch preset {
        case .microsoft:
            SetField(label: "Directory (tenant) ID", text: Binding(get: { tenant }, set: { tenant = $0; tenantProblem = nil }),
                     placeholder: "00000000-0000-0000-0000-000000000000", hint: "On the app's Overview page, or your tenant's domain.",
                     error: tenantProblem)
        case .okta:
            SetField(label: "Okta domain", text: $oktaDomain, placeholder: "example.okta.com", keyboard: .URL)
        case .keycloak:
            SetSignInPair {
                SetField(label: "Keycloak address", text: $kcBase, placeholder: "https://auth.example.com", keyboard: .URL)
            } second: {
                SetField(label: "Realm", text: $realm, placeholder: "master")
            }
        case .oidc:
            SetField(label: "Issuer", text: $issuer, placeholder: "https://auth.example.com",
                     hint: "The provider's address: what comes before /.well-known/openid-configuration.", keyboard: .URL)
        case .saml:
            VStack(alignment: .leading, spacing: 10) {
                if pasteXml { metadataEditor } else {
                    SetField(label: "Metadata URL", text: $metadataUrl, placeholder: "https://idp.example.com/metadata",
                             hint: "Fetched now; save again to fetch a renewed certificate.", keyboard: .URL)
                }
                Button(pasteXml ? "Use a metadata URL instead" : "Paste the metadata XML instead") { pasteXml.toggle() }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .underline()
                    .foregroundStyle(Theme.fg)
            }
        case .google, .github:
            EmptyView()
        }
        if kind == "oidc" {
            SetSignInPair {
                SetField(label: "Client ID", text: $clientId)
            } second: {
                SetField(label: "Client secret", text: $secret, placeholder: provider?.hasSecret == true ? "Keep the saved secret" : "", secure: true)
            }
        }
        SetField(label: "Name on the button", text: Binding(get: { name }, set: { name = String($0.prefix(40)) }),
                 placeholder: "Company account", hint: "Continue with \(name.isEmpty ? "…" : name)", capitalization: .words)
        SetField(label: "E-mail domains", text: $domains, placeholder: "example.com",
                 hint: "Only these may sign in this way. Empty: any address with an account or invitation.", keyboard: .URL)
        SetSignInPair {
            SetSignInMenuField(label: "Without an invitation, join", selection: $join) {
                Text("No workspace: invitations only").tag(UUID?.none)
                ForEach(session.workspaces) { w in Text(w.name).tag(UUID?.some(w.id)) }
            }
        } second: {
            if join != nil {
                SetSignInMenuField(label: "As", selection: $role) {
                    ForEach(setSignInRoles, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
        }
        if preset == .oidc {
            SetSignInCheck(title: "Trust its e-mail addresses",
                           detail: "For a provider that does not say an address was checked. Only if you control who has an account there.",
                           isOn: $trust)
        }
        if kind != "github" {
            rule
            groups
        }
        if let provider, kind != "github" {
            rule
            scim(provider)
        }
        if let failure { SetProblemNote(summary: failure) }
    }

    private var rule: some View {
        Rectangle().fill(Theme.border).frame(height: 1)
    }

    private var metadataEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Identity provider metadata").font(.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            TextEditor(text: $metadataXml)
                .font(.caption.monospaced())
                .foregroundStyle(Theme.fg)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .scrollContentBackground(.hidden)
                .frame(height: 120)
                .padding(8)
                .overlay(alignment: .topLeading) {
                    if metadataXml.isEmpty {
                        Text("<EntityDescriptor …>").font(.caption.monospaced()).foregroundStyle(Theme.fgSubtle)
                            .padding(.horizontal, 13).padding(.vertical, 16).allowsHitTesting(false)
                    }
                }
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
            if provider?.hasSamlMetadata == true {
                Text("Empty keeps the saved metadata.").font(.caption).foregroundStyle(Theme.fgSubtle)
            }
        }
    }

    // MARK: Setup steps

    /// Where Servera is registered with each provider, and what to bring back from there (SetupSteps).
    private var steps: some View {
        let redirect = SetSignInStep.Extra.copy([(redirectUri, "Copy the redirect URI")])
        let list: [SetSignInStep]
        switch preset {
        case .google:
            list = [.init("In Google Cloud, open [Credentials](https://console.cloud.google.com/apis/credentials) → Create credentials → OAuth client ID → Web application"),
                    .init("Add this under Authorized redirect URIs", redirect),
                    .init("Paste the client ID and secret Google shows below")]
        case .microsoft:
            list = [.init("In Microsoft Entra, open [App registrations](https://entra.microsoft.com/#view/Microsoft_AAD_RegisteredApps/ApplicationsListBlade) → New registration"),
                    .init("Choose Web as the platform and add this redirect URI", redirect),
                    .init("Copy the tenant and client ID from its Overview, and make a client secret under Certificates & secrets")]
        case .okta:
            list = [.init("In the Okta Admin Console: Applications → Create App Integration → OIDC, Web Application"),
                    .init("Add this as the Sign-in redirect URI", redirect),
                    .init("Assign the people who may sign in, then copy the client ID and secret")]
        case .keycloak:
            list = [.init("In your realm: Clients → Create client, with Client authentication on"),
                    .init("Add this under Valid redirect URIs", redirect),
                    .init("Copy the client secret from the Credentials tab")]
        case .oidc:
            list = [.init("Register Servera with the provider as a web application"),
                    .init("Give it this redirect URI", redirect),
                    .init("Paste its issuer, client ID and secret below")]
        case .saml:
            list = [.init("Add Servera to the identity provider as a SAML application (a relying party trust in ADFS)"),
                    .init("Give it this entity ID and assertion consumer (ACS) URL",
                          .copy([(samlEntityId, "Copy the entity ID"), (samlAcsUrl, "Copy the ACS URL")])),
                    .init("Send the e-mail address as the NameID or a mail attribute, sign the assertions, and send groups if you map them"),
                    .init("Paste its metadata URL below")]
        case .github:
            let permissions = app?.permissionsUrl
            let settings = permissions?.replacingOccurrences(of: #"/permissions$"#, with: "", options: .regularExpression)
            list = [.init("In the \(settings.map { "[GitHub App's settings](\($0))" } ?? "GitHub App's settings"), add this as a Callback URL", redirect),
                    .init("Under \(permissions.map { "[Permissions](\($0))" } ?? "Permissions"), set Account permissions → Email addresses to Read-only")]
        }
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(list.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)").font(.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle).monospacedDigit()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(LocalizedStringKey(step.text)).font(.subheadline).foregroundStyle(Theme.fgMuted).tint(Theme.fg)
                            .fixedSize(horizontal: false, vertical: true)
                        if case .copy(let values) = step.extra {
                            ForEach(values, id: \.0) { SetCopyField(value: $0.0, label: $0.1) }
                        }
                    }
                }
            }
            Text(LocalizedStringKey("Stuck? The [sign-in guide](\(SetSignInPreset.guide)) goes through it."))
                .font(.caption).foregroundStyle(Theme.fgMuted).tint(Theme.fg)
                .padding(.leading, 20)
        }
    }

    // MARK: Groups

    /// Groups that give workspaces (GroupMappings): each names a group as the provider sends it, the
    /// workspace it gives and the role. A membership made by hand is never changed by them.
    @ViewBuilder
    private var groups: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Groups").font(.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                Spacer(minLength: 8)
                SmallButton(title: "Add Group", systemImage: "plus") {
                    mappings.append(SetSignInMappingRow(group: "", workspaceId: session.workspaces.first?.id, role: "member"))
                }
            }
            if mappings.isEmpty {
                Text("The provider's groups can give workspaces, and take them away when someone leaves a group.")
                    .font(.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 10) {
                    ForEach($mappings) { $m in mappingRow($m) }
                }
                SetField(label: kind == "saml" ? "Groups attribute" : "Groups claim", text: $groupsClaim, placeholder: "groups",
                         hint: kind == "saml" ? "Empty: groups, or the usual group attributes of ADFS and Shibboleth." : "Empty: groups.")
                SetSignInCheck(title: "Only people in these groups", detail: "Anyone else is turned away at sign-in.", isOn: $requireGroup)
            }
        }
    }

    private func mappingRow(_ m: Binding<SetSignInMappingRow>) -> some View {
        let id = m.wrappedValue.id
        let group = TextField("engineering", text: m.group)
            .font(.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .foregroundStyle(Theme.fg)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Theme.field, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
            .accessibilityLabel("Group")
        let workspace = SetSignInMenuField(label: nil, selection: m.workspaceId) {
            ForEach(session.workspaces) { w in Text(w.name).tag(UUID?.some(w.id)) }
        }
        .accessibilityLabel("Workspace")
        let roleMenu = SetSignInMenuField(label: nil, selection: m.role) {
            ForEach(setSignInRoles, id: \.0) { Text($0.1).tag($0.0) }
        }
        .accessibilityLabel("Role")
        let remove = Button { mappings.removeAll { $0.id == id } } label: {
            Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                .frame(width: 32, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove this group")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                group
                workspace
                roleMenu.frame(width: 112)
                remove
            }
            .frame(minWidth: 440)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    group
                    remove
                }
                HStack(spacing: 8) {
                    workspace
                    roleMenu.frame(width: 112)
                }
            }
        }
    }

    // MARK: SCIM

    /// SCIM provisioning (ScimRow): a token for the provider, shown once. The sheet keeps the provider
    /// as it was opened, so whether SCIM is on is followed here.
    private func scim(_ provider: SetSignInProvider) -> some View {
        SetStatus(tone: scimOn ? Theme.success : Theme.fgSubtle, title: "SCIM provisioning",
                  detail: "The provider adds people, deactivates them and keeps their groups.") {
            HStack(spacing: 8) {
                if scimOn {
                    Button("Turn Off") { stoppingScim = true }
                        .buttonStyle(.plain)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.fgMuted)
                        .padding(.horizontal, 6)
                        .confirmationDialog("Turn off SCIM provisioning?", isPresented: $stoppingScim, titleVisibility: .visible) {
                            Button("Turn Off", role: .destructive) { Task { await stopScim(provider) } }
                        } message: {
                            Text("The token stops working. Accounts and their workspaces stay as they are.")
                        }
                }
                SmallButton(title: scimOn ? "New Token" : "Turn On", busy: makingScim) { Task { await makeScim(provider) } }
            }
        }
        .sheet(item: $scimToken) { t in
            SetScimTokenSheet(token: t)
        }
    }

    // MARK: Calls

    private func save() async {
        tenantProblem = nil
        failure = nil
        func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        func nonEmpty(_ s: String) -> String? { s.isEmpty ? nil : s }
        var iss = trimmed(issuer)
        switch preset {
        case .google:
            iss = SetSignInPreset.googleIssuer
        case .microsoft:
            let t = trimmed(tenant)
            if ["common", "organizations", "consumers"].contains(t.lowercased()) {
                tenantProblem = "Use your own tenant: its Directory (tenant) ID or domain, not \"\(t)\"."
                return
            }
            iss = "https://login.microsoftonline.com/\(t)/v2.0"
        case .okta:
            let host = trimmed(oktaDomain)
                .replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"/+$"#, with: "", options: .regularExpression)
            iss = "https://\(host)"
        case .keycloak:
            let base = trimmed(kcBase).replacingOccurrences(of: #"/+$"#, with: "", options: .regularExpression)
            iss = "\(base.range(of: #"^https?://"#, options: .regularExpression) != nil ? base : "https://" + base)/realms/\(trimmed(realm))"
        case .oidc, .saml, .github:
            break
        }
        let oidc = kind == "oidc"
        let body = SetSaveSignInProvider(
            kind: kind,
            name: trimmed(name),
            issuer: oidc ? iss : nil,
            clientId: oidc ? trimmed(clientId) : nil,
            clientSecret: oidc && !secret.isEmpty ? secret : nil,
            allowedDomains: domains.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init).filter { !$0.isEmpty },
            // Entra never says an address was checked; a single tenant's addresses are the tenant's own.
            trustEmail: preset == .microsoft || (preset == .oidc && trust),
            joinWorkspaceId: join,
            joinRole: role,
            samlMetadataUrl: kind == "saml" && !pasteXml ? nonEmpty(trimmed(metadataUrl)) : nil,
            samlMetadata: kind == "saml" && pasteXml ? nonEmpty(trimmed(metadataXml)) : nil,
            groupsClaim: kind == "github" ? nil : nonEmpty(trimmed(groupsClaim)),
            groupMappings: kind == "github" ? [] : mappings.compactMap { m in
                guard let ws = m.workspaceId, !trimmed(m.group).isEmpty else { return nil }
                return SetSignInProvider.Mapping(group: m.group, workspaceId: ws, role: m.role)
            },
            requireGroup: kind != "github" && requireGroup)
        busy = true
        defer { busy = false }
        do {
            let saved: SetSignInProvider = try await gate.run {
                if let provider {
                    return try await session.client.call("PATCH", "/settings/sign-in/providers/\(provider.id.uuidString)", body: body)
                }
                return try await session.client.call("POST", "/settings/sign-in/providers", body: body)
            }
            onSaved(saved)
        } catch where !error.cancelled {
            failure = error.localizedDescription
        } catch {}
    }

    private func makeScim(_ provider: SetSignInProvider) async {
        makingScim = true
        defer { makingScim = false }
        do {
            let token: SetScimToken = try await gate.run {
                try await session.client.call("POST", "/settings/sign-in/providers/\(provider.id.uuidString)/scim-token", body: Empty())
            }
            scimToken = token
            scimOn = true
            onSCIMChanged()
        } catch where !error.cancelled {
            toast = Toast(text: error.localizedDescription, failed: true)
        } catch {}
    }

    private func stopScim(_ provider: SetSignInProvider) async {
        do {
            try await gate.run { try await session.client.delete("/settings/sign-in/providers/\(provider.id.uuidString)/scim-token") }
            scimOn = false
            onSCIMChanged()
            toast = Toast(text: "SCIM provisioning is off")
        } catch where !error.cancelled {
            toast = Toast(text: error.localizedDescription, failed: true)
        } catch {}
    }
}

/// A setup step's words (with links) and what it gives to copy.
private struct SetSignInStep {
    enum Extra { case copy([(String, String)]) }
    let text: String
    var extra: Extra?

    init(_ text: String, _ extra: Extra? = nil) {
        self.text = text
        self.extra = extra
    }
}

/// The SCIM base URL and token for the identity provider, shown once (ScimRow's dialog).
private struct SetScimTokenSheet: View {
    let token: SetScimToken

    var body: some View {
        SetSheet(title: "SCIM for this provider", cancel: "Done") {
            Text("Give both to the identity provider. The token is not shown again.")
                .font(.subheadline).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("SCIM base URL").font(.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                SetCopyField(value: token.url, label: "Copy the SCIM base URL")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Token").font(.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                SetCopyField(value: token.token, label: "Copy the token")
            }
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(width: 460)
        #endif
    }
}

/// Two fields side by side where the sheet is wide enough, one above the other on a phone.
private struct SetSignInPair<First: View, Second: View>: View {
    @ViewBuilder var first: First
    @ViewBuilder var second: Second

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                first.frame(maxWidth: .infinity)
                second.frame(maxWidth: .infinity)
            }
            .frame(minWidth: 440)
            VStack(alignment: .leading, spacing: 20) {
                first
                second
            }
        }
    }
}

/// A choice from the system's menu in a field's ground, label above, as the dashboard's Select.
private struct SetSignInMenuField<Value: Hashable, Options: View>: View {
    let label: String?
    @Binding var selection: Value
    @ViewBuilder var options: Options

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let label { Text(label).font(.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted) }
            Picker(label ?? "", selection: $selection) { options }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(Theme.fg)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 4)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
        }
    }
}

/// A checkbox with its title and the line under it, as the dashboard's CheckboxMark buttons.
private struct SetSignInCheck: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.body)
                    .foregroundStyle(isOn ? Theme.fg : Theme.fgSubtle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                    Text(detail).font(.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isOn)
    }
}
