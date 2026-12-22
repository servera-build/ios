import SwiftUI

/// Where problems are told, and the email server that emails go through.
struct NotificationsPane: View {
    @Environment(Session.self) private var session
    @State private var found: SetNotifications?
    @State private var failure: String?
    @State private var editing: SetChannelEdit?
    @State private var deleting: SetChannel?
    @State private var settingUpEmail = false

    var body: some View {
        Groups {
            Loaded(found, failure: failure, rows: 3, retry: load) { d in
                Pane {
                    ForEach(d.channels) { channel in
                        ChannelRow(channel: channel, everything: channel.events.count >= d.events.count, reload: load,
                                   edit: { editing = SetChannelEdit(channel: channel) }, delete: { deleting = channel })
                    }
                    if d.channels.isEmpty {
                        EmptyRow("No one is told about problems yet") {
                            Button("Add Channel") { editing = SetChannelEdit(channel: nil) }.buttonStyle(.pill(.primary, .small))
                        }
                    } else {
                        ActionRow("Add Channel", icon: .plus) { editing = SetChannelEdit(channel: nil) }
                    }
                }
                Pane {
                    Row("Email Server", value: d.smtp.configured ? "\(d.smtp.host ?? ""):\(d.smtp.port ?? 587)" : "Not set up") { settingUpEmail = true }
                }
            }
        }
        .animation(.surface, value: found?.channels)
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .sheet(item: $editing) { edit in
            if let d = found {
                SetChannelSheet(channel: edit.channel, events: d.events, platformEvents: d.platformEvents, smtpReady: d.smtp.configured) { _ in await load() }
            }
        }
        .dialog(isPresented: $settingUpEmail) { if let smtp = found?.smtp { EmailServerDialog(smtp: smtp, saved: load) } }
        .dialog(item: $deleting, size: .small) { channel in
            QuestionFrame("Delete \(channel.name)?", text: "Servera stops sending alerts there. To stop only for a while, pause it instead.", action: "Delete") {
                try await session.client.delete("/settings/notifications/\(channel.id.uuidString)")
                deleting = nil
                await load()
            }
        }
    }

    private func load() async {
        do {
            found = try await session.client.get("/settings/notifications")
            failure = nil
        } catch { failure = error.localizedDescription }
    }
}

/// One place that is told: its mark and name, and words only when it is paused or could not be
/// reached.
private struct ChannelRow: View {
    let channel: SetChannel
    let everything: Bool
    let reload: () async -> Void
    let edit: () -> Void
    let delete: () -> Void
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @State private var testing = false
    @State private var delivered = false

    var body: some View {
        Row(channel.name, lead: ChannelMark(kind: channel.kind).opacity(channel.enabled ? 1 : 0.5), note: channel.enabled ? problem : nil, tone: .danger, value: value) {
            RowMenu("More for \(channel.name)") {
                Button("Send a Test") { Task { await test() } }.disabled(!channel.enabled || testing)
                Button("Edit…", action: edit)
                Button(channel.enabled ? "Pause" : "Resume") { Task { await pause() } }
                Divider()
                Button("Delete…", role: .destructive, action: delete)
            }
        }
    }

    private var value: String? {
        testing ? "Sending…" : delivered ? "Delivered" : !channel.enabled ? "Paused" : everything ? nil : "Servers only"
    }

    /// What went wrong, then what to do, in one line.
    private var problem: String? {
        guard !channel.lastError.isEmpty else { return nil }
        guard let problem = channel.lastProblem else { return channel.lastError }
        return problem.fix.map { "\(problem.summary). \($0)" } ?? problem.summary
    }

    private func test() async {
        testing = true
        defer { testing = false }
        do {
            let result: SetCheckResult = try await session.client.call("POST", "/settings/notifications/\(channel.id.uuidString)/test")
            if result.error.isEmpty { delivered = true } else { toasts.fail("\(channel.name): \(result.problem?.summary ?? result.error)") }
        } catch { toasts.fail(error) }
        await reload()
        try? await Task.sleep(for: .seconds(2.4))
        delivered = false
    }

    private func pause() async {
        do {
            try await session.client.send("PATCH", "/settings/notifications/\(channel.id.uuidString)", body: ["enabled": !channel.enabled])
            await reload()
        } catch { toasts.fail(error) }
    }
}

/// A channel's mark in the text's colour.
struct ChannelMark: View {
    let kind: String
    var size: CGFloat = 20

    var body: some View {
        Group {
            switch kind {
            case "slack", "discord", "telegram": Image("set-\(kind)").renderingMode(.template).resizable().scaledToFit()
            case "email": Icon(.mail, size: size)
            default: Icon(.webhook, size: size)
            }
        }
        .frame(width: size, height: size)
        .foregroundStyle(.fg)
        .accessibilityHidden(true)
    }
}

/// The email server, filled in with what is stored; the password only goes one way.
private struct EmailServerDialog: View {
    let smtp: SetSMTP
    let saved: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var form: Form
    @State private var failure: String?

    private struct Form: Encodable, Sendable {
        var host: String
        var port: Int
        var username: String
        var password = ""
        var from: String
        var tls: String
    }

    init(smtp: SetSMTP, saved: @escaping () async -> Void) {
        self.smtp = smtp
        self.saved = saved
        let security = smtp.tls ?? ""
        _form = State(initialValue: Form(host: smtp.host ?? "", port: smtp.port ?? 587, username: smtp.username ?? "", from: smtp.from ?? "",
                                         tls: security.isEmpty ? "starttls" : security))
    }

    var body: some View {
        DialogFrame("Email Server") {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 12) {
                    FormField("Host") { Field("Host", text: $form.host, prompt: "smtp.example.com", focusesFirst: true) }
                    FormField("Port") { Field("Port", text: Binding(get: { String(form.port) }, set: { form.port = Int($0) ?? 0 })) }.frame(width: 88)
                }
                FormField("Security") {
                    PickerButton("Security", selection: $form.tls, options: [("starttls", "STARTTLS"), ("tls", "TLS"), ("none", "None (local relay)")], asField: true)
                }
                FormField("Username") { Field("Username", text: $form.username) }
                FormField("Password", hint: smtp.configured ? "Empty keeps the stored one" : nil) { Field("Password", text: $form.password, secure: true) }
                FormField("From", error: failure) { Field("From", text: $form.from, prompt: "servera@example.com") }
            }
        } footer: {
            Button("Cancel") { dismiss() }.buttonStyle(.pill(.secondary))
            WorkButton("Save", .primary) { await save() }.disabled(form.host.isEmpty || form.from.isEmpty || form.port == 0).keyboardShortcut(.defaultAction)
        }
    }

    private func save() async {
        do {
            try await session.client.send("PUT", "/settings/smtp", body: form)
            await saved()
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
