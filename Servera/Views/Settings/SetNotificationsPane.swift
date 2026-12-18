import SwiftUI

/// Settings → Notifications (NotificationsSection.tsx): whether anyone hears about problems, the
/// problems open now, the channels alerts go to, and the email server email channels use.
struct SetNotificationsPane: View {
    @Environment(Session.self) private var session
    @State private var state: Loadable<SetNotifications> = .loading
    @State private var editing: SetChannelEdit?
    @State private var smtpOpen = false
    @State private var deleting: SetChannel?
    @State private var testing: UUID?
    @State private var sent: UUID?
    @State private var fresh: UUID?
    @State private var toast: Toast?

    var body: some View {
        SetPaneBody(pane: .notifications) {
            LoadableView(state: state, skeletonRows: 3, retry: load) { d in
                VStack(alignment: .leading, spacing: 28) {
                    status(d)
                    if !d.activeAlerts.isEmpty { alerts(d.activeAlerts) }
                    if !d.channels.isEmpty { channels(d) }
                    email(d.smtp)
                }
            }
        }
        .refreshable { await load() }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .sheet(item: $editing) { edit in
            if let d = state.value {
                SetChannelSheet(channel: edit.channel, events: d.events, platformEvents: d.platformEvents, smtpReady: d.smtp.configured) { c in
                    fresh = c.id
                    await load()
                }
            }
        }
        .sheet(isPresented: $smtpOpen) {
            if let d = state.value { SetSMTPSheet(smtp: d.smtp) { await load() } }
        }
        .toast($toast)
    }

    // MARK: Status

    private func status(_ d: SetNotifications) -> some View {
        let on = d.channels.filter(\.enabled)
        let failing = on.filter { !$0.lastError.isEmpty }
        let last = on.compactMap(\.lastDeliveryAt).max()
        let (tone, line, detail): (Color, String, String) =
            d.channels.isEmpty ? (Theme.fgSubtle, "No one is told about problems",
                                  "Add a channel and Servera reports servers going offline, disks filling up and failed deploys there.")
            : on.isEmpty ? (Theme.warning, "Every channel is paused", "Problems are not reported anywhere until one is resumed.")
            : !failing.isEmpty ? (Theme.warning,
                                  failing.count == 1 ? "\(failing[0].name) could not be reached" : "\(failing.count) channels could not be reached",
                                  failing.count == 1 ? Self.problemLine(failing[0]) : "Each one says why below.")
            : (Theme.success, "Problems are reported to \(on.count == 1 ? on[0].name : "\(on.count) channels")",
               last.map { "Last sent \(setRelative($0))." } ?? "Nothing has been sent yet; send a test to check.")
        return SetStatus(tone: tone, title: line, detail: detail) {
            #if os(macOS)
            DSButton("Add Channel", variant: .primary) { editing = SetChannelEdit(channel: nil) }
            #else
            SmallButton(title: "Add Channel", primary: true) { editing = SetChannelEdit(channel: nil) }
            #endif
        }
    }

    private func alerts(_ list: [SetAlert]) -> some View {
        SetSection("Happening now", info: "Problems Servera sees right now. Channels were told when each began, and are told again when it clears.") {
            CardList {
                ForEach(list) { a in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        SetDot(tone: Theme.danger)
                        VStack(alignment: .leading, spacing: 4) {
                            // The message starts with an emoji for chat channels; here the dot says it.
                            Text(Self.withoutEmoji(a.message)).font(.ui.subheadline).foregroundStyle(Theme.fg)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("since \(setRelative(a.since))").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, KitInset.row)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    // MARK: Channels

    private func channels(_ d: SetNotifications) -> some View {
        SetSection("Channels",
                   info: "Everything: server alerts and every project's deploys, crashes, backups and monitors. Server alerts only: servers offline, disks, memory, RAID and Servera's own backups.") {
            CardList {
                ForEach(d.channels) { c in channelRow(c, d) }
            }
        }
    }

    private func channelRow(_ c: SetChannel, _ d: SetNotifications) -> some View {
        let everything = c.events.count >= d.events.count
        let (label, tone): (String, Color) = !c.enabled ? ("Paused", Theme.fgSubtle)
            : c.lastDeliveryAt == nil ? ("Nothing sent yet", Theme.fgSubtle)
            : !c.lastError.isEmpty ? ("Failed \(setRelative(c.lastDeliveryAt))", Theme.danger)
            : ("Delivered \(setRelative(c.lastDeliveryAt))", Theme.success)
        #if os(macOS)
        // The dashboard's row: who and where, then what it receives, how it last went, Test, more.
        return HStack(spacing: 14) {
            SetChannelMark(kind: c.kind, tone: c.enabled ? Theme.fg : Theme.fgSubtle)
            VStack(alignment: .leading, spacing: 0) {
                Text(c.name).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                Text(c.target).font(.ui.caption.monospaced()).foregroundStyle(Theme.fgMuted).lineLimit(1)
                if c.enabled, !c.lastError.isEmpty || c.lastProblem != nil {
                    Text(Self.problemLine(c)).font(.ui.caption).foregroundStyle(Theme.danger).lineLimit(KitInset.centered ? 1 : 2).hoverTip(Self.problemLine(c))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(c.enabled ? 1 : 0.6)
            Text(everything ? "Everything" : "Server alerts only").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                .frame(width: 128, alignment: .leading)
            HStack(spacing: 8) {
                Text(label).font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
                SetDot(tone: tone)
            }
            .frame(width: 176, alignment: .trailing)
            DSButton(sent == c.id ? "Sent" : "Test", variant: .ghost, size: .sm, icon: sent == c.id ? .check : nil,
                     loading: testing == c.id) { Task { await test(c) } }
                .disabled(!c.enabled)
            SetMoreMenu(label: "More for \(c.name)") { menu(c, d, everything: everything) }
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, 12)
        .background(fresh == c.id ? Theme.success.opacity(0.08) : .clear)
        .contextMenu { menu(c, d, everything: everything) }
        .setConfirm($deleting, id: c.id, title: "Delete \(c.name)?", action: "Delete Channel",
                    message: "Servera stops sending alerts there. To stop only for a while, pause it instead.") {
            Task { await delete(c) }
        }
        .task(id: fresh) {
            guard fresh == c.id else { return }
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation { fresh = nil }
        }
        #else
        return HStack(alignment: .top, spacing: 12) {
            SetChannelMark(kind: c.kind, tone: c.enabled ? Theme.fg : Theme.fgSubtle).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.name).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                Text(c.target).font(.ui.caption.monospaced()).foregroundStyle(Theme.fgMuted).lineLimit(1)
                if c.enabled, let problem = c.lastProblem {
                    Text(problem.summary).font(.ui.caption).foregroundStyle(Theme.danger).lineLimit(2)
                }
                HStack(spacing: 6) {
                    SetDot(tone: tone)
                    Text("\(label) · \(everything ? "Everything" : "Server alerts only")").font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(2)
                }
            }
            .opacity(c.enabled ? 1 : 0.6)
            Spacer(minLength: 8)
            SmallButton(title: sent == c.id ? "Sent" : "Test", systemImage: sent == c.id ? "checkmark" : nil, busy: testing == c.id) {
                Task { await test(c) }
            }
            .disabled(!c.enabled)
            .opacity(c.enabled ? 1 : 0.45)
            SetMoreMenu(label: "More for \(c.name)") { menu(c, d, everything: everything) }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 12)
        .background(fresh == c.id ? Theme.success.opacity(0.08) : .clear)
        .contextMenu { menu(c, d, everything: everything) }
        .setConfirm($deleting, id: c.id, title: "Delete \(c.name)?", action: "Delete Channel",
                    message: "Servera stops sending alerts there. To stop only for a while, pause it instead.") {
            Task { await delete(c) }
        }
        .task(id: fresh) {
            guard fresh == c.id else { return }
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation { fresh = nil }
        }
        #endif
    }

    @ViewBuilder
    private func menu(_ c: SetChannel, _ d: SetNotifications, everything: Bool) -> some View {
        Button("Edit", systemImage: "pencil") { editing = SetChannelEdit(channel: c) }
        Button(c.enabled ? "Pause" : "Resume", systemImage: c.enabled ? "pause" : "play") {
            Task { await update(c, ["enabled": .bool(!c.enabled)]) }
        }
        Button {
            Task { await update(c, ["events": .array((everything ? d.platformEvents : ["*"]).map(JSONValue.string))]) }
        } label: {
            Text(everything ? "Send Server Alerts Only" : "Send Everything")
            Text(everything ? "Servers, disks, memory, RAID, Servera’s backups" : "Also every project’s deploys, crashes, backups")
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = c }
    }

    // MARK: Email

    private func email(_ smtp: SetSMTP) -> some View {
        SetSection("Email") {
            CardList {
                HStack(spacing: 12) {
                    SetMark(name: "envelope", tone: Theme.fgMuted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Email server").font(KitInset.centered ? .system(size: 14, weight: .semibold) : .ui.subheadline).foregroundStyle(Theme.fg)
                        if smtp.configured {
                            Text("\(Text("\(smtp.host ?? ""):\(String(smtp.port ?? 0))").monospaced().foregroundStyle(Theme.fg)) · from \(smtp.from ?? "")")
                                .font(.ui.caption).foregroundStyle(Theme.fgMuted)
                        } else {
                            Text("Not set up. Email channels and emailed invitations need it.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                        }
                    }
                    Spacer(minLength: 8)
                    SmallButton(title: smtp.configured ? "Change" : "Set Up") { smtpOpen = true }
                }
                .padding(.horizontal, KitInset.row)
                .padding(.vertical, KitInset.centered ? 16 : KitInset.settingRow)
            }
        }
    }

    // MARK: Loading and actions

    /// A failing channel's problem in one line: what went wrong, then what to do.
    static func problemLine(_ c: SetChannel) -> String {
        guard let p = c.lastProblem else { return setPlainError(c.lastError) }
        return p.fix.map { "\(p.summary). \($0)" } ?? p.summary
    }

    static func withoutEmoji(_ text: String) -> String {
        var rest = Substring(text)
        while let first = rest.unicodeScalars.first, first.properties.isEmoji && first.value > 0xFF || first == "\u{FE0F}" {
            rest = rest.dropFirst()
        }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    private func load() async {
        state = setApply(await setFetch(session.client, "/settings/notifications"), to: state)
    }

    private func test(_ c: SetChannel) async {
        testing = c.id
        defer { testing = nil }
        do {
            let r: SetCheckResult = try await session.client.call("POST", "/settings/notifications/\(c.id.uuidString)/test", body: Empty())
            if r.error.isEmpty {
                sent = c.id
                Task {
                    try? await Task.sleep(for: .seconds(2.4))
                    if sent == c.id { sent = nil }
                }
            } else {
                toast = Toast(text: "\(c.name): \(r.problem?.summary ?? setPlainError(r.error))", failed: true)
            }
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func update(_ c: SetChannel, _ fields: [String: JSONValue]) async {
        do {
            let _: SetChannel = try await session.client.call("PATCH", "/settings/notifications/\(c.id.uuidString)", body: JSONValue.object(fields))
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func delete(_ c: SetChannel) async {
        do {
            try await session.client.delete("/settings/notifications/\(c.id.uuidString)")
            withAnimation {
                if case .loaded(let d) = state {
                    state = .loaded(SetNotifications(channels: d.channels.filter { $0.id != c.id }, activeAlerts: d.activeAlerts, events: d.events,
                                                     platformEvents: d.platformEvents, smtp: d.smtp))
                }
            }
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// The sheet's subject: a new channel (nil) or one to change.
struct SetChannelEdit: Identifiable {
    let id = UUID()
    let channel: SetChannel?
}

/// The kinds of channel, in the picker's order, each with what it needs (notifications/kinds.ts).
enum SetChannelKind {
    static let all: [(value: String, label: String, note: String)] = [
        ("slack", "Slack", "An incoming webhook"),
        ("discord", "Discord", "A channel webhook"),
        ("telegram", "Telegram", "A bot and a chat"),
        ("email", "Email", "Sent by the email server"),
        ("webhook", "Webhook", "Signed JSON to any URL"),
    ]

    static func label(_ kind: String) -> String { all.first { $0.value == kind }?.label ?? kind }
}

/// A channel's mark in the text's colour.
struct SetChannelMark: View {
    let kind: String
    var tone: Color = Theme.fg

    var body: some View {
        switch kind {
        case "slack", "discord", "telegram": SetMark(name: "set-\(kind)", tone: tone)
        case "email": SetMark(name: "envelope", tone: tone)
        default: SetMark(name: "point.3.connected.trianglepath.dotted", tone: tone)
        }
    }
}

/// Adding or changing a channel. Saving first sends a test message with the settings as typed, so a
/// channel that cannot be reached is not saved by mistake (Save Anyway keeps it regardless).
private struct SetChannelSheet: View {
    let channel: SetChannel?
    let events: [String]
    let platformEvents: [String]
    let smtpReady: Bool
    let onSaved: (SetChannel) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var kind: String?
    @State private var name: String
    @State private var url = ""
    @State private var botToken = ""
    @State private var chatId: String
    @State private var chatName: String
    @State private var email: String
    @State private var scope: String
    @State private var problem: (summary: String, fix: String?, raw: String)?
    @State private var busy = false
    @State private var secret: String?

    private let initialScope: String
    private let initialChatId: String
    private let initialChatName: String
    private let initialEmail: String

    init(channel: SetChannel?, events: [String], platformEvents: [String], smtpReady: Bool, onSaved: @escaping (SetChannel) async -> Void) {
        self.channel = channel
        self.events = events
        self.platformEvents = platformEvents
        self.smtpReady = smtpReady
        self.onSaved = onSaved
        let scope = channel.map { $0.events.count < events.count ? "platform" : "all" } ?? "all"
        initialScope = scope
        initialChatId = channel?.chatId ?? ""
        initialChatName = channel?.chatName ?? ""
        initialEmail = channel?.kind == "email" ? channel?.target ?? "" : ""
        _kind = State(initialValue: channel?.kind)
        _name = State(initialValue: channel?.name ?? "")
        _chatId = State(initialValue: initialChatId)
        _chatName = State(initialValue: initialChatName)
        _email = State(initialValue: initialEmail)
        _scope = State(initialValue: scope)
    }

    var body: some View {
        Group {
            if let secret {
                SetSheet(title: "Signing secret", cancel: "Done") {
                    Text("Shown only now. Check the X-Servera-Signature header of each request with it.")
                        .font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    SetCopyField(value: secret, label: "Copy secret")
                }
            } else if let kind {
                SetSheet(title: channel?.name ?? SetChannelKind.label(kind), cancel: channel == nil ? "Back" : "Cancel",
                         onCancel: channel == nil ? { self.kind = nil; problem = nil } : nil,
                         action: channel == nil ? "Add Channel" : "Save", busy: busy, run: { Task { await submit() } }) {
                    form(kind)
                }
            } else {
                SetSheet(title: "Where should alerts go?") {
                    CardList {
                        ForEach(SetChannelKind.all, id: \.value) { k in
                            let blocked = k.value == "email" && !smtpReady
                            Button { kind = k.value } label: {
                                SetItemRow(title: k.label, detail: blocked ? "Set up the email server first" : k.note) {
                                    SetChannelMark(kind: k.value, tone: Theme.fgMuted)
                                } trailing: {
                                    Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(blocked)
                            .opacity(blocked ? 0.5 : 1)
                        }
                    }
                }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(secret != nil)
    }

    @ViewBuilder
    private func form(_ kind: String) -> some View {
        let editing = channel != nil
        if kind == "slack", !editing {
            SetSteps(steps: ["Open [your Slack apps](https://api.slack.com/apps?new_app=1) and create one from scratch",
                             "Under Incoming Webhooks, turn them on and add one for the channel", "Copy its URL here"])
        }
        if kind == "discord", !editing {
            SetSteps(steps: ["In Discord, open the channel's settings, then Integrations → Webhooks",
                             "Make a new webhook and Copy Webhook URL", "Paste it here"])
        }
        if kind == "slack" || kind == "discord" || kind == "webhook" {
            SetField(label: "URL", text: edited($url),
                     placeholder: editing ? channel?.target ?? "" : kind == "slack" ? "https://hooks.slack.com/services/…"
                        : kind == "discord" ? "https://discord.com/api/webhooks/…" : "https://",
                     hint: editing ? "Leave empty to keep it" : kind == "webhook" ? "Servera POSTs JSON to it, signed with a secret shown once" : nil,
                     keyboard: .URL)
        }
        if kind == "telegram" {
            SetTelegramFields(channel: channel, botToken: edited($botToken), chatId: edited($chatId), chatName: $chatName)
        }
        if kind == "email" {
            SetField(label: "Email address", text: edited($email), keyboard: .emailAddress)
        }
        SetField(label: "Name", text: $name, placeholder: "\(SetChannelKind.label(kind)) alerts")
        VStack(alignment: .leading, spacing: 8) {
            Text("What it gets").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            SetChoiceList(selection: $scope, options: [
                (value: "all", title: "Everything", detail: "Server alerts, and every project's deploys, crashes, backups and monitors"),
                (value: "platform", title: "Server alerts only", detail: "Servers offline, disks, memory, RAID, and Servera's own backups"),
            ])
        }
        if let problem {
            SetProblemNote(summary: problem.summary, fix: problem.fix, raw: problem.raw)
            if !problem.raw.isEmpty {
                Button("Save Anyway") { Task { await save(checked: false) } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(busy)
            }
        }
    }

    /// A field whose change clears the last check's problem.
    private func edited(_ binding: Binding<String>) -> Binding<String> {
        Binding(get: { binding.wrappedValue }, set: { binding.wrappedValue = $0; problem = nil })
    }

    /// The settings as typed; on Edit, only what changed (an empty secret keeps the saved one).
    private func input() -> [String: JSONValue] {
        let kind = kind ?? "webhook"
        let name = name.trimmingCharacters(in: .whitespaces).isEmpty ? "\(SetChannelKind.label(kind)) alerts" : name.trimmingCharacters(in: .whitespaces)
        let events: JSONValue = .array((scope == "platform" ? platformEvents : ["*"]).map(JSONValue.string))
        guard let channel else {
            return ["name": .string(name), "url": .string(url), "botToken": .string(botToken), "chatId": .string(chatId),
                    "chatName": .string(chatName), "email": .string(email), "events": events]
        }
        var out: [String: JSONValue] = [:]
        if name != channel.name { out["name"] = .string(name) }
        if !url.trimmingCharacters(in: .whitespaces).isEmpty { out["url"] = .string(url.trimmingCharacters(in: .whitespaces)) }
        if !botToken.trimmingCharacters(in: .whitespaces).isEmpty { out["botToken"] = .string(botToken.trimmingCharacters(in: .whitespaces)) }
        if chatId != initialChatId || chatName != initialChatName {
            out["chatId"] = .string(chatId)
            out["chatName"] = .string(chatName)
        }
        if email != initialEmail { out["email"] = .string(email) }
        if scope != initialScope { out["events"] = events }
        return out
    }

    private func submit() async {
        // Only settings that reach somewhere are worth a test: a name or scope change saves at once.
        let fields = input()
        let reaches = channel == nil || ["url", "botToken", "chatId", "email"].contains { fields[$0] != nil }
        guard reaches else { await save(checked: false); return }
        busy = true
        defer { busy = false }
        var body = fields
        if let channel { body["channelId"] = .string(channel.id.uuidString.lowercased()) } else { body["kind"] = .string(kind ?? "webhook") }
        do {
            let r: SetCheckResult = try await session.client.call("POST", "/settings/notifications/check", body: JSONValue.object(body))
            if r.error.isEmpty {
                await save(checked: true)
            } else {
                problem = (r.problem?.summary ?? r.error, r.problem?.fix, r.error)
            }
        } catch {
            problem = (error.localizedDescription, nil, "")
        }
    }

    /// checked: the test message went through, so the channel starts out delivered.
    private func save(checked: Bool) async {
        busy = true
        defer { busy = false }
        var body = input()
        body["checked"] = .bool(checked)
        do {
            if let channel {
                let saved: SetChannel = try await session.client.call("PATCH", "/settings/notifications/\(channel.id.uuidString)", body: JSONValue.object(body))
                await onSaved(saved)
                dismiss()
            } else {
                body["kind"] = .string(kind ?? "webhook")
                let made: SetCreatedChannel = try await session.client.call("POST", "/settings/notifications", body: JSONValue.object(body))
                await onSaved(made.channel)
                if let secret = made.secret { self.secret = secret } else { dismiss() }
            }
        } catch {
            problem = (error.localizedDescription, nil, "")
        }
    }
}

/// Telegram: the bot's token, then the chat. Servera asks Telegram which chats the bot is in and
/// lists them, so nobody has to find a chat ID; a typed ID stays possible.
private struct SetTelegramFields: View {
    let channel: SetChannel?
    @Binding var botToken: String
    @Binding var chatId: String
    @Binding var chatName: String
    @Environment(Session.self) private var session
    @State private var lookup: SetTelegramLookup?
    @State private var looking = false
    @State private var typing: Bool

    init(channel: SetChannel?, botToken: Binding<String>, chatId: Binding<String>, chatName: Binding<String>) {
        self.channel = channel
        _botToken = botToken
        _chatId = chatId
        _chatName = chatName
        _typing = State(initialValue: (channel?.chatId ?? "").isEmpty == false && (channel?.chatName ?? "").isEmpty)
    }

    private var token: String { botToken.trimmingCharacters(in: .whitespaces) }
    private var byToken: Bool { token.range(of: #"^\d{3,20}:[A-Za-z0-9_-]{20,}$"#, options: .regularExpression) != nil }
    /// On Edit, the saved token answers until a new one is pasted.
    private var lookupKey: String? { byToken ? token : channel != nil && token.isEmpty ? "saved" : nil }

    var body: some View {
        let bot = lookup?.bot
        let tokenProblem: SetProblem? = !token.isEmpty && !byToken ? SetProblem(summary: "This is not a bot token", fix: "It looks like 123456789:AAH…") : lookup?.problem
        if channel == nil, bot == nil {
            SetSteps(steps: ["In Telegram, open [@BotFather](https://t.me/BotFather) and send `/newbot`",
                             "Give the bot a name; BotFather replies with its token", "Paste the token here"])
        }
        VStack(alignment: .leading, spacing: 6) {
            SetField(label: "Bot token", text: Binding(get: { botToken }, set: { new in
                botToken = new
                if channel == nil { chatId = ""; chatName = "" }
            }), placeholder: channel == nil ? "123456789:AAH…" : "Unchanged", hint: channel != nil && token.isEmpty ? "Leave empty to keep it" : nil,
                     error: !token.isEmpty ? tokenProblem.map { "\($0.summary). \($0.fix ?? "")" } : nil)
            if let bot {
                Label("@\(bot.username)", systemImage: "checkmark").font(.ui.caption).foregroundStyle(Theme.success)
            } else if looking {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: "\(lookupKey ?? "")|\(typing)") { await poll() }
        if let bot { chats(bot) }
    }

    @ViewBuilder
    private func chats(_ bot: SetTelegramLookup.Bot) -> some View {
        let list = lookup?.chats ?? []
        // A chat picked before (on Edit) stays on the list even when Telegram no longer mentions it.
        let shown = !chatId.isEmpty && !chatName.isEmpty && !list.contains(where: { $0.id == chatId })
            ? [SetTelegramLookup.Chat(id: chatId, title: chatName, type: "group")] + list : list
        let unavailable = lookup?.listUnavailable == true
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Chat").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                Spacer()
                if !unavailable {
                    Button(typing ? "Pick from the list" : "Enter an ID") { typing.toggle() }
                        .font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
            }
            if typing || unavailable {
                SetField(label: "Chat ID", text: Binding(get: { chatId }, set: { chatId = $0.trimmingCharacters(in: .whitespaces); chatName = "" }),
                         placeholder: "-1001234567890",
                         hint: unavailable ? "This bot hands its messages to another program, so its chats cannot be listed. Enter the chat’s ID."
                            : "A number such as -1001234567890, or a public channel’s @name")
            } else {
                if !shown.isEmpty {
                    CardList {
                        ForEach(shown) { chat in
                            Button {
                                chatId = chat.id
                                chatName = chat.title
                            } label: {
                                SetItemRow(title: chat.title.isEmpty ? chat.id : chat.title,
                                           detail: chat.type == "private" ? "Direct message" : chat.type == "channel" ? "Channel" : "Group") {
                                    SetMark(name: chat.type == "private" ? "person" : chat.type == "channel" ? "megaphone" : "person.2", size: 16, tone: Theme.fgMuted)
                                } trailing: {
                                    if chatId == chat.id { Image(systemName: "checkmark").font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg) }
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(chatId == chat.id ? .isSelected : [])
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    if shown.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Waiting for the bot to get a message").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                        }
                    }
                    HStack(spacing: 16) {
                        if let url = URL(string: "https://t.me/\(bot.username)?start=servera") {
                            Link(destination: url) { Label("Message @\(bot.username)", systemImage: "arrow.up.right") }
                        }
                        if let url = URL(string: "https://t.me/\(bot.username)?startgroup=servera") {
                            Link(destination: url) { Label("Add it to a group", systemImage: "arrow.up.right") }
                        }
                    }
                    .font(.ui.caption.weight(.medium))
                    .foregroundStyle(Theme.fg)
                }
            }
        }
    }

    /// Asks Telegram for the bot and its chats; while the list shows, again every few seconds, so a
    /// message to the bot shows up by itself.
    private func poll() async {
        guard let key = lookupKey else { lookup = nil; return }
        while !Task.isCancelled {
            looking = true
            struct Body: Encodable, Sendable { let botToken: String?; let channelId: String? }
            let body = key == "saved" ? Body(botToken: nil, channelId: channel?.id.uuidString.lowercased()) : Body(botToken: token, channelId: nil)
            if let found: SetTelegramLookup = try? await session.client.call("POST", "/settings/notifications/telegram", body: body) {
                lookup = found
            }
            looking = false
            guard lookup?.bot != nil, lookup?.listUnavailable != true, !typing else { return }
            try? await Task.sleep(for: .seconds(3))
        }
    }
}

/// The email server, filled in with what is stored (the password stays write-only).
private struct SetSMTPSheet: View {
    let smtp: SetSMTP
    let onSaved: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var host: String
    @State private var port: String
    @State private var tls: String
    @State private var username: String
    @State private var password = ""
    @State private var from: String
    @State private var busy = false
    @State private var failure: String?

    init(smtp: SetSMTP, onSaved: @escaping () async -> Void) {
        self.smtp = smtp
        self.onSaved = onSaved
        _host = State(initialValue: smtp.host ?? "")
        _port = State(initialValue: String(smtp.port ?? 587))
        _tls = State(initialValue: (smtp.tls ?? "").isEmpty ? "starttls" : smtp.tls ?? "starttls")
        _username = State(initialValue: smtp.username ?? "")
        _from = State(initialValue: smtp.from ?? "")
    }

    var body: some View {
        SetSheet(title: "Email server", action: "Save", actionEnabled: !host.isEmpty && !from.isEmpty && Int(port) != nil, busy: busy,
                 run: { Task { await save() } }) {
            SetField(label: "Host", text: $host, placeholder: "smtp.example.com", keyboard: .URL)
            HStack(alignment: .top, spacing: 12) {
                SetField(label: "Port", text: $port, keyboard: .numberPad).frame(width: 110)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Security").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                    Picker("Security", selection: $tls) {
                        Text("STARTTLS").tag("starttls")
                        Text("TLS").tag("tls")
                        Text("None (local relay)").tag("none")
                    }
                    .pickerStyle(.menu)
                    .tint(Theme.fg)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 4)
                    .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                }
            }
            SetField(label: "Username", text: $username)
            SetField(label: "Password", text: $password, hint: smtp.configured ? "Empty keeps the stored one" : nil, secure: true)
            SetField(label: "From", text: $from, placeholder: "servera@example.com", keyboard: .emailAddress)
            if let failure { SetProblemNote(summary: failure) }
        }
        .presentationDetents([.large])
    }

    private func save() async {
        busy = true
        failure = nil
        defer { busy = false }
        do {
            struct Body: Encodable, Sendable { let host: String; let port: Int; let username: String; let password: String; let from: String; let tls: String }
            try await session.client.send("PUT", "/settings/smtp", body: Body(host: host, port: Int(port) ?? 587, username: username,
                                                                             password: password, from: from, tls: tls))
            await onSaved()
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
