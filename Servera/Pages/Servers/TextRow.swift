import SwiftUI

/// A row whose title says two things, the second in grey: a service and its project, a pull request's
/// number and its title. Else it is a `Row`.
struct TextRow<Lead: View, Trail: View>: View {
    let title: Text
    var note: String?
    var tone: Tone?
    var value: String?
    /// The figures of a list stand in one column, also where a row leads nowhere.
    var inLine = false
    /// How many the title may take.
    var lines = 1
    var action: (() -> Void)?
    @ViewBuilder var lead: Lead
    @ViewBuilder var trail: Trail
    /// Very large type has no room for a value beside its title: it stands under it.
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if let action {
            HStack(spacing: 0) {
                Button(action: action) { line.contentShape(.rect) }.buttonStyle(RowPressStyle())
                if Trail.self != EmptyView.self { trail.padding(.trailing, 20) }
            }
        } else {
            line
        }
    }

    private var line: some View {
        HStack(spacing: 16) {
            if Lead.self != EmptyView.self { lead }
            VStack(alignment: .leading, spacing: 2) {
                title.type(.body, .medium).foregroundStyle(.fg).lineLimit(size.isAccessibilitySize ? 4 : lines)
                if let value, size.isAccessibilitySize { Text(value).type(.body).foregroundStyle(.fgMuted).monospacedDigit() }
                if let note {
                    Text(note).type(.caption).foregroundStyle(tone.map { $0 == .neutral ? .fgMuted : $0.ink } ?? .fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0).layoutPriority(-1)
            if let value, !size.isAccessibilitySize { Text(value).type(.body).foregroundStyle(.fgMuted).monospacedDigit().lineLimit(1).layoutPriority(1) }
            if Trail.self == EmptyView.self {
                if action != nil { Chevron() } else if inLine { Color.clear.frame(width: 12, height: 1) }
            } else if action == nil {
                trail.padding(.vertical, -6)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: Trail.self == EmptyView.self ? .combine : .contain)
    }
}

extension TextRow where Trail == EmptyView {
    init(title: Text, note: String? = nil, tone: Tone? = nil, value: String? = nil, inLine: Bool = false, action: (() -> Void)? = nil, @ViewBuilder lead: () -> Lead) {
        self.init(title: title, note: note, tone: tone, value: value, inLine: inLine, action: action, lead: lead, trail: { EmptyView() })
    }
}

extension Text {
    /// "postgres  storefront": a name, and in grey what it belongs to.
    init(_ name: String, of: String?) {
        if let of, !of.isEmpty {
            self.init("\(Text(verbatim: name))  \(Text(verbatim: of).fontWeight(.regular).foregroundStyle(.fgMuted))")
        } else {
            self.init(verbatim: name)
        }
    }
}

extension View {
    /// A name that machines read as well: a keyboard neither corrects it nor begins it with a capital.
    func asIdentifier() -> some View {
        autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
    }

    /// Shows for a moment which row of a list is the new one, or the one that changed.
    func fresh(_ on: Bool) -> some View {
        background { Rectangle().fill(.surface2).opacity(on ? 1 : 0).animation(on ? .press : .easeOut(duration: 1), value: on) }
    }
}

/// The row that is new or has just changed, for as long as it says so.
@MainActor
@Observable
final class FreshRow {
    private(set) var id: UUID?

    func mark(_ id: UUID) {
        self.id = id
        Task {
            try? await Task.sleep(for: .seconds(2))
            if self.id == id { self.id = nil }
        }
    }
}
