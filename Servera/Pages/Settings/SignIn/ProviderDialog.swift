import SwiftUI

/// Adding a provider: which one, then what to do there and what to bring back. Or one that exists,
/// as it is saved.
struct ProviderDialog: View {
    let settings: SignInSettings
    let provider: SignInProvider?
    let saved: (SignInProvider) -> Void
    @State private var picked: ProviderPreset?
    @State private var app: GitHubApp?
    @State private var asked = false
    @Environment(Session.self) private var session

    struct GitHubApp: Decodable, Sendable { let permissionsUrl: String? }
    private struct GitHub: Decodable, Sendable { let app: GitHubApp? }

    var body: some View {
        Group {
            if let provider {
                ProviderSheet(preset: ProviderPreset(of: provider), provider: provider, settings: settings, app: app, back: nil, saved: saved)
            } else if let picked {
                ProviderSheet(preset: picked, provider: nil, settings: settings, app: app, back: { withAnimation(.panel) { self.picked = nil } }, saved: saved).dialogStep()
            } else {
                which.dialogStep()
            }
        }
        .takesOnePress(picked)
        .task {
            let github: GitHub? = try? await session.client.get("/github")
            app = github?.app
            asked = github != nil
        }
    }

    /// Why GitHub cannot be picked, if it cannot: it signs in through the installation's one GitHub App.
    private var withoutGitHub: String? {
        settings.providers.contains { $0.kind == "github" } ? "It is there already" : asked && app == nil ? "Needs a GitHub App first, in Sources" : nil
    }

    private var which: some View {
        DialogFrame("Add Provider") {
            VStack(spacing: 0) {
                ForEach(ProviderPreset.allCases) { preset in
                    let without = preset == .github ? withoutGitHub : nil
                    Button { withAnimation(.panel) { picked = preset } } label: {
                        HStack(spacing: 16) {
                            ProviderMark(preset: preset).frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.label).type(.body, .medium).foregroundStyle(.fg)
                                if let without { Text(without).type(.caption).foregroundStyle(.fgMuted) }
                            }
                            Spacer(minLength: 0)
                            if without == nil { Chevron() }
                        }
                        .padding(.horizontal, 24)
                        .frame(minHeight: Size.row)
                        .contentShape(.rect)
                    }
                    .buttonStyle(RowPressStyle())
                    .disabled(without != nil)
                }
            }
            .padding(.horizontal, -24)
            .padding(.bottom, -12)
        }
    }
}

private struct ProviderSheet: View {
    let preset: ProviderPreset
    let provider: SignInProvider?
    let settings: SignInSettings
    let app: ProviderDialog.GitHubApp?
    let back: (() -> Void)?
    let saved: (SignInProvider) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide
    @State private var proof: Proof?
    @State private var form: ProviderForm
    @State private var shared = false
    @State private var failure: Error?

    init(preset: ProviderPreset, provider: SignInProvider?, settings: SignInSettings, app: ProviderDialog.GitHubApp?, back: (() -> Void)?, saved: @escaping (SignInProvider) -> Void) {
        self.preset = preset
        self.provider = provider
        self.settings = settings
        self.app = app
        self.back = back
        self.saved = saved
        _form = State(initialValue: ProviderForm(preset, provider))
    }

    var body: some View {
        DialogFrame(provider?.name ?? "Set Up \(preset.label)") {
            #if os(macOS)
            // As tall as what is in it, up to what a small window holds.
            ViewThatFits(in: .vertical) {
                fields
                ScrollView { fields.padding(.trailing, 2) }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxHeight: 520)
            #else
            fields
            #endif
        } footer: {
            if let back {
                Link("Guide", destination: URL(string: "https://github.com/servera-build/servera/blob/main/docs/guides/sign-in.md")!).buttonStyle(.pill(.ghost))
                Button("Back", action: back).dialogButton()
            } else {
                Button("Cancel") { dismiss() }.dialogButton()
            }
            WorkButton(provider == nil ? "Add Provider" : "Save", .primary) { await save() }.keyboardShortcut(.defaultAction)
        }
        .modifier(Asking(proof: $proof))
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 20) {
            if provider == nil {
                walk
                if preset == .oidc || preset == .saml { name }
            } else {
                name
                given
            }
            who
            if let failure { Problem(failure, pane: "sign-in") }
        }
        .animation(.panel, value: form.domains.isEmpty)
        .animation(.panel, value: form.join)
        .animation(.panel, value: form.pasted)
    }

    // MARK: What there is to fill in

    private func plain(_ label: String, _ text: Binding<String>, prompt: String = "", hint: String? = nil, error: String? = nil, wants: String? = nil, secure: Bool = false) -> some View {
        FormField(label, hint: hint, error: error, wants: text.wrappedValue.trimmed.isEmpty ? wants : nil) {
            Field(label, text: text, prompt: prompt, secure: secure, wrong: error != nil)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
        }
    }

    private var name: some View {
        plain("Name", $form.name, prompt: "Company account", hint: "The sign-in page says “Continue with \(form.name.isEmpty ? "…" : form.name)”", wants: "Enter a name")
            .onChange(of: form.name) { _, now in if now.count > 40 { form.name = String(now.prefix(40)) } }
    }

    private func pair(@ViewBuilder _ content: () -> some View) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        return layout { content() }
    }

    /// What the provider gives back, by what that provider calls it.
    @ViewBuilder
    private var given: some View {
        switch preset {
        case .google: client
        case .microsoft:
            plain("Directory (tenant) ID", $form.tenant, prompt: "00000000-0000-0000-0000-000000000000",
                  error: shared ? "Everyone with a Microsoft account is in that one. Use the ID or the domain of your own." : nil, wants: "Enter the ID")
                .onChange(of: form.tenant) { shared = false }
            client
        case .okta:
            plain("Okta domain", $form.okta, prompt: "example.okta.com", wants: "Enter the domain")
            client
        case .keycloak:
            pair {
                plain("Keycloak address", $form.keycloak, prompt: "auth.example.com", wants: "Enter the address")
                plain("Realm", $form.realm, prompt: "master", wants: "Enter the realm")
            }
            client
        case .github: EmptyView()
        case .oidc:
            plain("Issuer", $form.issuer, prompt: "https://auth.example.com", hint: "What stands before /.well-known/openid-configuration", wants: "Enter the issuer")
            client
        case .saml:
            VStack(alignment: .trailing, spacing: 0) {
                if form.pasted {
                    FormField(provider == nil ? "XML" : "Metadata XML", hint: provider?.hasSamlMetadata == true ? "Empty keeps what it has" : nil,
                              wants: form.metadata.trimmed.isEmpty && provider?.hasSamlMetadata != true ? "Paste the XML" : nil) {
                        TextArea("Metadata XML", text: $form.metadata, prompt: "<EntityDescriptor …>", mono: true, lines: 4...8)
                    }
                } else {
                    plain(provider == nil ? "URL" : "Metadata URL", $form.metadataUrl, prompt: "https://idp.example.com/metadata", hint: provider == nil ? nil : "Read again on every save, for a renewed certificate", wants: "Enter the URL")
                }
            }
            .overlay(alignment: .topTrailing) {
                Button(form.pasted ? "Use Its URL" : "Paste XML") { form.pasted.toggle() }.buttonStyle(.plain).type(.body).foregroundStyle(.fgMuted)
            }
        }
    }

    private var client: some View {
        // Beside each other where they are pasted; a stored one is long, and is there to be read.
        let layout = wide && provider == nil ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        return layout {
            plain("Client ID", $form.clientId, wants: "Enter the ID")
            plain("Client secret", $form.secret, hint: provider?.hasSecret == true ? "Empty keeps the one it has" : nil, wants: provider?.hasSecret == true ? nil : "Enter the secret", secure: true)
        }
    }

    /// Who may sign in with it, and whether they need an invitation.
    @ViewBuilder
    private var who: some View {
        let some = !form.domainList.isEmpty
        plain("Email domains", $form.domains, prompt: "example.com", hint: some ? "Nobody else can sign in with it" : "Empty: everyone who has an account or an invitation")
        if some {
            HStack(alignment: .top, spacing: 12) {
                FormField("New people") {
                    PickerButton("New people", selection: $form.join, options: [(nil, "Need an invitation")] + session.workspaces.map { (UUID?.some($0.id), "Join \($0.name)") }, asField: true)
                }
                if form.join != nil { FormField("As") { JoinRolePicker(role: $form.role) }.frame(width: 128) }
            }
        }
        if preset == .oidc {
            TickRow("Trust its email addresses", note: "Only if you decide who has an account there", on: form.trust) { form.trust.toggle() } lead: {}
        }
    }

    // MARK: Where Servera is registered with each, what it is given there, and what comes back

    @ViewBuilder
    private var walk: some View {
        switch preset {
        case .google:
            SetupStep(1, "In Google Cloud, open [Credentials](https://console.cloud.google.com/apis/credentials), then Create credentials → OAuth client ID → Web application")
            redirect(2, "Add this under Authorized redirect URIs")
            SetupStep(3, "Bring back what Google shows") { given }
        case .microsoft:
            SetupStep(1, "In Microsoft Entra, open [App registrations](https://entra.microsoft.com/#view/Microsoft_AAD_RegisteredApps/ApplicationsListBlade), then New registration")
            redirect(2, "Choose Web as its platform, with this redirect URI")
            SetupStep(3, "Bring back the IDs from its Overview, and a new secret from Certificates & secrets") { given }
        case .okta:
            SetupStep(1, "In the Okta Admin Console, open Applications, then Create App Integration → OIDC → Web Application")
            redirect(2, "Add this as its sign-in redirect URI")
            SetupStep(3, "Assign the people who may sign in, and bring back what Okta shows") { given }
        case .keycloak:
            SetupStep(1, "In your realm, open Clients, then Create client, with client authentication on")
            redirect(2, "Add this under Valid redirect URIs")
            SetupStep(3, "Bring back the client’s ID, and its secret from the Credentials tab") { given }
        case .github:
            let permissions = app?.permissionsUrl
            redirect(1, "In the \(permissions.map { "[GitHub App’s settings](\($0.hasSuffix("/permissions") ? String($0.dropLast(12)) : $0))" } ?? "GitHub App’s settings"), add this as a callback URL")
            SetupStep(2, "Under \(permissions.map { "[Permissions](\($0))" } ?? "Permissions"), set Account permissions → Email addresses to Read-only")
        case .oidc:
            SetupStep(1, "Register Servera with the provider as a web application")
            redirect(2, "Give it this redirect URI")
            SetupStep(3, "Bring back what it shows") { given }
        case .saml:
            SetupStep(1, "Add Servera to the provider as a SAML application (in ADFS, a relying party trust)")
            SetupStep(2, "Give it these two") {
                FormField("Entity ID") { CopyField(settings.samlEntityId ?? "") }
                FormField("ACS URL") { CopyField(settings.samlAcsUrl ?? "") }
            }
            SetupStep(3, "Have it sign its assertions, and send the email address as the NameID or as mail")
            SetupStep(4, "Bring back its metadata") { given }
        }
    }

    private func redirect(_ number: Int, _ text: String) -> some View { SetupStep(number, text) { CopyField(settings.redirectUri) } }

    private func save() async {
        guard let proof else { return }
        if preset == .microsoft, form.sharedTenant { shared = true; return }
        failure = nil
        let body = SaveProvider(preset, form, of: provider)
        do {
            let answer: SignInProvider = try await proof.run {
                try await session.client.call(provider == nil ? "POST" : "PATCH", "/settings/sign-in/providers\(provider.map { "/\($0.id.uuidString)" } ?? "")", body: body)
            }
            dismiss()
            saved(answer)
        } catch is CancellationError {} catch { failure = error }
    }
}

/// The roles that signing in can give; an owner is made by a person.
struct JoinRolePicker: View {
    @Binding var role: String
    var body: some View { PickerButton("Role", selection: $role, options: [("viewer", "Viewer"), ("member", "Member"), ("admin", "Admin")], asField: true) }
}

/// One thing to do elsewhere, in its order; what it needs or gives stands under it.
private struct SetupStep<Content: View>: View {
    let number: Int
    let text: String
    @ViewBuilder var content: Content

    init(_ number: Int, _ text: String, @ViewBuilder content: () -> Content) {
        self.number = number
        self.text = text
        self.content = content()
    }

    private var linked: AttributedString {
        var words = (try? AttributedString(markdown: text)) ?? AttributedString(text)
        for run in words.runs where run.link != nil { words[run.range].underlineStyle = .single }
        return words
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").type(.body, .medium).monospacedDigit().foregroundStyle(.fgSubtle).frame(width: 14, alignment: .leading)
            VStack(alignment: .leading, spacing: 14) {
                Text(linked).type(.body).lineSpacing(3).foregroundStyle(.fg).tint(Ink.fg.color())
                    .fixedSize(horizontal: false, vertical: true)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension SetupStep where Content == EmptyView {
    init(_ number: Int, _ text: String) { self.init(number, text) { EmptyView() } }
}
