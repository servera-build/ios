import SwiftUI

/// What stands on Health, two by two where there is room. While it is arranged each block has a menu
/// and is moved by hand: with a pointer held anywhere, with a finger by its head, since the rest of it
/// scrolls the page.
struct HealthBoardView: View {
    let blocks: [HealthBlock]
    let view: HealthView
    let model: HealthModel
    let board: HealthBoard
    let editing: Bool
    @State private var frames: [String: CGRect] = [:]
    @State private var held: Held?
    @State private var order: [String]?
    @State private var edited: HealthBlock?
    @State private var width: CGFloat = 0
    @Environment(Toasts.self) private var toasts: Toasts?

    /// A block on its way to another place: it follows the pointer over the others.
    private struct Held: Equatable {
        let id: String
        /// Where it was taken, and where it is now.
        let from: CGRect
        var by: CGSize
        /// The block it last made way for: it moves on only once another one is reached.
        var over: String?

        /// A whole block but for the corner its menu stands in.
        struct Around: Shape {
            func path(in rect: CGRect) -> Path {
                Path { path in
                    path.addRect(CGRect(x: rect.minX, y: rect.minY, width: max(0, rect.width - 60), height: rect.height))
                    path.addRect(CGRect(x: rect.maxX - 60, y: rect.minY + 48, width: 60, height: max(0, rect.height - 48)))
                }
            }
        }
    }

    private var shown: [HealthBlock] { order.map { ids in ids.compactMap { id in blocks.first { $0.id == id } } } ?? blocks }

    var body: some View {
        BlockGrid {
            ForEach(shown) { block in
                HealthBlockView(block: block, view: view, model: model, editing: editing) { if editing { menu(block) } }
                    .opacity(held?.id == block.id ? 0.25 : 1)
                    .overlay(alignment: .top) { if editing { hold(block) } }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { frames[block.id] = $0 }
                    .layoutValue(key: BlockGrid.Room.self, value: room(block))
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .id(block.id)
            }
        }
        .overlay(alignment: .topLeading) {
            if let held, let block = blocks.first(where: { $0.id == held.id }) {
                HealthBlockView(block: block, view: view, model: model, editing: true) { Color.clear.frame(width: 1, height: 1) }
                    .background { RoundedRectangle(cornerRadius: Corner.card, style: .continuous).fill(.pane).depth(.float, radius: Corner.card) }
                    .frame(width: held.from.width, height: held.from.height)
                    .offset(x: held.from.minX + held.by.width, y: held.from.minY + held.by.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .coordinateSpace(.named("board"))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(.panel, value: shown.map(\.id))
        .sensoryFeedback(.selection, trigger: order)
        .dialog(item: $edited) { block in
            HealthBlockForm(block: block, services: (view.project.services ?? []).map { ($0.id.uuidString.lowercased(), $0.service.name) }) { next in
                board.change(toasts) { $0.map { $0.id == next.id ? next : $0 } }
            }
        }
        .onChange(of: editing) { if !editing { held = nil; order = nil } }
    }

    /// Lines need the whole width of a tablet.
    private func room(_ block: HealthBlock) -> CGFloat { block.wide ? .infinity : own(block) }
    private func own(_ block: HealthBlock) -> CGFloat { block.kind == HealthBlock.lines || block.kind == HealthBlock.asked ? 940 : BlockGrid.two }

    private func menu(_ block: HealthBlock) -> some View {
        let at = blocks.firstIndex { $0.id == block.id } ?? 0
        return RowMenu("\(block.shownTitle): More") {
            Button("Edit…") { edited = block }
            // Nothing to choose where it has a row to itself anyway.
            if width >= own(block) { Button(block.wide ? "Half Width" : "Full Width") { board.change(toasts) { $0.map { var b = $0; if b.id == block.id { b.wide.toggle() }; return b } } } }
            Button("Move Up") { board.change(toasts) { $0.moved(block.id, to: at - 1) } }.disabled(at == 0)
            Button("Move Down") { board.change(toasts) { $0.moved(block.id, to: at + 1) } }.disabled(at == blocks.count - 1)
            Divider()
            Button("Remove", role: .destructive) { board.remove(block, toasts) }
        }
    }

    /// What a block is held by, which is never its menu.
    private func hold(_ block: HealthBlock) -> some View {
        Color.clear
            #if os(macOS)
            .contentShape(Held.Around())
            #else
            .frame(height: 48)
            .contentShape(.rect)
            .padding(.trailing, 60)
            #endif
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named("board"))
                    .onChanged { drag in
                        if held?.id != block.id {
                            guard let from = frames[block.id] else { return }
                            held = Held(id: block.id, from: from, by: drag.translation)
                            order = blocks.map(\.id)
                        }
                        held?.by = drag.translation
                        make(way: drag.location)
                    }
                    .onEnded { _ in drop() }
            )
            #if os(macOS)
            .pointerStyle(held == nil ? .grabIdle : .grabActive)
            #endif
            .accessibilityHidden(true)
    }

    private func make(way p: CGPoint) {
        guard let held, let ids = order, let over = ids.first(where: { frames[$0]?.contains(p) == true }) else { return }
        guard over != held.id else { self.held?.over = nil; return }
        guard over != held.over, let to = ids.firstIndex(of: over) else { return }
        var next = ids.filter { $0 != held.id }
        next.insert(held.id, at: min(to, next.count))
        self.held?.over = over
        order = next
    }

    private func drop() {
        guard let held else { return }
        let ids = order ?? blocks.map(\.id)
        let to = frames[held.id] ?? held.from
        withAnimation(.panel) { self.held?.by = CGSize(width: to.minX - held.from.minX, height: to.minY - held.from.minY) } completion: {
            self.held = nil
            order = nil
        }
        if ids != blocks.map(\.id) { board.change(toasts) { now in ids.compactMap { id in now.first { $0.id == id } } } }
    }
}

/// Panes side by side, two in a row where each has room, equally high.
struct BlockGrid: Layout {
    /// From how wide a page on a pane shares its row with another.
    struct Room: LayoutValueKey { static let defaultValue: CGFloat = BlockGrid.two }
    static let two: CGFloat = 700
    var spacing: CGFloat = 12

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[Int]] {
        var rows: [[Int]] = []
        for i in subviews.indices {
            if shares(i, width, subviews), let last = rows.last, last.count == 1, shares(last[0], width, subviews) { rows[rows.count - 1].append(i) } else { rows.append([i]) }
        }
        return rows
    }

    private func shares(_ i: Int, _ width: CGFloat, _ subviews: Subviews) -> Bool { width >= subviews[i][Room.self] }
    private func wide(_ i: Int, _ width: CGFloat, _ subviews: Subviews) -> CGFloat { shares(i, width, subviews) ? (width - spacing) / 2 : width }

    private func tall(_ row: [Int], _ width: CGFloat, _ subviews: Subviews) -> CGFloat {
        row.map { subviews[$0].sizeThatFits(ProposedViewSize(width: wide($0, width, subviews), height: nil)).height }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.map { $0.isFinite ? $0 : 1056 } ?? 1056
        let all = rows(width, subviews)
        return CGSize(width: width, height: all.reduce(0) { $0 + tall($1, width, subviews) } + CGFloat(max(0, all.count - 1)) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            let height = tall(row, bounds.width, subviews)
            var x = bounds.minX
            for i in row {
                let width = wide(i, bounds.width, subviews)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: height))
                x += width + spacing
            }
            y += height + spacing
        }
    }
}

/// What a block shows, for which services, and under what name.
private struct HealthBlockForm: View {
    let services: [(id: String, name: String)]
    let save: (HealthBlock) -> Void
    @State private var block: HealthBlock
    @State private var name: String
    @Environment(\.dismiss) private var dismiss
    private let title: String

    init(block: HealthBlock, services: [(id: String, name: String)], save: @escaping (HealthBlock) -> Void) {
        self.services = services
        self.save = save
        title = "Edit \(HealthBlock.inMenu(block.usual))"
        var block = block
        // One that is gone from the project is no longer chosen.
        block.services = block.services.map { $0.lowercased() }.filter { id in services.contains { $0.id == id } }
        _block = State(initialValue: block)
        _name = State(initialValue: block.isNamed ? block.title : "")
    }

    var body: some View {
        DialogFrame(title) {
            VStack(alignment: .leading, spacing: 20) {
                FormField("Name") { Field("Name", text: $name.limited(120), prompt: block.usual, submit: finish) }
                FormField("Shows") {
                    PickerButton("Shows", selection: $block.kind, options: HealthBlock.kinds.map { ($0, HealthBlock.inMenu(HealthBlock.name($0))) }, asField: true)
                }
                if block.kind != HealthBlock.usage, services.count > 1 { FormField("Services") { chosen } }
                if block.kind == HealthBlock.lines {
                    FormField("Search") { Field("Search", text: $block.query.limited(200), prompt: "timeout", mono: true, submit: finish) }
                    end("Errors only") { Toggle("Errors only", isOn: $block.errorsOnly).toggleStyle(.design).labelsHidden() }
                }
                if block.kind == HealthBlock.asked {
                    end("Status") { Segmented("Status", selection: $block.status, options: [("", "All"), ("2xx", "2xx"), ("4xx", "4xx"), ("5xx", "5xx")]) }
                }
                FormField("Description") { Field("Description", text: $block.description.limited(500), prompt: "Optional", submit: finish) }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            Button("Save", action: finish).buttonStyle(.pill(.primary)).dialogButton().keyboardShortcut(.defaultAction)
        }
    }

    private func end(_ label: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 16) {
            Text(label).type(.body, .medium).foregroundStyle(.fg).frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
    }

    private var chosen: some View {
        Menu {
            Toggle("All", isOn: Binding { block.services.isEmpty } set: { _ in block.services = [] })
            Divider()
            ForEach(services, id: \.id) { service in
                Toggle(service.name, isOn: Binding { block.services.contains(service.id) } set: { on in
                    block.services = on ? block.services + [service.id] : block.services.filter { $0 != service.id }
                })
            }
        } label: {
            HStack(spacing: 6) {
                Text(block.services.isEmpty ? "All" : services.filter { block.services.contains($0.id) }.map(\.name).joined(separator: ", ")).type(.body).foregroundStyle(.fg).lineLimit(1)
                Spacer(minLength: 0)
                Icon(.chevronDown, size: 14).foregroundStyle(.fgSubtle)
            }
            .padding(.horizontal, 14)
            .frame(height: Size.field)
            .contentShape(.rect)
            .background { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(.field) }
        }
        #if os(iOS)
        .menuActionDismissBehavior(.disabled)
        #endif
        .menuIndicator(.hidden)
        .menuStyle(.button).toggleStyle(.automatic)
        .buttonStyle(.plain)
        .accessibilityLabel("Services")
    }

    private func finish() {
        var next = block
        let lines = next.kind == HealthBlock.lines
        if !lines { next.query = ""; next.errorsOnly = false }
        if next.kind != HealthBlock.asked { next.status = "" }
        if next.kind == HealthBlock.usage { next.services = [] }
        next.query = next.query.trimmingCharacters(in: .whitespaces)
        next.description = next.description.trimmingCharacters(in: .whitespaces)
        let name = name.trimmingCharacters(in: .whitespaces)
        next.title = name.isEmpty ? next.usual : name
        save(next)
        dismiss()
    }
}

private extension Binding where Value == String {
    /// No longer than the server keeps.
    @MainActor func limited(_ most: Int) -> Binding<String> { Binding { wrappedValue } set: { wrappedValue = String($0.prefix(most)) } }
}
