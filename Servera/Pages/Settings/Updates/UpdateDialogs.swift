import SwiftUI

/// What will happen, who asks for it, then the act.
struct UpgradeQuestion: View {
    let title: String
    let text: String
    /// Closes the dialog itself, once the page shows what it started.
    let run: (Identity) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var proof: Proof?
    @State private var identity = Identity()
    @State private var failure: String?

    var body: some View {
        DialogFrame(title, text: text) {
            OwnerFields(identity: $identity, failure: failure)
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Update", .primary) {
                guard let proof else { return }
                failure = nil
                do { try await proof.run { try await run(identity.trimmed) } } catch is CancellationError {} catch { withAnimation(.surface) { failure = error.said.asSentence } }
            }
            .keyboardShortcut(.defaultAction)
        }
        .modifier(Asking(proof: $proof))
        .onChange(of: identity) { failure = nil }
    }
}

/// The commands that do what the button does.
struct UpgradeCommands: View {
    let v: SetVersion
    /// Servera's own server, too.
    let own: Bool
    let others: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if own, let command = v.command { CodeBlock(command, title: "On the server that runs Servera", copies: command) }
            if others > 0 {
                let command = "sudo /opt/servera/upgrade.sh --agent-only --version \(own ? v.latest?.version ?? v.current : v.current)"
                CodeBlock(command, title: "\(own ? "Then on" : "On") \(others == 1 ? "the other server" : "each other server")", copies: command)
            }
        }
    }
}

/// The upgrader's lines, from the end: what went wrong stands there.
struct UpgradeLog: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                Text(text.trimmingCharacters(in: .whitespacesAndNewlines)).type(.caption, mono: true).lineSpacing(4).foregroundStyle(.fgMuted)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 320)
            CopyButton(text, label: "Copy the log", worded: true).padding(.leading, -10)
        }
    }
}

/// When Servera may update itself (ADR 0104).
struct AutoUpdateDialog: View {
    let version: String
    let changed: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    /// What it was opened for stays, also while the answer comes in and the dialog goes.
    @State private var on: Bool
    @State private var hours: AutoHours
    @State private var proof: Proof?
    @State private var identity = Identity()
    @State private var failure: String?

    init(version: String, auto: SetUpgrade.Auto?, changed: @escaping () async -> Void) {
        self.version = version
        self.changed = changed
        _on = State(initialValue: auto != nil)
        _hours = State(initialValue: auto?.window ?? AutoHours())
    }

    var body: some View {
        let parts = Version.plain(version).split(separator: ".").prefix(2).compactMap { Int($0) }
        DialogFrame(on ? "Update Window" : "Update Automatically", text: parts.count == 2 ? "Servera installs \(parts[0]).\(parts[1]).x by itself, with a backup first. \(parts[0]).\(parts[1] + 1) waits for you." : nil) {
            VStack(alignment: .leading, spacing: 20) {
                HoursFields(hours: $hours)
                OwnerFields(identity: $identity, failure: failure, first: false)
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton(on ? "Save" : "Turn On", .primary) { await save() }
                .keyboardShortcut(.defaultAction)
        }
        .modifier(Asking(proof: $proof))
        .onChange(of: identity) { failure = nil }
    }

    /// Without a window it is turned off, which is no risk: it asks for nothing.
    struct Request: Encodable, Sendable { var window: AutoHours?, password: String?, code: String? }

    private func save() async {
        guard let proof else { return }
        failure = nil
        do {
            let who = identity.trimmed
            try await proof.run { try await session.client.send("PUT", "/system/upgrade/auto", body: Request(window: hours, password: who.password, code: who.code)) }
            await changed()
            dismiss()
        } catch is CancellationError {} catch { withAnimation(.surface) { failure = error.said.asSentence } }
    }
}

/// The days as seven round buttons, and the hours in UTC with what they are here.
private struct HoursFields: View {
    @Binding var hours: AutoHours

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 0) {
                ForEach(AutoHours.week, id: \.day) { day, letter, name in
                    let on = hours.days?.isEmpty != false || hours.days!.contains(day)
                    Button { withAnimation(.press) { toggle(day) } } label: {
                        Text(letter).type(.body, .medium).foregroundStyle(on ? .accentFg : .fgMuted)
                            .frame(width: 40, height: 40)
                            .background(on ? .accent : .surface2, in: .circle)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    // The last day cannot go: none would mean all of them again.
                    .allowsHitTesting(hours.days != [day])
                    .help(name)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    if day != 0 { Spacer(minLength: 0) }
                }
            }
            .sensoryFeedback(.selection, trigger: hours.days)
            VStack(alignment: .leading, spacing: 8) {
                FieldRow {
                    FormField("From") { PickerButton("From", selection: $hours.startHour, options: clock, asField: true) }
                    FormField("To") { PickerButton("To", selection: $hours.endHour, options: clock, asField: true) }
                }
                if let note = hours.note { Text(note).type(.caption).foregroundStyle(.fgMuted) }
            }
        }
    }

    private var clock: [(value: Int, label: String)] { (0..<24).map { ($0, "\(AutoHours.clock($0)) UTC") } }

    private func toggle(_ day: Int) {
        // No day chosen means every day, so the first press leaves all but that one.
        let now = hours.days?.isEmpty != false ? AutoHours.week.map(\.day) : hours.days!
        let next = now.contains(day) ? now.filter { $0 != day } : (now + [day]).sorted()
        hours.days = next.count == 7 ? nil : next
    }
}
