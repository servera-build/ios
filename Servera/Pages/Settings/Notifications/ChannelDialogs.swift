import SwiftUI

/// Adding a channel: which kind, then only what that kind needs and where that is found.
struct AddChannelDialog: View {
    let settings: SetNotifications
    let reload: () async -> Void
    let saved: (SetChannel) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.pick
    @State private var bot = TelegramBot()

    private enum Step: Equatable { case pick, server, kind(ChannelKind), chat, secret(String, Bool) }

    var body: some View {
        Group {
            switch step {
            case .pick:
                DialogFrame("Add Channel") {
                    PickList {
                        ForEach(ChannelKind.allCases) { kind in
                            PickLine(kind.label) { step = kind == .email && !settings.smtp.configured ? .server : .kind(kind) } mark: { BrandLogo(kind.rawValue) }
                        }
                    }
                    .padding(.bottom, -8)
                }
            case .server:
                EmailServerForm(smtp: settings.smtp, title: "Set Up Email Server", text: "Servera needs one to send emails.", back: back) {
                    await reload()
                    step = .kind(.email)
                }
            case .kind(.telegram): TelegramTokenForm(bot: bot, back: back) { step = .chat }
            case .chat:
                TelegramForm(title: "Where Should @\(bot.found?.bot?.username ?? "your bot") Write?", bot: bot, channel: nil, settings: settings,
                             back: ("Back", { step = .kind(.telegram) }), saved: done)
            case .kind(.email): EmailForm(title: "Add Email Address", channel: nil, settings: settings, back: ("Back", back), saved: done)
            case .kind(let kind):
                AddressForm(title: kind == .webhook ? "Add Webhook" : "Connect \(kind.label)", kind: kind, channel: nil, settings: settings, back: ("Back", back), saved: done)
            case .secret(let secret, let arrived):
                DialogFrame("Copy the Signing Secret",
                            text: "\(arrived ? "The test arrived. " : "")Each request’s X-Servera-Signature is made with this secret, which is not shown again.") {
                    CopyField(secret, secret: false)
                } footer: {
                    Button("Done") { dismiss() }.modifier(MainDialogButton())
                }
            }
        }
        .transition(.opacity)
        .animation(.surface, value: step)
        .takesOnePress(step)
    }

    private func back() { step = .pick }

    private func done(_ channel: SetChannel, _ secret: String?) {
        if let secret { step = .secret(secret, channel.lastDeliveryAt != nil) } else { dismiss() }
        Task { await saved(channel) }
    }
}

/// Changing a channel.
struct EditChannelDialog: View {
    let channel: SetChannel
    let settings: SetNotifications
    let saved: (SetChannel) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var bot: TelegramBot

    init(channel: SetChannel, settings: SetNotifications, saved: @escaping (SetChannel) async -> Void) {
        self.channel = channel
        self.settings = settings
        self.saved = saved
        _bot = State(initialValue: TelegramBot(channel: channel))
    }

    var body: some View {
        let title = "Edit \(channel.name)"
        let back = ("Cancel", { dismiss() })
        switch ChannelKind(rawValue: channel.kind) ?? .webhook {
        case .telegram: TelegramForm(title: title, bot: bot, channel: channel, settings: settings, back: back, saved: done)
        case .email: EmailForm(title: title, channel: channel, settings: settings, back: back, saved: done)
        case let kind: AddressForm(title: title, kind: kind, channel: channel, settings: settings, back: back, saved: done)
        }
    }

    private func done(_ channel: SetChannel, _ secret: String?) {
        dismiss()
        Task { await saved(channel) }
    }
}

/// What every kind of channel comes down to: where it goes (the fields of its kind), what it is told,
/// and a test on the way in, so that one nobody can be reached through is not saved by mistake.
struct ChannelForm<Fields: View>: View {
    let title: String
    let kind: ChannelKind
    /// The one being changed; without it, one is added.
    let channel: SetChannel?
    let settings: SetNotifications
    /// Where it goes. On a change, only what is new.
    let target: ChannelTarget
    /// Enough is typed to try it.
    let ready: Bool
    let back: (label: String, go: () -> Void)
    let saved: (SetChannel, String?) -> Void
    @ViewBuilder var fields: Fields
    @Environment(Session.self) private var session
    /// As it was typed; until then it follows where the channel goes.
    @State private var name: String?
    @State private var scope: ChannelScope
    @State private var tried = Tried()
    private let was: ChannelScope?

    init(_ title: String, kind: ChannelKind, channel: SetChannel?, settings: SetNotifications, target: ChannelTarget, ready: Bool,
         back: (label: String, go: () -> Void), saved: @escaping (SetChannel, String?) -> Void, @ViewBuilder fields: () -> Fields) {
        self.title = title
        self.kind = kind
        self.channel = channel
        self.settings = settings
        self.target = target
        self.ready = ready
        self.back = back
        self.saved = saved
        self.fields = fields()
        was = channel.map { ChannelScope($0.events, in: settings) }
        _scope = State(initialValue: was ?? .problems)
    }

    private var others: [SetChannel] { settings.channels.filter { $0.id != channel?.id } }
    private var fallback: String {
        let taken = others.map(\.name)
        guard let channel else { return kind.name(for: target, taken: taken) }
        // One that is called after where it went is called after where it goes now; a name it was given stays.
        let went = ChannelTarget(url: channel.target, chatName: channel.chatName, email: channel.target)
        guard !target.fields.isEmpty, channel.name == kind.name(for: went, taken: []) else { return channel.name }
        return kind.name(for: went.with(target), taken: taken)
    }
    /// A webhook's address says nothing about its channel: a second one is told apart by its name.
    private var asksName: Bool { channel != nil || ((kind == .slack || kind == .discord) && others.contains { $0.kind == kind.rawValue }) }
    /// Only what reaches somewhere is worth a test: a new name saves at once.
    private var reaches: Bool { channel == nil || !target.fields.isEmpty }

    private var changes: [String: JSONValue] {
        var out = target.fields
        let typed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let called = typed.isEmpty ? fallback : typed
        if called != channel?.name { out["name"] = .string(called) }
        if scope != was, scope != .some { out["events"] = .array(scope.events(in: settings).map(JSONValue.string)) }
        return out
    }

    var body: some View {
        DialogFrame(title) {
            VStack(alignment: .leading, spacing: 20) {
                if channel != nil, asksName { nameField }
                fields
                if channel == nil, asksName { nameField }
                VStack(alignment: .leading, spacing: 8) {
                    Text("What it gets").type(.body, .medium).foregroundStyle(.fg)
                    Segmented("What it gets", selection: $scope, options: [(.problems, "Problems"), (.all, "Everything"), (.servers, "Servers Only")])
                    if scope == .some {
                        Text("\(Format.plural(channel?.events.count ?? 0, "event")), chosen through the API").type(.caption).foregroundStyle(.fgSubtle)
                    }
                }
                tried.note
            }
        } footer: {
            Button(back.label, action: back.go).dialogButton()
            if tried.problem != nil, !tried.answer.isEmpty { WorkButton(channel == nil ? "Add Anyway" : "Save Anyway") { try await run(test: false) } }
            WorkButton(channel == nil ? "Test and Add" : reaches ? "Test and Save" : "Save", .primary, done: reaches ? "Delivered" : nil) {
                if channel != nil, changes.isEmpty { back.go() } else { try await run(test: reaches) }
            }
            .disabled(!ready)
            .keyboardShortcut(.defaultAction)
        }
        .onChange(of: target) { tried.clear() }
    }

    private var nameField: some View {
        FormField("Name") { Field("Name", text: Binding(get: { name ?? (channel == nil ? "" : fallback) }, set: { name = $0 }), prompt: fallback) }
    }

    private func run(test: Bool) async throws {
        var body = changes
        let client = session.client
        try await tried.run(test ? {
            var check = body
            if let channel { check["channelId"] = .string(channel.id) } else { check["kind"] = .string(kind.rawValue) }
            return try await client.call("POST", "/settings/notifications/check", body: JSONValue.object(check))
        } : nil) {
            if test { body["checked"] = .bool(true) }
            let made: SetCreatedChannel
            if let channel {
                made = SetCreatedChannel(channel: try await client.call("PATCH", "/settings/notifications/\(channel.id)", body: JSONValue.object(body)), secret: nil)
            } else {
                body["kind"] = .string(kind.rawValue)
                made = try await client.call("POST", "/settings/notifications", body: JSONValue.object(body))
            }
            // A moment to see that it arrived; a secret says it on its own page.
            guard test, made.secret == nil else { return saved(made.channel, made.secret) }
            Task {
                try? await Task.sleep(for: Tried.seen)
                saved(made.channel, nil)
            }
        }
    }
}

// MARK: - The kinds

/// Slack, Discord and any receiver of one's own: an address to post to.
private struct AddressForm: View {
    let title: String
    let kind: ChannelKind
    let channel: SetChannel?
    let settings: SetNotifications
    let back: (String, () -> Void)
    let saved: (SetChannel, String?) -> Void
    @State private var url = ""

    /// A Slack app that does nothing but post here: made from this, it asks for the channel by itself.
    private static let slackApp: String = {
        let manifest = #"{"display_information":{"name":"Servera","description":"Tells you when something on your servers fails"},"features":{"bot_user":{"display_name":"Servera"}},"oauth_config":{"scopes":{"bot":["incoming-webhook"]}}}"#
        return "https://api.slack.com/apps?new_app=1&manifest_json=\(manifest.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")"
    }()

    var body: some View {
        let typed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = kind == .webhook ? "URL" : "Webhook URL"
        ChannelForm(title, kind: kind, channel: channel, settings: settings, target: ChannelTarget(url: typed.isEmpty ? nil : typed),
                    ready: !typed.isEmpty || channel != nil, back: back, saved: saved) {
            if channel == nil, kind == .slack {
                NumberedSteps(["[Create the app](\(Self.slackApp)) in your Slack workspace", "Install it, and choose the channel", "Copy the URL under Incoming Webhooks"])
            }
            if channel == nil, kind == .discord {
                NumberedSteps(["Open the channel’s settings in Discord, then Integrations", "Make a webhook there and copy its URL"])
            }
            FormField(label, hint: channel != nil && kind == .webhook ? "Leave it empty to keep this one." : nil) {
                Field(label, text: $url, prompt: prompt, focusesFirst: channel == nil).addressWords()
            }
        }
    }

    private var prompt: String {
        // The address of a webhook names its receiver; the others are secrets that say nothing.
        if let channel { return kind == .webhook ? channel.target : "Unchanged" }
        return switch kind {
        case .slack: "https://hooks.slack.com/services/…"
        case .discord: "https://discord.com/api/webhooks/…"
        default: "https://example.com/alerts"
        }
    }
}

private struct EmailForm: View {
    let title: String
    let channel: SetChannel?
    let settings: SetNotifications
    let back: (String, () -> Void)
    let saved: (SetChannel, String?) -> Void
    @Environment(Session.self) private var session
    @State private var typed: String?

    var body: some View {
        let mine = session.user?.email ?? ""
        let start = channel?.target ?? (settings.channels.contains { $0.kind == "email" && $0.target == mine } ? "" : mine)
        let email = (typed ?? start).trimmingCharacters(in: .whitespacesAndNewlines)
        ChannelForm(title, kind: .email, channel: channel, settings: settings, target: ChannelTarget(email: email == channel?.target ? nil : email),
                    ready: email.contains("@"), back: back, saved: saved) {
            FormField("Email address") {
                Field("Email address", text: Binding(get: { typed ?? start }, set: { typed = $0 }), focusesFirst: channel == nil).mailWords()
            }
        }
    }
}

extension View {
    /// An email address: a keyboard with @ at hand.
    func mailWords() -> some View {
        #if os(iOS)
        plainWords().keyboardType(.emailAddress).textContentType(.emailAddress)
        #else
        plainWords()
        #endif
    }
}

/// The server that alerts and invitations by email go through, filled in with what is stored. Its
/// password is never sent back, so it is asked for again only when it is for another account.
struct EmailServerForm: View {
    let smtp: SetSMTP
    let title: String
    var text: String?
    /// Set when it is a step on the way to something else.
    let back: (() -> Void)?
    /// Those that write through it: it is not removed while there are any.
    let channels: [SetChannel]
    let saved: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var host: String
    @State private var port: String
    @State private var username: String
    @State private var password = ""
    // These two follow what is typed above them until someone says otherwise.
    @State private var from: String?
    @State private var tls: String?
    @State private var tried = Tried()
    @State private var removing = false
    /// Why it cannot be removed, said once that was asked.
    @State private var refused: String?

    init(smtp: SetSMTP, title: String, text: String? = nil, back: (() -> Void)?, channels: [SetChannel] = [], saved: @escaping () async -> Void) {
        self.smtp = smtp
        self.title = title
        self.text = text
        self.back = back
        self.channels = channels
        self.saved = saved
        _host = State(initialValue: smtp.host ?? "")
        _port = State(initialValue: String(smtp.port ?? 587))
        _username = State(initialValue: smtp.username ?? "")
        _from = State(initialValue: smtp.from.flatMap { $0.isEmpty ? nil : $0 })
        _tls = State(initialValue: smtp.tls.flatMap { $0.isEmpty || $0 == Self.security(String(smtp.port ?? 587)) ? nil : $0 })
    }

    private struct Input: Encodable, Sendable, Equatable {
        let host: String, port: Int, username: String, password: String, from: String, tls: String
    }

    private var input: Input {
        func plain(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return Input(host: plain(host), port: Int(port) ?? 0, username: plain(username), password: password,
                     from: plain(from ?? (username.contains("@") ? username : "")),
                     tls: tls ?? Self.security(port))
    }

    /// Encrypted from the start on 465, once asked on the others, as is the custom.
    private static func security(_ port: String) -> String { port == "465" ? "tls" : "starttls" }

    private var kept: Bool {
        smtp.configured && smtp.username?.isEmpty == false && input.host == smtp.host && input.username == smtp.username
    }

    private var ready: Bool {
        !input.host.isEmpty && (1..<65536).contains(input.port) && input.from.contains("@") && (input.username.isEmpty || !password.isEmpty || kept)
    }

    var body: some View {
        Group {
            if removing {
                QuestionFrame("Remove \(smtp.host.flatMap { $0.isEmpty ? nil : $0 } ?? "Email Server")?",
                              text: "Servera forgets it and its password. Invitations are then links that you send yourself.", action: "Remove", perform: remove)
            } else { form }
        }
        .takesOnePress(removing)
    }

    private func remove() async throws {
        do { try await session.client.delete("/settings/smtp") } catch let error as APIError where [404, 405].contains(error.status) {
            throw APIError(status: error.status, message: "This Servera cannot remove it yet. Update it first.")
        }
        dismiss()
        await saved()
    }

    private var form: some View {
        DialogFrame(title, text: text) {
            VStack(alignment: .leading, spacing: 20) {
                FormField("Host") { Field("Host", text: $host, prompt: "smtp.example.com", focusesFirst: !smtp.configured).addressWords() }
                HStack(alignment: .top, spacing: 16) {
                    FormField("Port") {
                        Field("Port", text: Binding(get: { port }, set: { port = $0.filter(\.isNumber) }))
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                    }
                    FormField("Security") {
                        PickerButton("Security", selection: Binding(get: { input.tls }, set: { tls = $0 }),
                                     options: [("starttls", "STARTTLS"), ("tls", "TLS"), ("none", "None")], asField: true)
                    }
                }
                FormField("Username") { Field("Username", text: $username).mailWords() }
                FormField("Password") { Field("Password", text: $password, prompt: kept ? "Unchanged" : "", secure: true) }
                FormField("From", hint: session.user.map { "The test goes to \($0.email)." }) {
                    Field("From", text: Binding(get: { input.from }, set: { from = $0 }), prompt: "servera@example.com").mailWords()
                }
                tried.note
                RedLine(refused)
            }
        } footer: {
            if smtp.configured, back == nil {
                Button("Remove…") {
                    let why = channels.stillSending
                    withAnimation(.surface) { if why == nil { removing = true } else { refused = why } }
                }
                .modifier(RemoveAside())
            }
            Button(back == nil ? "Cancel" : "Back") { if let back { back() } else { dismiss() } }.dialogButton()
            if tried.problem != nil, !tried.answer.isEmpty { WorkButton("Save Anyway") { try await run(test: false) } }
            WorkButton("Test and Save", .primary, done: "Sent") { try await run(test: true) }.disabled(!ready).keyboardShortcut(.defaultAction)
        }
        .onChange(of: input) { tried.clear() }
    }

    private func run(test: Bool) async throws {
        let input = input, client = session.client
        try await tried.run(test ? {
            do { return try await client.call("POST", "/settings/smtp/check", body: input) } catch let error as APIError where error.status == 404 || error.status == 405 {
                // A Servera before the check keeps what it is given.
                return SetCheckResult(error: "", problem: nil)
            }
        } : nil) {
            try await client.send("PUT", "/settings/smtp", body: input)
            Task {
                if test { try? await Task.sleep(for: Tried.seen) }
                if back == nil { dismiss() }
                await saved()
            }
        }
    }
}
