import SwiftUI

/// What a service is called and how it looks, and its end.
struct GeneralSettings: View {
    var body: some View {
        Groups {
            Pane {
                NameSetting()
                IconSetting().anchored("icon")
            }
            DeleteSetting()
        }
    }
}

struct NameSetting: View {
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        SettingField(title: "Name", value: settings.name, check: { $0.isEmpty ? "It needs a name." : $0.count > 64 ? "Use at most 64 letters." : nil }, keys: .name) { name in
            try await settings.client.patch(settings.path, body: ["name": name])
            await settings.project.loadServices()
        }
        .anchored("name")
    }
}

struct DeleteSetting: View {
    @Environment(ServiceSettings.self) private var settings
    @Environment(Route.self) private var route

    var body: some View {
        if settings.isAdmin {
            Pane {
                ActionRow("Delete Service…", danger: true) {
                    route.asking = ServiceQuestion(kind: .delete, project: settings.project.id, service: settings.service)
                }
                .anchored("delete")
            }
        }
    }
}

/// The logo a service shows: that of what it runs, unless another is chosen.
private struct IconSetting: View {
    struct Logo: Decodable, Sendable, Identifiable {
        let icon: String
        let name: String
        var id: String { icon }
    }

    /// The logos of the known images; every template brings its own.
    private static let known = [Logo(icon: "postgres", name: "PostgreSQL"), Logo(icon: "mysql", name: "MySQL"), Logo(icon: "mariadb", name: "MariaDB"),
                                Logo(icon: "mongo", name: "MongoDB"), Logo(icon: "redis", name: "Redis")]

    @Environment(ServiceSettings.self) private var settings
    @State private var logos = known
    @State private var choosing = false
    @State private var problem: String?

    private var now: Logo? { logos.first { $0.icon == settings.item.service.icon } }

    var body: some View {
        let name = now?.name ?? "Automatic"
        Group {
            if settings.canEdit {
                SettingRow("Icon", problem: problem, stacks: true) {
                    Button { choosing = true } label: {
                        FieldFace {
                            ServiceIcon(settings.item, size: 18)
                            Text(name).type(.body).foregroundStyle(.fg).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Icon").accessibilityValue(name)
                }
            } else {
                SettingRow("Icon", value: name) { ServiceIcon(settings.item, size: 18) }
            }
        }
        .task {
            guard let stacks: [Logo] = try? await settings.client.get("/stacks") else { return }
            var seen = Set(Self.known.map(\.icon))
            logos = (Self.known + stacks.filter { !$0.icon.isEmpty && seen.insert($0.icon).inserted })
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        .dialog(isPresented: $choosing, size: .small) {
            SearchList("Icon", prompt: "Search", none: "No icon matches.", items: [Logo(icon: "", name: "Automatic")] + logos, chosen: now?.icon ?? "", text: \.name) { logo in
                mark(logo)
                Text(logo.name)
            } pick: { logo in
                try await choose(logo)
            }
        }
    }

    private func mark(_ logo: Logo) -> some View {
        let source = settings.item.config?.source
        return logo.icon.isEmpty
            ? ServiceIcon(kind: "app", template: settings.item.service.template, icon: nil, sourceType: source?.type, repo: source?.repo, image: source?.image, size: 18)
            : ServiceIcon(kind: "app", template: nil, icon: logo.icon, sourceType: nil, repo: nil, image: nil, size: 18)
    }

    private func choose(_ logo: Logo) async throws {
        guard logo.icon != now?.icon ?? "" else { return }
        try await settings.client.patch(settings.path, body: ["icon": logo.icon])
        await settings.project.loadServices()
        problem = nil
    }
}

/// One of many, found by typing: a dialog that closes when something is picked.
struct SearchList<Item: Identifiable & Sendable, Label: View>: View {
    let title: String
    let prompt: String
    /// What it says when nothing matches.
    let none: String
    let items: [Item]
    let chosen: Item.ID
    let text: (Item) -> String
    @ViewBuilder let label: (Item) -> Label
    let pick: (Item) async throws -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts

    init(_ title: String, prompt: String, none: String, items: [Item], chosen: Item.ID, text: @escaping (Item) -> String,
         @ViewBuilder label: @escaping (Item) -> Label, pick: @escaping (Item) async throws -> Void) {
        self.title = title
        self.prompt = prompt
        self.none = none
        self.items = items
        self.chosen = chosen
        self.text = text
        self.label = label
        self.pick = pick
    }

    private var hits: [Item] {
        let typed = query.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? items : items.filter { text($0).localizedCaseInsensitiveContains(typed) }
    }

    var body: some View {
        DialogFrame(title) {
            VStack(alignment: .leading, spacing: 12) {
                Field(prompt, text: $query, prompt: prompt, focusesFirst: true) { if let first = hits.first { take(first) } }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if hits.isEmpty { Text(none).type(.body).foregroundStyle(.fgMuted).frame(maxWidth: .infinity).padding(.vertical, 24) }
                        ForEach(hits) { item in
                            PickRow(on: item.id == chosen) { take(item) } label: { label(item) }
                        }
                    }
                }
                .frame(height: 360)
                .padding(.horizontal, -10)
            }
        }
    }

    private func take(_ item: Item) {
        Task {
            do { try await pick(item); dismiss() } catch { toasts.fail(error) }
        }
    }
}

/// Something to pick from a list in a dialog.
struct PickRow<Label: View>: View {
    var on = false
    let action: () -> Void
    @ViewBuilder var label: Label

    init(on: Bool = false, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.on = on
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                HStack(spacing: 12) { label.lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading)
                if on { Icon(.check, size: 16) }
            }
            .type(.body)
            .foregroundStyle(.fg)
            .padding(.horizontal, 10)
            .frame(minHeight: Size.target + 8)
            .contentShape(.rect)
        }
        .buttonStyle(PickStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private struct PickStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

        private struct Look: View {
            let configuration: Configuration
            @State private var hovered = false

            var body: some View {
                configuration.label
                    .background { if hovered || configuration.isPressed { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(.surface2) } }
                    .onHover { hovered = $0 }
            }
        }
    }
}
