import SwiftUI

/// Who a bot is and which chats it can write to: by a token as typed, or else by the one a saved
/// channel has. While its chats are shown Telegram is asked again and again, so that a message to
/// the bot turns up by itself.
@MainActor
@Observable
final class TelegramBot {
    typealias Chat = SetTelegramLookup.Chat

    var token = "" {
        didSet {
            guard token != oldValue else { return }
            found = nil
            failure = nil
            before = nil
        }
    }
    private(set) var found: SetTelegramLookup?
    private(set) var failure: String?
    private(set) var looking = false
    let channel: String?
    /// The chat a saved channel writes to. It stays on the list, even when Telegram does not mention it any more.
    let current: Chat?
    var picked: Chat?
    /// A chat's id, typed instead of chosen.
    var typed: String?
    /// The chats there were at first: one that turns up later is the one that was just written to.
    private var before: Set<String>?

    init(channel: SetChannel? = nil) {
        self.channel = channel?.id
        current = channel.map { Chat(id: $0.chatId ?? "", title: $0.chatName ?? "", type: "") }
        if let current, current.title.isEmpty { typed = current.id }
    }

    var plainToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// What a bot's token looks like; anything else is not looked up.
    var looksRight: Bool { plainToken.wholeMatch(of: /\d{3,20}:[A-Za-z0-9_-]{20,}/) != nil }

    /// What is wrong with the token: Telegram's own word on it, or that it cannot be one.
    func problem(asked: Bool) -> String? {
        if !plainToken.isEmpty, !looksRight { return asked ? "This is not a bot token. It looks like 123456789:AAH…" : nil }
        return failure ?? (found?.bot == nil ? found?.problem?.line : nil)
    }

    var chats: [Chat] {
        let list = found?.chats ?? []
        guard let current, !current.title.isEmpty, !list.contains(where: { $0.id == current.id }) else { return list }
        return [current] + list
    }

    var chat: Chat? {
        if let typed { return Chat(id: typed.trimmingCharacters(in: .whitespacesAndNewlines), title: "", type: "") }
        let list = found?.chats ?? []
        return picked ?? current ?? list.first { before?.contains($0.id) == false } ?? (list.count == 1 ? list[0] : nil)
    }

    /// Another program reads the bot's messages, or Telegram would not say.
    var unlisted: Bool { found?.bot != nil && (found?.listUnavailable == true || found?.problem != nil) }

    func look(with client: APIClient) async {
        guard looksRight || (channel != nil && plainToken.isEmpty) else { return }
        let asked = token
        let body = plainToken.isEmpty ? ["channelId": channel ?? ""] : ["botToken": plainToken]
        looking = true
        defer { looking = false }
        do {
            let now: SetTelegramLookup = try await client.call("POST", "/settings/notifications/telegram", body: body)
            guard asked == token else { return }
            // Telegram did not say this once: what it said before still stands.
            if now.bot != nil, now.problem != nil, found?.bot != nil { return }
            withAnimation(.panel) { found = now }
            failure = nil
            if now.bot != nil, before == nil { before = Set(now.chats.map(\.id)) }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch where asked == token { if found == nil { failure = error.localizedDescription } }
        catch {}
    }

    func watch(with client: APIClient) async {
        while !Task.isCancelled {
            await look(with: client)
            guard found?.bot != nil, found?.listUnavailable != true else { return }
            try? await Task.sleep(for: .seconds(3))
        }
    }
}

/// The bot's token. Once Telegram knows it, the dialog goes on by itself.
struct TelegramTokenForm: View {
    @Bindable var bot: TelegramBot
    let back: () -> Void
    let next: () -> Void
    @Environment(Session.self) private var session
    @State private var asked = false
    /// Gone back to: this token is not left again by itself.
    @State private var stays: String?

    var body: some View {
        DialogFrame("Connect Telegram") {
            VStack(alignment: .leading, spacing: 20) {
                NumberedSteps(["Message [@BotFather](https://t.me/BotFather) in Telegram and send /newbot", "Give the bot a name and a username", "Copy the token it answers with"])
                TokenField(bot: bot, asked: $asked, first: true)
            }
        } footer: {
            Button("Back", action: back).dialogButton()
            WorkButton("Continue", .primary) {
                asked = true
                if bot.found?.bot == nil { await bot.look(with: session.client) }
                if bot.found?.bot != nil { next() }
            }
            .keyboardShortcut(.defaultAction)
        }
        .onAppear { if bot.found?.bot != nil { stays = bot.token } }
        .task(id: bot.token) {
            guard stays != bot.token else { return }
            await bot.look(with: session.client)
            if !Task.isCancelled, bot.found?.bot != nil { next() }
        }
    }
}

private struct TokenField: View {
    @Bindable var bot: TelegramBot
    @Binding var asked: Bool
    var saved = false
    var first = false

    var body: some View {
        let problem = bot.problem(asked: asked)
        FormField("Bot token", error: problem, wants: !saved && bot.plainToken.isEmpty ? "Paste the token" : nil) {
            Field("Bot token", text: $bot.token, prompt: saved ? "Unchanged" : "123456789:AAH…", secure: true, wrong: problem != nil, focusesFirst: first)
        }
        // A pasted one is whole: what is wrong with it can be said at once.
        .onChange(of: bot.token) { old, new in if new.count > old.count + 8 { asked = true } }
    }
}

/// Where a bot writes: the chats it is in, and the ways into another one.
struct TelegramForm: View {
    let title: String
    @Bindable var bot: TelegramBot
    let channel: SetChannel?
    let settings: SetNotifications
    let back: (String, () -> Void)
    let saved: (SetChannel, String?) -> Void
    @Environment(Session.self) private var session
    @State private var asked = false

    var body: some View {
        ChannelForm(title, kind: .telegram, channel: channel, settings: settings, target: target, back: back, saved: saved) {
            if channel != nil {
                TokenField(bot: bot, asked: $asked, saved: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Chat").type(.body, .medium).foregroundStyle(.fg)
                    chats
                }
            } else {
                chats
            }
        }
        .task(id: bot.token) { await bot.watch(with: session.client) }
    }

    private var target: ChannelTarget {
        let chat = bot.chat
        guard let channel else { return ChannelTarget(botToken: bot.plainToken, chatId: chat?.id ?? "", chatName: chat?.title ?? "") }
        let moved = chat != nil && (chat?.id != channel.chatId || chat?.title != (channel.chatName ?? ""))
        return ChannelTarget(botToken: bot.plainToken.isEmpty ? nil : bot.plainToken, chatId: moved ? chat?.id : nil, chatName: moved ? chat?.title : nil)
    }

    private static let types = ["private": "Direct message", "group": "Group", "supergroup": "Group", "channel": "Channel"]

    @ViewBuilder private var chats: some View {
        if bot.typed != nil || bot.unlisted {
            VStack(alignment: .leading, spacing: 12) {
                if bot.unlisted {
                    Text(bot.found?.problem?.line ?? "Another program reads this bot’s messages, so its chats cannot be listed.").type(.body).foregroundStyle(.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                FormField("Chat ID", hint: "A number such as -1001234567890, or a public channel’s @name.", wants: bot.chat?.id.isEmpty == false ? nil : "Enter an ID") {
                    Field("Chat ID", text: Binding(get: { bot.typed ?? bot.current?.id ?? "" }, set: { bot.typed = $0 }), mono: true, focusesFirst: channel == nil).plainWords()
                }
                if !bot.unlisted { TextLink("Choose from List") { withAnimation(.surface) { bot.typed = nil } } }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                WantsLine("Chat", bot.found?.bot == nil || bot.chat?.id.isEmpty == false ? nil : bot.chats.isEmpty ? "Send the bot a message first" : "Choose a chat") {
                    if !bot.chats.isEmpty {
                        CappedList {
                            VStack(spacing: 0) {
                                ForEach(bot.chats) { chat in
                                    TickLine(chat.title.isEmpty ? chat.id : chat.title, value: Self.types[chat.type], on: bot.chat?.id == chat.id, one: true) { bot.picked = chat }
                                }
                            }
                        }
                        .padding(.horizontal, -12)
                    } else if let name = bot.found?.bot?.username {
                        HStack(spacing: 10) {
                            Dot(.warning, busy: true)
                            Text("Waiting for a message to @\(name)").type(.body).foregroundStyle(.fg)
                        }
                        .frame(minHeight: 44)
                    } else if bot.looking {
                        Spinner().foregroundStyle(.fgMuted).frame(minHeight: 44)
                    }
                }
                if let name = bot.found?.bot?.username {
                    LinkedText("\(bot.chats.isEmpty ? "" : "Not here? ")[Message it](https://t.me/\(name)?start=servera), [add it to a group](https://t.me/\(name)?startgroup=servera) or [enter an ID](servera-type:id).")
                        .type(.body).foregroundStyle(.fgMuted)
                        .environment(\.openURL, OpenURLAction { url in
                            guard url.scheme == "servera-type" else { return .systemAction }
                            withAnimation(.surface) { bot.typed = "" }
                            return .handled
                        })
                }
            }
        }
    }
}

/// A quiet way to another form of the same thing, in the line of the text.
struct TextLink: View {
    let title: String
    let press: () -> Void
    init(_ title: String, press: @escaping () -> Void) {
        self.title = title
        self.press = press
    }

    var body: some View {
        Button(action: press) { Text(title).type(.body, .medium).underline(color: Ink.borderStrong.color(on: .over)).foregroundStyle(.fg).frame(minHeight: Size.smallButton).contentShape(.rect) }.buttonStyle(.plain)
    }
}
