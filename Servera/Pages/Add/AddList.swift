import SwiftUI

/// What the field leads to: one list, steered from the field, the row in view lit. It keeps its height
/// whatever is in it, and fades where it goes on below.
struct AddList: View {
    let add: AddModel
    let view: AddView
    /// Something stands beside it: the small hint is said there.
    let beside: Bool
    @Environment(\.isWide) private var wide
    @State private var more = false
    @State private var pointer = Pointer()

    /// Where the pointer was: rows that pass under one at rest are not pointed at.
    @MainActor
    private final class Pointer {
        #if os(macOS)
        private var last = NSEvent.mouseLocation
        var moved: Bool {
            let now = NSEvent.mouseLocation
            defer { last = now }
            return now != last
        }
        #else
        let moved = true
        #endif
    }

    var body: some View {
        let current = add.current(view)?.id
        let lit = !AddModel.touches || add.picked != nil || !add.isEmpty
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(view.items) { item in
                        row(item, lit: lit && item.id == current, selected: item.id == current)
                    }
                    if view.waiting { AddWaiting() }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollIndicators(view.items.count > 11 ? .automatic : .hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.immediately)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height < $0.contentSize.height - 4 } action: { more = $1 }
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(more ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 40)
                }
            }
            .onChange(of: add.follows) {
                guard let id = add.current(add.view)?.id else { return }
                // The first row's heading comes with it.
                if id == add.view.items.first?.id { scroll.scrollTo("\(id) heading", anchor: .top) } else { scroll.scrollTo(id) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(view.ask)
    }

    @ViewBuilder
    private func row(_ item: AddItem, lit: Bool, selected: Bool) -> some View {
        VStack(spacing: 0) {
            if let heading = item.heading {
                Text(heading).type(.caption).foregroundStyle(.fgSubtle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                    .frame(minHeight: item.id == view.items.first?.id ? 32 : 40, alignment: .bottom)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .id("\(item.id) heading")
        AddRow(item: item, lit: lit, busy: add.busy == item.id, problem: add.failed.flatMap { $0.id == item.id ? $0.text : nil } ?? item.problem, hint: item.hint ?? (beside || wide && view.templates != nil ? nil : item.small)) {
            add.choose(item)
        }
        .modifier(Deletes(name: item.name, delete: item.delete))
        .id(item.id)
        .accessibilityAddTraits(selected && lit ? .isSelected : [])
        .onContinuousHover { phase in if case .active = phase, pointer.moved { add.point(at: item.id) } }
        .task(id: selected && lit) {
            // What the row in view will need is read while it is looked at.
            guard selected, lit, let ahead = item.ahead else { return }
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { ahead() }
        }
    }
}

/// What the workspace made itself can be deleted where it is listed: a long press, or a right click.
private struct Deletes: ViewModifier {
    let name: String
    let delete: (() -> Void)?

    func body(content: Content) -> some View {
        if let delete {
            content
                #if os(iOS)
                .contentShape(.contextMenuPreview, .rect(cornerRadius: Corner.menu, style: .continuous))
                #endif
                .contextMenu { Button("Delete \(name)…", role: .destructive, action: delete) }
        } else { content }
    }
}

private struct AddRow: View {
    let item: AddItem
    let lit: Bool
    let busy: Bool
    let problem: String?
    let hint: String?
    let choose: () -> Void
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    private var leaves: Bool { if case .open = item.act { true } else { item.leaves } }

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                ZStack {
                    if busy { Spinner(size: 18).foregroundStyle(.fgMuted) } else if let mark = item.mark { AddMark(mark: mark) }
                }
                .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    if wide {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            name.lineLimit(1).truncationMode(.middle).layoutPriority(1)
                            if let hint { Text(hint).type(.body).foregroundStyle(.fgSubtle).lineLimit(1) }
                        }
                    } else {
                        name.lineLimit(size.isAccessibilitySize ? 4 : 2)
                        if let hint { Text(hint).type(.caption).foregroundStyle(.fgSubtle).lineLimit(size.isAccessibilitySize ? 3 : 1) }
                    }
                    if let problem {
                        Text(problem).type(wide ? .body : .caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                end.fixedSize()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, wide ? 4 : 5)
            .frame(minHeight: 44)
            .background(lit ? .surface2 : Ink(Pair(Shade(0, 0), Shade(0, 0))), in: .rect(cornerRadius: Corner.menu, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(AddPress(lit: lit))
        #if os(macOS)
        .focusable(false)
        #endif
        .accessibilityLabel([[item.verb, (item.of ?? "") + item.name].compactMap { $0 }.joined(separator: " "), hint, problem].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(leaves ? "Opens in the browser" : "")
    }

    private var name: Text {
        let before = Text([item.verb.map { "\($0) " }, item.of].compactMap { $0 }.joined()).foregroundStyle(.fgMuted)
        return Text("\(before)\(Text(item.name).foregroundStyle(.fg))").type(.lead)
    }

    @ViewBuilder
    private var end: some View {
        if leaves { Icon(.arrowUpRight, size: 16).foregroundStyle(.fgSubtle) } else {
            switch item.end {
            case .text(let text): Text(text).type(wide ? .body : .caption).foregroundStyle(.fgSubtle)
            case .code(let text): Text(text).type(.caption, mono: true).foregroundStyle(.fgSubtle)
            // The largest text needs the room for the words.
            case .logos(let choice): if !size.isAccessibilitySize { AddChoiceLogos(choice: choice) }
            case nil: EmptyView()
            }
        }
    }
}

/// A finger lights the row it presses; a pointer has lit it already.
private struct AddPress: ButtonStyle {
    let lit: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background { if configuration.isPressed, !lit { RoundedRectangle(cornerRadius: Corner.menu, style: .continuous).fill(.surface2) } }
    }
}

/// The shapes of rows, once waiting has lasted long enough to be noticed.
private struct AddWaiting: View {
    @State private var shown = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                HStack(spacing: 14) {
                    Skeleton(width: 20, height: 20, radius: 10)
                    Skeleton(width: [160, 224, 128, 192, 176][i % 5])
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
            }
        }
        .opacity(shown ? 1 : 0)
        .task {
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.press) { shown = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}
