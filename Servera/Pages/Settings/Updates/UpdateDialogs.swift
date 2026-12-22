import SwiftUI

/// A question the password answers: what will happen, then the password, then the act.
struct UpgradeQuestion: View {
    let title: String
    let text: String
    /// Closes the dialog itself, once the page shows what it started.
    let run: (OwnerProof) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var proof = OwnerProof()
    @State private var failure: String?

    var body: some View {
        DialogFrame(title, text: text) {
            VStack(alignment: .leading, spacing: 20) {
                OwnerFields(proof: $proof)
                RedLine(failure)
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton()
            WorkButton("Upgrade", .primary) {
                failure = nil
                do { try await run(proof) } catch { withAnimation(.surface) { failure = error.localizedDescription.asSentence } }
            }
            .disabled(proof.password.isEmpty)
            .keyboardShortcut(.defaultAction)
        }
        .onChange(of: proof) { failure = nil }
        .returnPresses()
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
            CopyButton(text, label: "Copy the Log", worded: true).padding(.leading, -10)
        }
    }
}

/// When Servera may update itself (ADR 0104).
struct AutoUpdateDialog: View {
    let version: String
    let auto: SetUpgrade.Auto?
    let changed: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var hours: AutoHours
    @State private var proof = OwnerProof()
    @State private var failure: String?

    init(version: String, auto: SetUpgrade.Auto?, changed: @escaping () async -> Void) {
        self.version = version
        self.auto = auto
        self.changed = changed
        _hours = State(initialValue: auto?.window ?? AutoHours())
    }

    var body: some View {
        let parts = Version.plain(version).split(separator: ".").prefix(2).compactMap { Int($0) }
        DialogFrame("Update automatically", text: parts.count == 2 ? "Servera installs \(parts[0]).\(parts[1]).x by itself, with a backup first. \(parts[0]).\(parts[1] + 1) waits for you." : nil) {
            VStack(alignment: .leading, spacing: 20) {
                HoursFields(hours: $hours)
                OwnerFields(proof: $proof, focuses: false)
                RedLine(failure)
            }
        } footer: {
            // Turning it off is no risk: it asks for nothing.
            if auto != nil { WorkButton("Turn Off", .ghost) { await save(nil) }.modifier(AsideButton()) }
            Button("Cancel") { dismiss() }.dialogButton()
            WorkButton(auto == nil ? "Turn On" : "Save", .primary) { await save(hours) }
                .disabled(proof.password.isEmpty)
                .keyboardShortcut(.defaultAction)
        }
        .onChange(of: proof) { failure = nil }
        .returnPresses()
    }

    private struct Request: Encodable, Sendable { let window: AutoHours?; let password: String?; let code: String? }

    private func save(_ window: AutoHours?) async {
        failure = nil
        do {
            try await session.client.send("PUT", "/system/upgrade/auto", body: Request(window: window, password: window == nil ? nil : proof.password, code: window == nil ? nil : proof.code))
            await changed()
            dismiss()
        } catch { withAnimation(.surface) { failure = error.localizedDescription.asSentence } }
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
                HStack(spacing: 12) {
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
