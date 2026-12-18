import SwiftUI

/// The project's Observability (ObservabilityPage.tsx): the environment's own dashboard of blocks
/// (usage, resource charts, HTTP traffic and logs across its services) on one time range,
/// refreshing on its own while Live is on. The dashboard is kept as the document the API gives and
/// written back whole.
struct ObservabilityScreen: View {
    let context: ProjectContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var blocks: Loadable<[JSONValue]> = .loading
    @State private var range = "1h"
    @State private var live = true
    @State private var services: [ProjCanvas.Item] = []
    @State private var editing: Editing?
    @State private var logs: LogsRequest?
    @State private var toast: Toast?

    enum Editing: Identifiable {
        case new
        case edit(ProjBlock)
        var id: String { if case .edit(let b) = self { b.id } else { "new" } }
    }

    struct LogsRequest: Identifiable {
        let query: String
        var id: String { query }
    }

    private var path: String { "/projects/\(context.project.id.uuidString)/dashboard" }

    /// Colour follows the service: its place in the project, whatever the block shows.
    private var slots: [String: Int] {
        var out: [String: Int] = [:]
        for (i, s) in services.enumerated() {
            out[s.id.uuidString.lowercased()] = i
            for v in s.volumes ?? [] { out[v.id.uuidString.lowercased()] = i }
        }
        return out
    }

    private var ctx: ProjBlockContext {
        ProjBlockContext(context: context, range: range, live: live, slots: slots) { q in logs = LogsRequest(query: q) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                bar
                switch blocks {
                case .loading:
                    #if os(macOS)
                    DSMarkLoader(minHeight: 480)
                    #else
                    VStack(spacing: 16) {
                        ForEach(0..<3, id: \.self) { _ in SkeletonBlock(radius: Theme.card).frame(height: 220) }
                    }
                    #endif
                case .failed(let reason):
                    LoadableView(state: Loadable<Int>.failed(reason), retry: load) { _ in EmptyView() }
                case .loaded(let list):
                    if list.isEmpty {
                        empty
                    } else {
                        grid(list.map { ProjBlock(raw: $0) })
                    }
                }
            }
            .padding(.horizontal, sizeClass == .regular ? 24 : 16)
            .padding(.vertical, 16)
            .frame(maxWidth: 1200)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.bg)
        .refreshable { await load() }
        .task(id: context.environmentID) {
            // The services with the blocks, not after them: Add Block lists them, and the charts
            // colour each by its place.
            async let canvas = try? context.client.projCanvas(context)
            await load()
            if let canvas = await canvas { services = canvas.services }
        }
        .toast($toast)
        .sheet(item: $editing) { e in
            ProjBlockSheet(initial: { if case .edit(let b) = e { b } else { nil } }(), services: services, ctx: ctx) { b in
                let list = blocks.value ?? []
                if case .edit(let old) = e {
                    save(list.map { ProjBlock(raw: $0).id == old.id ? b : $0 })
                } else {
                    save(list + [b])
                }
            }
        }
        .sheet(item: $logs) { r in
            NavigationStack {
                ProjLogsView(context: context, initialQuery: r.query, initialFrom: range)
                    .navigationTitle("Logs")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { logs = nil } } }
            }
        }
    }

    // MARK: Bar

    private var bar: some View {
        #if os(macOS)
        macBar
        #else
        iosBar
        #endif
    }

    #if os(macOS)
    /// ObservabilityPage.tsx's bar: Add Block, then the range menu and Live, all 36 high.
    private var macBar: some View {
        HStack(spacing: 8) {
            DSButton("Add Block", icon: .squarePlus) { editing = .new }
                .disabled(blocks.value == nil)
                .accessibilityIdentifier("proj-obs-add")
            Spacer(minLength: 0)
            Menu {
                Picker("Range", selection: $range) {
                    ForEach(ProjObs.ranges, id: \.0) { id, label in Text(label).tag(id) }
                }
            } label: {
                HStack(spacing: 8) {
                    DSIcon(.clock, size: 16).foregroundStyle(DS.fgMuted)
                    Text(ProjObs.ranges.first { $0.0 == range }?.1 ?? range).ds(DS.Text.body, .medium, leading: .none)
                }
                .foregroundStyle(DS.fg)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 1))
                .contentShape(.rect)
            }
            .menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            Button { live.toggle() } label: {
                HStack(spacing: 8) {
                    DSStatusDot(tone: live ? .success : .neutral, busy: live)
                    Text(live ? "Live" : "Paused").ds(DS.Text.body, .medium, leading: .none)
                }
                .foregroundStyle(live ? DS.success : DS.fgMuted)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(live ? DS.successSoft : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).strokeBorder(live ? .clear : DS.borderStrong, lineWidth: 1))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(live ? "Pause live updates" : "Resume live updates")
            .accessibilityHint(live ? "Live: refreshing every 15 seconds." : "Paused.")
        }
    }
    #endif

    private var iosBar: some View {
        HStack(spacing: 8) {
            SmallButton(title: "Add Block", systemImage: "plus.square") { editing = .new }
                .disabled(blocks.value == nil)
                .accessibilityIdentifier("proj-obs-add")
            Spacer(minLength: 0)
            Menu {
                Picker("Range", selection: $range) {
                    ForEach(ProjObs.ranges, id: \.0) { id, label in Text(label).tag(id) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "clock").foregroundStyle(Theme.fgMuted)
                    Text(ProjObs.ranges.first { $0.0 == range }?.1 ?? range)
                }
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(Theme.fg)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.borderStrong, lineWidth: 1))
                .contentShape(.rect)
            }
            #if os(macOS)
            // A menu draws its own label without the outline: keep the button's look.
            .menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            #endif
            Button { live.toggle() } label: {
                HStack(spacing: 7) {
                    ProjDot(tone: live ? .success : .neutral, busy: live).id(live)
                    Text(live ? "Live" : "Paused")
                }
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(live ? Theme.success : Theme.fgMuted)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(live ? Theme.success.opacity(0.14) : .clear, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(live ? .clear : Theme.borderStrong, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(live ? "Pause live updates" : "Resume live updates")
            .accessibilityHint(live ? "Live: refreshing every 15 seconds." : "Paused.")
            .sensoryFeedback(.selection, trigger: live)
        }
    }

    // MARK: Blocks

    /// One column on a phone; two on a wide window, a wide block across both.
    @ViewBuilder
    private func grid(_ list: [ProjBlock]) -> some View {
        if sizeClass == .regular {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(rows(list), id: \.first!.id) { row in
                    HStack(alignment: .top, spacing: 24) {
                        ForEach(row) { b in blockView(b, in: list) }
                        if row.count == 1, !row[0].wide { Color.clear.frame(maxWidth: .infinity) }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(list) { b in blockView(b, in: list) }
            }
        }
    }

    /// Blocks in the order they come, two to a row, a wide one alone, as the dashboard's grid flows.
    private func rows(_ list: [ProjBlock]) -> [[ProjBlock]] {
        var out: [[ProjBlock]] = []
        var pending: ProjBlock?
        for b in list {
            if b.wide {
                if let p = pending { out.append([p]); pending = nil }
                out.append([b])
            } else if let p = pending {
                out.append([p, b])
                pending = nil
            } else {
                pending = b
            }
        }
        if let p = pending { out.append([p]) }
        return out
    }

    private func blockView(_ b: ProjBlock, in list: [ProjBlock]) -> some View {
        let i = list.firstIndex { $0.id == b.id } ?? 0
        return PaneSection(title: b.title, detail: b.description) {
            Menu {
                menu(b, index: i, count: list.count)
            } label: {
                Image(systemName: "ellipsis").font(.ui.body).foregroundStyle(Theme.fgMuted).frame(width: 32, height: 28).contentShape(.rect)
            }
            .accessibilityLabel("\(b.title) options")
        } content: {
            ProjBlockBody(block: b, ctx: ctx)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func menu(_ b: ProjBlock, index i: Int, count: Int) -> some View {
        Button("Edit…", systemImage: "pencil") { editing = .edit(b) }
        Button(b.wide ? "Half Width" : "Full Width", systemImage: "rectangle.split.2x1") { update(b.id) { $0["wide"] = b.wide ? .null : .bool(true) } }
        Button("Move Up", systemImage: "arrow.up") { move(i, by: -1) }.disabled(i == 0)
        Button("Move Down", systemImage: "arrow.down") { move(i, by: 1) }.disabled(i == count - 1)
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) {
            save((blocks.value ?? []).filter { ProjBlock(raw: $0).id != b.id })
        }
    }

    private var empty: some View {
        VStack(spacing: 0) {
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow { mini(0.5, 0); mini(0.8, 1) }
                GridRow { mini(0.35, 2); mini(0.65, 3) }
            }
            .accessibilityHidden(true)
            Text("Observe this environment").font(.ui.title3.weight(.semibold)).foregroundStyle(Theme.fg).padding(.top, 28)
            Text("Usage, resource charts, HTTP traffic and logs of every service here, on one page you arrange yourself.")
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fgMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
                .padding(.top, 8)
            #if os(macOS)
            VStack(spacing: 10) {
                DSButton("Start with a Simple Dashboard", variant: .primary, fill: true) {
                    save(ProjObs.simpleDashboard())
                    toast = Toast(text: "Dashboard created")
                }
                DSButton("Add a Block", icon: .plus, fill: true) { editing = .new }
            }
            .frame(maxWidth: 320)
            .padding(.top, 28)
            #else
            VStack(spacing: 10) {
                Button("Start with a Simple Dashboard") {
                    save(ProjObs.simpleDashboard())
                    toast = Toast(text: "Dashboard created")
                }
                .buttonStyle(PrimaryButtonStyle())
                Button { editing = .new } label: { Label("Add a Block", systemImage: "plus") }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .frame(maxWidth: 300)
            .padding(.top, 28)
            #endif
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .padding(.horizontal, 20)
        .overlay(RoundedRectangle(cornerRadius: Theme.panel).strokeBorder(Theme.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }

    /// A small chart drawn as bars, for the empty dashboard's picture.
    private func mini(_ h: Double, _ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(Theme.surface3).frame(width: 30, height: 5)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<12, id: \.self) { j in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Theme.fgSubtle.opacity(0.4))
                        .frame(height: 40 * (0.2 + abs(sin(Double((j + 1) * (i + 2)))) * 0.8 * h))
                }
            }
            .frame(height: 40, alignment: .bottom)
        }
        .padding(8)
        .frame(width: 104, height: 72)
        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.borderStrong, lineWidth: 1))
    }

    // MARK: Saving

    private func load() async {
        struct Answer: Decodable, Sendable { let blocks: [JSONValue]? }
        do {
            let answer: Answer = try await context.client.get(path, query: context.query)
            blocks = .loaded(answer.blocks ?? [])
        } catch {
            if blocks.value == nil { blocks = .failed(error.localizedDescription) }
        }
    }

    private func update(_ id: String, _ edit: (inout JSONValue) -> Void) {
        save((blocks.value ?? []).map { raw in
            guard ProjBlock(raw: raw).id == id else { return raw }
            var b = raw
            edit(&b)
            return b
        })
    }

    private func move(_ i: Int, by d: Int) {
        var list = blocks.value ?? []
        guard list.indices.contains(i), list.indices.contains(i + d) else { return }
        list.swapAt(i, i + d)
        save(list)
    }

    /// Shows the change at once and writes the whole dashboard; a failure puts back what was there.
    private func save(_ next: [JSONValue]) {
        let previous = blocks
        withAnimation(.snappy) { blocks = .loaded(next) }
        Task {
            struct Payload: Encodable, Sendable { let blocks: [JSONValue] }
            do {
                try await context.client.send("PUT", path, query: context.query, body: Payload(blocks: next))
            } catch {
                withAnimation { blocks = previous }
                toast = Toast(text: error.localizedDescription, failed: true)
            }
        }
    }
}
