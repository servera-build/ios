import SwiftUI

/// A service made from an image: which one, what pulls it, and how it stays up to date.
struct ImageSource: View {
    @Environment(ServiceSettings.self) private var settings
    @Environment(Route.self) private var route
    @State private var asking: SourceQuestion?
    @State private var newer = NewerImage()
    @State private var credentials: [SvcRegistries.Credential] = []

    var body: some View {
        let running = newer.running(settings.item)
        Pane {
            TextSetting("source.image", prompt: "ghcr.io/owner/app:latest", check: { $0.isEmpty ? "It needs an image to run." : SettingCheck.image($0) }, mono: true,
                        mark: AnyView(mark), menu: AnyView(menu(running)), read: { AddUnderstand.readImage($0) ?? $0 })
            ImageUpdateSetting(newer: newer)
            AutoUpdateSetting()
            // A public image needs none; a private one without them says so in the deployment that fails (ADR 0050).
            if let credential = svcCredential(credentials, for: settings["source.image"].string ?? "") {
                SettingRow("Credentials", value: "\(credential.username) at \(credential.registry)", action: { route.open(settings: .sources) }).anchored("credentials")
            }
        }
        .task(id: settings.item.deployment?.id) { await newer.load(settings) }
        .task {
            guard let workspace = settings.session.workspace?.id else { return }
            let answer: SvcRegistries? = try? await settings.client.get("/workspaces/\(workspace.uuidString)/registries")
            credentials = answer?.registries ?? []
        }
        .modifier(SourceDialogs(asking: $asking, name: "the image"))
    }

    private var mark: some View {
        ServiceIcon(kind: "app", template: nil, icon: nil, sourceType: "image", repo: nil, image: settings["source.image"].string, size: 18)
    }

    @ViewBuilder
    private func menu(_ running: String?) -> some View {
        if let running { Button("Copy Digest") { Clipboard.copy(running) } }
        Button("Use a Repository Instead…") { asking = .repository }
        Divider()
        Button("Disconnect…", role: .destructive) { asking = .disconnect }
    }
}

/// Whether the tag of an image has a newer one than the one that runs.
@MainActor
@Observable
final class NewerImage {
    struct Update: Decodable, Sendable {
        let serviceId: UUID
        let image: String
        let currentDigest: String?
        let currentVersion: String?
        let latestDigest: String?
        let latestVersion: String?
        let foundAt: Date?

        var change: String {
            if let from = currentVersion, let to = latestVersion, !from.isEmpty, !to.isEmpty, from != to { return "\(from) → \(to)" }
            return latestVersion.flatMap { $0.isEmpty ? nil : $0 } ?? svcShortDigest(latestDigest)
        }
    }

    private(set) var update: Update?

    /// The digest of the image that runs, for whoever compares it.
    func running(_ item: CanvasService) -> String? {
        guard item.deployment?.status == .active else { return nil }
        return [item.deployment?.source?.digest, update?.currentDigest].compactMap { $0 }.first { !$0.isEmpty }
    }

    /// What is looked at before a database starts on another image (ADR 0027); of MongoDB nothing is.
    static func dataCheck(_ item: CanvasService) -> String {
        item.service.template == "mongo" ? "" : "The data is checked first: an image that cannot open it is refused, and the database keeps running."
    }

    func load(_ settings: ServiceSettings) async {
        let list: [Update]? = try? await settings.client.get("/projects/\(settings.project.id.uuidString)/image-updates", query: settings.query)
        if let list { withAnimation(.panel) { update = list.first { $0.serviceId == settings.service } } }
    }
}

/// The tag has a newer image: Update deploys it. A database restarts on it after the checks of ADR
/// 0027, so it asks first.
struct ImageUpdateSetting: View {
    let newer: NewerImage
    @Environment(ServiceSettings.self) private var settings
    @Environment(Toasts.self) private var toasts
    @State private var asking = false
    @State private var problem: String?

    var body: some View {
        if let update = newer.update {
            SettingRow("Newer image", hint: [update.foundAt.map { "Found \(Format.ago($0))." }, when.map { "It is deployed by itself \($0)." }].compactMap { $0 }.joined(separator: " "),
                       problem: problem, value: update.change) {
                if settings.canEdit {
                    WorkButton("Update", .secondary, .small) {
                        if settings.isDatabase { asking = true } else {
                            do { try await apply(); problem = nil } catch { problem = error.localizedDescription }
                        }
                    }
                }
            }
            .anchored("update")
            .confirm("Update \(settings.name)?", isPresented: $asking,
                     text: "It restarts on the newest \(update.image) (\(update.change)), usually within seconds. \(NewerImage.dataCheck(settings.item))".trimmingCharacters(in: .whitespaces),
                     action: "Update", danger: false, perform: apply)
        }
    }

    /// When the window takes it by itself.
    private var when: String? {
        guard let window = UpdateWindow(settings["source.autoUpdate"]) else { return nil }
        let next = svcNextWindow(start: window.start, end: window.end, days: window.days)
        return next == "now" ? "within minutes" : "on \(next)"
    }

    private func apply() async throws {
        try await settings.client.post("\(settings.path)/image-update", query: settings.query)
        toasts.show("Deploying the newest image of \(settings.name)")
        await settings.project.loadServices()
        await newer.load(settings)
    }
}

/// When a newer image is taken by itself (ADR 0053), as the settings have it: hours in UTC, and the
/// days, 0 for Sunday; none for every day.
struct UpdateWindow: Equatable {
    var start = 2
    var end = 5
    var days: [Int] = []

    init() {}

    init?(_ value: JSONValue) {
        guard !value.isNull else { return nil }
        start = value["startHour"].int ?? 2
        end = value["endHour"].int ?? 5
        days = (value["days"].array ?? []).compactMap(\.int)
    }

    var value: JSONValue {
        var fields: [String: JSONValue] = ["startHour": .number(Double(start)), "endHour": .number(Double(end))]
        if !days.isEmpty { fields["days"] = .array(days.map { .number(Double($0)) }) }
        return .object(fields)
    }

    /// The days in as few words as they take: "Weekdays", "Mon–Sat", "Mon, Wed, Fri".
    private var dayWords: String {
        let at = svcDays.indices.filter { days.contains(svcDays[$0].0) }, name = { (i: Int) in String(svcDays[i].2.prefix(3)) }
        guard let first = at.first, let last = at.last, at.count < 7 else { return "Every day" }
        if at == Array(0...4) { return "Weekdays" }
        if at == [5, 6] { return "Weekends" }
        return at.count > 2 && last - first == at.count - 1 ? "\(name(first))–\(name(last))" : at.map(name).joined(separator: ", ")
    }

    /// "Every day, 02:00–05:00 UTC"; without the hours when it is open all day.
    var words: String {
        let when = dayWords
        return start == end ? when : "\(when), \(svcHour(start))–\(svcHour(end)) UTC"
    }

    /// What the hours mean where that is not plain.
    var note: String? {
        if start == end { return "Any time of the day." }
        let parts = [start > end ? "Past midnight, into the next day." : nil, svcLocalHint(start: start, end: end).map { "\($0)." }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// Update automatically: a newer image of the tag is taken by itself inside a window. It is the
/// server's own setting, so it applies when it is saved and never waits for a deploy.
struct AutoUpdateSetting: View {
    @Environment(ServiceSettings.self) private var settings
    @State private var open = false

    var body: some View {
        let window = UpdateWindow(settings["source.autoUpdate"])
        SwitchControlRow(title: "Update automatically", hint: "Deploys a newer image of the tag by itself.", isOn: window != nil) { on in
            try await settings.save("source.autoUpdate", on ? UpdateWindow().value : .null)
        }
        .anchored("source.autoUpdate")
        if let window {
            SettingRow("Update window", value: window.words, action: settings.canEdit ? { open = true } : nil)
                .dialog(isPresented: $open) { UpdateWindowDialog(window: window).environment(settings) }
        }
    }
}

private struct UpdateWindowDialog: View {
    @State var window: UpdateWindow
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingForm("Update Window", text: "A newer image is deployed in this window, once. If that fails, the service keeps the image it has.") {
            let value = window.value
            try await settings.save("source.autoUpdate", value)
            dismiss()
        } fields: {
            HStack(spacing: 4) {
                ForEach(svcDays, id: \.0) { day, letter, name in
                    let on = window.days.isEmpty || window.days.contains(day)
                    Button { withAnimation(.press) { toggle(day) } } label: {
                        Text(letter).type(.body, .medium).foregroundStyle(on ? .accentFg : .fgMuted)
                            .frame(width: 40, height: 40)
                            .background(on ? .accent : .surface2, in: .circle)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    // The last day cannot go: none would mean all of them again.
                    .disabled(window.days == [day])
                    .help(name)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(on ? [.isToggle, .isSelected] : .isToggle)
                    if day != 0 { Spacer(minLength: 0) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    FormField("From") { PickerButton("From", selection: $window.start, options: hours, asField: true) }
                    FormField("To") { PickerButton("To", selection: $window.end, options: hours, asField: true) }
                }
                if let note = window.note { Text(note).type(.caption).foregroundStyle(.fgMuted) }
            }
        }
    }

    private var hours: [(value: Int, label: String)] { (0..<24).map { ($0, "\(svcHour($0)) UTC") } }

    private func toggle(_ day: Int) {
        // No day chosen means every day, so the first press leaves all but that one.
        let now = window.days.isEmpty ? svcDays.map(\.0) : window.days
        let next = now.contains(day) ? now.filter { $0 != day } : (now + [day]).sorted()
        window.days = next.count == 7 ? [] : next
    }
}
