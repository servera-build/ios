import SwiftUI

/// Add a block, or edit one (BlockDialog.tsx): what it shows, for which services, under what name;
/// with a live preview.
struct ProjBlockSheet: View {
    let initial: ProjBlock?
    let services: [ProjCanvas.Item]
    let ctx: ProjBlockContext
    let save: (JSONValue) -> Void
    @State private var kind = "cpu"
    @State private var chosen: [UUID] = []
    @State private var title = ProjObs.kind("cpu").label
    @State private var titleTouched = false
    @State private var description = ""
    @State private var showDescription = false
    @State private var query = ""
    @State private var errorsOnly = false
    @State private var status = ""
    @Environment(\.dismiss) private var dismiss

    private var perService: Bool { kind != "usage" }

    /// The block as the form has it, over the one being edited so its other fields stay.
    private var block: JSONValue {
        var b = initial?.raw ?? .object([:])
        b["id"] = .string(initial?.id ?? "preview")
        b["kind"] = .string(kind)
        b["title"] = .string(title.trimmingCharacters(in: .whitespaces).isEmpty ? ProjObs.kind(kind).label : title.trimmingCharacters(in: .whitespaces))
        b["description"] = .text(description.trimmingCharacters(in: .whitespaces))
        b["services"] = perService && !chosen.isEmpty ? .array(chosen.map { .string($0.uuidString.lowercased()) }) : .null
        b["query"] = kind == "logs" ? .text(query.trimmingCharacters(in: .whitespaces)) : .null
        b["errorsOnly"] = kind == "logs" ? .bool(errorsOnly) : .null
        b["status"] = kind == "http_logs" ? .text(status) : .null
        return b
    }

    var body: some View {
        ProjFormSheet(title: initial == nil ? "Add Block" : "Edit Block", action: initial == nil ? "Add Block" : "Save Block", run: submit) {
            kindMenu
            if perService {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Services").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                    ProjChips {
                        ProjChip(title: "All services", on: chosen.isEmpty) { chosen = [] }
                        ForEach(services) { s in
                            ProjChip(title: s.service.name, on: chosen.contains(s.id)) {
                                if let i = chosen.firstIndex(of: s.id) { chosen.remove(at: i) } else { chosen.append(s.id) }
                            }
                        }
                    }
                }
            }
            if kind == "logs" {
                ProjField(label: "Text to look for", text: $query, placeholder: "Text to look for, e.g. timeout", mono: true)
                Toggle("Errors only", isOn: Binding(get: { errorsOnly }, set: { on in
                    errorsOnly = on
                    if !titleTouched { title = on ? "Error Logs" : "Logs" }
                }))
                .font(.ui.subheadline)
                .tint(Theme.success)
            }
            if kind == "http_logs" {
                ProjSegments(label: "Status", selection: $status, options: [("", "All"), ("2xx", "2xx"), ("4xx", "4xx"), ("5xx", "5xx")])
            }
            PaneSection(ProjBlock(raw: block).title, detail: ProjBlock(raw: block).description) {
                ProjBlockBody(block: ProjBlock(raw: block), ctx: ctx, height: 180)
            }
            VStack(alignment: .leading, spacing: 8) {
                ProjField(label: "Title", text: Binding(get: { title }, set: { title = $0; titleTouched = true }))
                if showDescription {
                    ProjField(label: "Description", text: $description, placeholder: "What this block is for")
                } else {
                    Button { showDescription = true } label: { Label("Add Description", systemImage: "plus") }
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                }
            }
        }
        .onAppear {
            guard let initial else { return }
            kind = initial.kind
            chosen = initial.services
            title = initial.title
            titleTouched = true
            description = initial.description ?? ""
            showDescription = initial.description != nil
            query = initial.query
            errorsOnly = initial.errorsOnly
            status = initial.status
        }
    }

    private var kindMenu: some View {
        let info = ProjObs.kind(kind)
        let groups = ProjObs.kinds.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Shows").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            Menu {
                ForEach(groups, id: \.self) { g in
                    Section(g) {
                        ForEach(ProjObs.kinds.filter { $0.group == g }, id: \.kind) { k in
                            Button {
                                kind = k.kind
                                if !titleTouched { title = k.kind == "logs" && errorsOnly ? "Error Logs" : k.label }
                            } label: {
                                Label(k.label, systemImage: k.kind == kind ? "checkmark" : k.icon)
                                Text(k.description)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: info.icon).foregroundStyle(Theme.fgMuted).frame(width: 20)
                    Text(info.label).foregroundStyle(Theme.fg)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                .contentShape(.rect)
            }
            .accessibilityLabel("What the block shows")
            .accessibilityValue(info.label)
        }
    }

    private func submit() {
        var b = block
        b["id"] = .string(initial?.id ?? ProjObs.newID())
        save(b)
        dismiss()
    }
}
