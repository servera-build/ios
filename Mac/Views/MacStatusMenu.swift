import SwiftUI

/// The menu bar's Servera: how each installation is, in the words of its window's bar, what needs
/// someone and what is being deployed, each a way to its place.
struct MacStatusMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    private var installations: [Installation] { model.installations.filter { !$0.isDemo } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(installations) { installation in
                MacStatusSection(installation: installation, named: installations.count > 1) { place, state in
                    show { model.open(place, on: installation.id, showsState: state) }
                }
                Hairline().padding(.horizontal, 12)
            }
            VStack(alignment: .leading, spacing: 0) {
                MacMenuRow("Open Servera") { show {} }
                MacMenuRow("Settings…", keys: "⌘,") { show { MacWindows.shared.open() } }.keyboardShortcut(",")
                MacMenuRow("Quit Servera", keys: "⌘Q") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .padding(6)
        }
        .frame(width: 360)
        .onOver()
    }

    private func show(_ then: () -> Void) {
        dismiss()
        NSApp.activate()
        if MacWindows.shared.openMain == nil { MacWindows.shared.openMain = { openWindow(id: "main") } }
        MacWindows.shared.ensureMain()
        then()
    }
}

/// One installation: its state, large enough to be the answer, and the rows that explain it.
private struct MacStatusSection: View {
    let installation: Installation
    /// Its name stands beside the state where there is more than one to mix up.
    let named: Bool
    let open: (Place, _ state: Bool) -> Void
    @State private var notifier = LiveNotifier.shared
    @State private var home = MacHome.shared

    /// The most rows a menu shows; the rest are in the list they open.
    private static let most = 5

    var body: some View {
        // This Mac's own server answers only while it runs.
        let off = installation.local != nil && !home.running
        let word = off ? Word(home.stateLine, .neutral) : notifier.word(installation.id)
        let answers = !off && !notifier.unanswered.contains(installation.id)
        let rows = answers ? troubles : [], moving = answers ? deploying : []
        VStack(alignment: .leading, spacing: 0) {
            MacMenuButton { open(Place(), !rows.isEmpty) } label: {
                HStack(spacing: 10) {
                    Dot(word?.tone ?? .neutral)
                    Text(word?.label ?? "Checking").type(.body, .semibold).monospacedDigit().foregroundStyle(word == nil ? .fgMuted : .fg)
                    Spacer(minLength: 8)
                    if named { Text(installation.title).type(.caption).foregroundStyle(.fgSubtle).lineLimit(1).truncationMode(.middle) }
                }
            }
            if !off, notifier.unanswered.contains(installation.id) {
                Text("\(installation.title) does not answer").type(.caption).foregroundStyle(.fgMuted).lineLimit(1).truncationMode(.middle)
                    .padding(.leading, 28).padding(.trailing, 10).padding(.bottom, 6)
            }
            ForEach(rows.prefix(Self.most)) { need in
                MacMenuButton { open(URL(string: need.action.url).flatMap(Place.init(address:)) ?? Place(), false) } label: {
                    MacStatusRow(dot: Dot(need.rank == "broken" ? .danger : .warning), title: need.title, notes: notes(need))
                }
            }
            if rows.count > Self.most {
                MacMenuButton { open(Place(), true) } label: {
                    Text("\(rows.count - Self.most) more").type(.caption).foregroundStyle(.fgMuted).padding(.leading, 18)
                }
            }
            ForEach(moving) { project in
                MacMenuButton { open(Place(project: project.id), false) } label: {
                    MacStatusRow(dot: Dot(.warning, busy: true), title: ProjectNote(project).text ?? "Deploying", notes: [project.name])
                }
            }
        }
        .padding(6)
    }

    private var troubles: [NeedsList.Need] {
        guard let list = notifier.needs[installation.id] else { return [] }
        return ["broken", "waiting"].flatMap { rank in list.rows.filter { $0.rank == rank } }
    }

    private var deploying: [ProjectSummary] {
        (notifier.projects[installation.id] ?? []).filter { $0.deploying > 0 && $0.failing == 0 }.prefix(Self.most).map { $0 }
    }

    /// Why, and where.
    private func notes(_ need: NeedsList.Need) -> [String] {
        [need.detail.map(Words.brief), need.where].compactMap { $0 }.filter { !$0.isEmpty }
    }
}

private struct MacStatusRow: View {
    let dot: Dot
    let title: String
    let notes: [String]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            dot.alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).type(.body).foregroundStyle(.fg).lineLimit(1)
                // On one line where they fit, else each on its own.
                if !notes.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        Text(notes.joined(separator: " · ")).lineLimit(1)
                        VStack(alignment: .leading, spacing: 1) { ForEach(notes, id: \.self) { Text($0).lineLimit(1) } }
                    }
                    .type(.caption).foregroundStyle(.fgMuted)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A row of the menu: a quiet ground under the pointer, as wide as the menu.
private struct MacMenuButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(hovering ? AnyShapeStyle(.surface3) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Corner.xs, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct MacMenuRow: View {
    let title: String
    let keys: String?
    let action: () -> Void

    init(_ title: String, keys: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.keys = keys
        self.action = action
    }

    var body: some View {
        MacMenuButton(action: action) {
            HStack {
                Text(title).type(.body).foregroundStyle(.fg)
                Spacer()
                if let keys { Text(keys).type(.body).foregroundStyle(.fgSubtle).accessibilityHidden(true) }
            }
        }
    }
}

/// The menu bar's icon: the mark, with a dot at its corner while something needs someone.
struct MacStatusIcon: View {
    @State private var notifier = LiveNotifier.shared

    var body: some View {
        let needed = notifier.needsSomeone
        Image(nsImage: needed ? Self.dotted : Self.mark)
            .accessibilityLabel(needed ? "Servera, something needs you" : "Servera")
    }

    @MainActor static let mark = image(dotted: false)
    @MainActor static let dotted = image(dotted: true)

    /// A template: the menu bar gives it its colour.
    @MainActor private static func image(dotted: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let renderer = ImageRenderer(content: ZStack(alignment: .topTrailing) {
            Mark().foregroundStyle(.black).frame(width: 16, height: 16).frame(width: size.width, height: size.height)
            if dotted {
                Circle().frame(width: 10, height: 10).offset(x: 1.5, y: -1.5).blendMode(.destinationOut)
                Circle().fill(.black).frame(width: 7, height: 7)
            }
        }.compositingGroup())
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage(size: size)
        image.size = size
        image.isTemplate = true
        return image
    }
}

#if DEBUG
extension MacStatusMenu {
    /// `-macMenu YES`: the menu alone in a window of its own, under its icon in both forms, for a picture.
    static func picture(_ model: AppModel) {
        let menu = VStack(alignment: .trailing, spacing: 12) {
            HStack(spacing: 16) {
                Image(nsImage: MacStatusIcon.mark)
                Image(nsImage: MacStatusIcon.dotted)
                MacStatusIcon()
            }
            .foregroundStyle(.fg)
            .padding(.trailing, 12)
            MacStatusMenu().background(.surface, in: .rect(cornerRadius: 14, style: .continuous))
        }
        .padding(20)
        .frame(width: 400, alignment: .topTrailing)
        .frame(height: 460, alignment: .top)
        .background(.bgSubtle)
        .environment(model)
        Task {
            try? await Task.sleep(for: .seconds(2))
            for window in NSApp.windows { window.orderOut(nil) }
            let window = NSWindow(contentViewController: NSHostingController(rootView: menu))
            window.styleMask = [.borderless]
            window.isReleasedWhenClosed = false
            window.orderBack(nil)
        }
    }
}
#endif
