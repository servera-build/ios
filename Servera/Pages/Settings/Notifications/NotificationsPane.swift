import SwiftUI

/// Who is told, and of what: this device first, then the installation's channels and the email
/// server that emails go through, which are its administrators'.
struct NotificationsPane: View {
    @Environment(Session.self) private var session
    @State private var found: SetNotifications?
    @State private var failure: String?
    @State private var adding = false
    @State private var editing: SetChannel?
    @State private var deleting: SetChannel?
    @State private var settingUpEmail = false
    @State private var fresh: String?

    var body: some View {
        Groups {
            if session.user == nil { UnknownPerson() } else { DeviceNotifications(alone: !session.isAdmin) }
            if session.isAdmin {
                Loaded(found, failure: failure, rows: 3, retry: load) { d in
                    channels(d)
                    Pane {
                        if d.smtp.configured, let host = d.smtp.host { HostRow(title: "Email Server", address: host) { settingUpEmail = true } } else {
                            Row("Email Server", value: "Not set up") { settingUpEmail = true }
                        }
                    }
                }
            }
        }
        .task(id: session.isAdmin) {
            guard session.isAdmin else { return }
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .readsAgain { if session.isAdmin { await load() } }
        .dialog(isPresented: $adding) { if let found { AddChannelDialog(settings: found, reload: load, saved: saved) } }
        .dialog(item: $editing) { channel in if let found { EditChannelDialog(channel: channel, settings: found, saved: saved) } }
        .dialog(isPresented: $settingUpEmail) {
            if let smtp = found?.smtp {
                EmailServerForm(smtp: smtp, title: "Email server", back: nil, saved: load)
            }
        }
        .dialog(item: $deleting, size: .small) { channel in
            QuestionFrame("Delete \(channel.name)?", text: "Servera stops sending alerts there. To stop only for a while, pause it instead.", action: "Delete Channel") {
                try await session.client.delete("/settings/notifications/\(channel.id)")
                deleting = nil
                await load()
            }
        }
    }

    private func channels(_ d: SetNotifications) -> some View {
        Pane {
            ForEach(d.channels) { channel in
                ChannelRow(channel: channel, scope: ChannelScope(channel.events, in: d), reload: load, edit: { editing = channel }, delete: { deleting = channel })
                    .background { Rectangle().fill(.surface3).opacity(fresh == channel.id ? 1 : 0) }
            }
            if d.channels.isEmpty {
                EmptyRow("No one is told about problems yet") {
                    Button("Add Channel") { adding = true }.buttonStyle(.pill(.primary, .small))
                }
            } else {
                ActionRow("Add Channel", icon: .plus) { adding = true }
            }
        }
        .animation(.panel, value: d.channels.map(\.id))
    }

    private func load() async {
        do {
            found = try await session.client.get("/settings/notifications")
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { failure = error.localizedDescription }
    }

    /// The dialog has gone: the row is seen to change.
    private func saved(_ channel: SetChannel) async {
        if let i = found?.channels.firstIndex(where: { $0.id == channel.id }) { found?.channels[i] = channel } else { found?.channels.append(channel) }
        await load()
        withAnimation(.surface) { fresh = channel.id }
        try? await Task.sleep(for: .seconds(1.6))
        withAnimation(.easeOut(duration: 0.8)) { fresh = nil }
    }
}

/// One place that is told: its mark and name, and words only when it is paused, is told something
/// else than problems, or could not be reached.
private struct ChannelRow: View {
    let channel: SetChannel
    let scope: ChannelScope
    let reload: () async -> Void
    let edit: () -> Void
    let delete: () -> Void
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @State private var testing = false
    @State private var delivered = false

    var body: some View {
        HStack(spacing: 16) {
            BrandLogo(channel.kind).opacity(channel.enabled ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 2) {
                NameLine(channel.name) {
                    if delivered {
                        HStack(spacing: 6) {
                            DrawnCheck(size: 14)
                            Text("Delivered")
                        }
                        .foregroundStyle(.success)
                        .transition(.opacity)
                    } else if let value { Text(value).monospacedDigit() }
                }
                if channel.enabled, let problem { Text(problem).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true) }
            }
            .accessibilityElement(children: .combine)
            RowMenu("More for \(channel.name)") {
                Button("Send a Test") { Task { await test() } }.disabled(!channel.enabled || testing)
                Button("Edit…", action: edit)
                Button(channel.enabled ? "Pause" : "Resume") { Task { await pause() } }
                Divider()
                Button("Delete…", role: .destructive, action: delete)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
        .animation(.surface, value: delivered)
    }

    private var value: String? {
        if testing { return "Sending…" }
        if !channel.enabled { return "Paused" }
        return switch scope {
        case .problems: nil
        case .all: "Everything"
        case .servers: "Servers only"
        case .some: Format.plural(channel.events.count, "event")
        }
    }

    private var problem: String? { channel.lastError.isEmpty ? nil : channel.lastProblem?.line ?? channel.lastError.asSentence }

    private func test() async {
        testing = true
        do {
            let result: SetCheckResult = try await session.client.call("POST", "/settings/notifications/\(channel.id)/test")
            if result.error.isEmpty { delivered = true } else { toasts.fail("\(channel.name): \(result.problem?.line ?? result.error)") }
        } catch { toasts.fail(error) }
        testing = false
        await reload()
        try? await Task.sleep(for: .seconds(2.4))
        delivered = false
    }

    private func pause() async {
        do {
            try await session.client.send("PATCH", "/settings/notifications/\(channel.id)", body: ["enabled": !channel.enabled])
            await reload()
        } catch { toasts.fail(error) }
    }
}
