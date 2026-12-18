import SwiftUI

/// The branch picker as the web's BranchPicker: the branch, and on a click a list to search
/// ("Find a branch"), the default branch first. Return takes the first match, Esc closes.
struct MacBranchPicker: View {
    let branches: [String]
    let defaultBranch: String?
    let selection: String
    let pick: (String) -> Void
    @State private var open = false
    @State private var query = ""
    @State private var hovered: String?
    @FocusState private var focused: Bool

    private var matches: [String] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? branches : branches.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        Button { open = true } label: {
            HStack {
                Text(selection.isEmpty ? "Choose a branch" : selection)
                    .ds(DS.Text.lead, design: .mono, leading: .none)
                    .foregroundStyle(selection.isEmpty ? DS.fgSubtle : DS.fg)
                    .lineLimit(1)
                Spacer()
                DSIcon(.chevronDown, size: 16).foregroundStyle(DS.fgMuted)
            }
            .frame(height: 40)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Branch")
        .popover(isPresented: $open, arrowEdge: .bottom) { list }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgSubtle)
                TextField("Find a branch", text: $query)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { if let first = matches.first { choose(first) } }
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .frame(height: 38)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if matches.isEmpty {
                        Text("No branch matches").font(.subheadline).foregroundStyle(Theme.fgMuted).padding(12)
                    }
                    ForEach(matches, id: \.self) { branch in
                        Button { choose(branch) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark").font(.caption.weight(.semibold))
                                    .opacity(branch == selection ? 1 : 0)
                                Text(branch).font(.subheadline.monospaced()).foregroundStyle(Theme.fg).lineLimit(1)
                                if branch == defaultBranch {
                                    Text("default").font(.caption).foregroundStyle(Theme.fgMuted)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(hovered == branch ? Theme.fg.opacity(0.06) : .clear, in: .rect(cornerRadius: 6))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .onHover { hovered = $0 ? branch : (hovered == branch ? nil : hovered) }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 300)
        }
        .frame(width: 320)
        .onAppear { query = ""; focused = true }
    }

    private func choose(_ branch: String) {
        pick(branch)
        open = false
    }
}
