import SwiftUI

/// A value as the list shows it: behind dots, or where it leads. A reference is no secret, so it is
/// never hidden; resting on it tells what it leads to.
struct VariableValue: View {
    let store: VariableStore
    let list: VariableList
    let v: ListedVariable

    var body: some View {
        if v.isSealed {
            HStack(spacing: 6) {
                Icon(.lockKeyhole, size: 16)
                Text("Sealed").type(.caption)
            }
            .foregroundStyle(.fgMuted)
        } else if v.value.isEmpty {
            word("Empty")
        } else {
            let parts = Reference.split(v.value)
            let leads = parts.contains { $0.reference != nil }
            let resolved = list.resolved[v.key]
            let broken = store.refs.map { refs in parts.contains { $0.reference.map { refs.gap($0, in: store.own) != nil } == true } } ?? false
            if !leads {
                if store.shown { plain(v.value) } else { MaskedValue() }
            } else if store.shown, let resolved, !broken {
                // What it is now; the mark still says that it comes from elsewhere.
                HStack(alignment: .top, spacing: 6) {
                    if parts.count == 1, let r = parts[0].reference { mark(r) }
                    if resolved.isEmpty { word("Empty") } else { plain(resolved) }
                }
            } else {
                Wrap(gap: 6, line: TypedMetrics.spacing) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        if let r = part.reference { path(r) } else { Text(store.shown ? part.text : "•••").type(.caption, mono: true).foregroundStyle(.fgSubtle) }
                    }
                }
                .help(list.unreadable.contains(v.key) ? "Sealed" : broken || (resolved ?? "").isEmpty ? "" : VariableList.hushed(resolved!))
            }
        }
    }

    private func word(_ text: String) -> some View { Text(text).type(.caption).foregroundStyle(.fgSubtle) }

    private func plain(_ text: String) -> some View {
        Text(text).type(.caption, mono: true).foregroundStyle(.fgMuted).lineLimit(4).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
    }

    /// Whose variable, and which. The part that is not there is amber.
    private func path(_ r: Reference) -> some View {
        let gap = store.refs?.gap(r, in: store.own)
        let scope = Text(r.scope.isEmpty ? "" : "\(r.scope).\u{200B}").foregroundStyle(gap == .service ? .warning : .fgMuted)
        let key = Text(r.key.replacingOccurrences(of: "_", with: "_\u{200B}")).foregroundStyle(gap == nil ? .fg : .warning)
        return HStack(alignment: .top, spacing: 6) {
            mark(r)
            Text("\(scope)\(key)").type(.caption, mono: true).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func mark(_ r: Reference) -> some View {
        if let refs = store.refs {
            let service = r.isShared ? nil : r.scope.isEmpty ? refs.service(id: store.own) : refs.service(r.scope)
            if r.isShared || service != nil { ReferenceMark(service: service, size: 16).frame(height: TypedMetrics.line) }
        }
    }
}

struct MaskedValue: View {
    var body: some View { Text("••••••••").type(.caption, mono: true).tracking(1.5).lineLimit(1).foregroundStyle(.fgSubtle).accessibilityHidden(true) }
}

extension View {
    /// Not in the picture the system keeps of an app for its switcher.
    func coveredWhileAway() -> some View { modifier(CoveredWhileAway()) }
}

private struct CoveredWhileAway: ViewModifier {
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        #if os(iOS)
        content.opacity(phase == .active ? 1 : 0)
        #else
        content
        #endif
    }
}

/// What a value that leads elsewhere leads to now, or why it leads nowhere.
struct LeadsTo: View {
    let list: VariableList
    let v: ListedVariable
    let problem: VariableProblem?

    var body: some View {
        if VariableList.leads(v.value) {
            if let problem {
                Text(problem.text).type(.caption).foregroundStyle(.warning).fixedSize(horizontal: false, vertical: true)
            } else if list.unreadable.contains(v.key) {
                Text("Leads to a sealed value").type(.caption).foregroundStyle(.fgMuted)
            } else if let resolved = list.resolved[v.key] {
                if resolved.isEmpty { Text("Leads to an empty value").type(.caption).foregroundStyle(.fgMuted) } else {
                    Text(resolved).type(.caption, mono: true).lineSpacing(TypedMetrics.spacing).foregroundStyle(.fgMuted).lineLimit(6)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Pieces after each other, on a new line where they no longer fit.
struct Wrap: Layout {
    var gap: CGFloat = 6
    var line: CGFloat = 4

    private func lay(_ width: CGFloat, _ parts: Subviews) -> (places: [CGRect], size: CGSize) {
        var out: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0, first = 0
        func close() {
            // One line's pieces stand on its middle.
            for i in first..<out.count { out[i].origin.y += (row - out[i].height) / 2 }
            first = out.count
        }
        for part in parts {
            var size = part.sizeThatFits(.unspecified)
            if size.width > width { size = part.sizeThatFits(.init(width: width, height: nil)) }
            if x > 0, x + size.width > width {
                close()
                y += row + line
                x = 0
                row = 0
            }
            out.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + gap
            row = max(row, size.height)
            widest = max(widest, x - gap)
        }
        close()
        return (out, CGSize(width: min(widest, width), height: y + row))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { lay(proposal.width ?? .infinity, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (part, place) in zip(subviews, lay(bounds.width, subviews).places) {
            part.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: .init(place.size))
        }
    }
}
