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
            #if os(macOS)
            macForm
            #else
            iosForm
            #endif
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

    private func choose(_ k: String) {
        kind = k
        if !titleTouched { title = k == "logs" && errorsOnly ? "Error Logs" : ProjObs.kind(k).label }
    }

    #if os(macOS)
    /// BlockDialog.tsx: what it shows and for which services as two selects side by side, a
    /// filter for logs, the preview in a card, and the title with its description in one field.
    @ViewBuilder
    private var macForm: some View {
        let info = ProjObs.kind(kind)
        let groups = ProjObs.kinds.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let serviceLabel = chosen.isEmpty ? "All services"
            : services.filter { chosen.contains($0.id) }.map(\.service.name).joined(separator: ", ")
        HStack(spacing: 12) {
            Menu {
                ForEach(groups, id: \.self) { g in
                    Section(g) {
                        ForEach(ProjObs.kinds.filter { $0.group == g }, id: \.kind) { k in
                            Toggle(isOn: Binding(get: { kind == k.kind }, set: { if $0 { choose(k.kind) } })) {
                                Label(k.label, systemImage: k.icon)
                            }
                        }
                    }
                }
            } label: {
                macSelect(icon: info.icon, text: info.label, muted: false)
            }
            .menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain).menuIndicator(.hidden)
            // Two fifths of the row, as the dashboard's grid gives it: a menu sizes to its label
            // otherwise, and the choice's name was squeezed out.
            .frame(width: 216)
            .accessibilityLabel("What the block shows")
            .accessibilityValue(info.label)
            Menu {
                Toggle("All services", isOn: Binding(get: { chosen.isEmpty }, set: { if $0 { chosen = [] } }))
                Divider()
                ForEach(services) { s in
                    Toggle(s.service.name, isOn: Binding(get: { chosen.contains(s.id) }, set: { on in
                        if on { chosen.append(s.id) } else { chosen.removeAll { $0 == s.id } }
                    }))
                }
            } label: {
                macSelect(icon: nil, text: serviceLabel, muted: chosen.isEmpty)
            }
            .menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: .infinity)
            .disabled(!perService)
            .opacity(perService ? 1 : 0.5)
            .accessibilityLabel("Services")
            .accessibilityValue(serviceLabel)
        }
        if kind == "logs" {
            HStack(spacing: 12) {
                DSTextField("Text to look for, e.g. timeout", text: $query, mono: true)
                DSCheckbox(title: "Errors only", isOn: Binding(get: { errorsOnly }, set: { on in
                    errorsOnly = on
                    if !titleTouched { title = on ? "Error Logs" : "Logs" }
                }))
                .fixedSize()
            }
        }
        if kind == "http_logs" {
            DSSegmented(selection: $status, options: [(value: "", title: "All"), (value: "2xx", title: "2xx"), (value: "4xx", title: "4xx"), (value: "5xx", title: "5xx")])
                .fixedSize()
        }
        VStack(alignment: .leading, spacing: 12) {
            Text(ProjBlock(raw: block).title).ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
            ProjBlockBody(block: ProjBlock(raw: block), ctx: ctx, height: 200)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.bg, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("", text: Binding(get: { title }, set: { title = String($0.prefix(120)); titleTouched = true }),
                          prompt: Text(info.label).foregroundStyle(DS.fgSubtle))
                    .textFieldStyle(.plain)
                    .ds(DS.Text.lead, leading: .none)
                    .foregroundStyle(DS.fg)
                    .accessibilityLabel("Title")
                if !showDescription {
                    DSButton("Add Description", variant: .ghost, size: .sm, icon: .plus) { showDescription = true }
                        .fixedSize()
                }
            }
            .padding(.leading, 16).padding(.trailing, 8)
            .frame(height: 44)
            if showDescription {
                TextField("", text: Binding(get: { description }, set: { description = String($0.prefix(500)) }),
                          prompt: Text("What this block is for").foregroundStyle(DS.fgSubtle))
                    .textFieldStyle(.plain)
                    .ds(DS.Text.body, leading: .none)
                    .foregroundStyle(DS.fgMuted)
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .dsHairline(.top)
                    .accessibilityLabel("Description")
            }
        }
        .dsFieldChrome(focused: false, radius: DS.Radius.card)
    }

    /// A select's face: its icon, the choice, and the chevron; the field's chrome.
    private func macSelect(icon: String?, text: String, muted: Bool) -> some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon).font(.system(size: 13)).foregroundStyle(DS.fgMuted).frame(width: 16) }
            Text(text).ds(DS.Text.body, leading: .none).foregroundStyle(muted ? DS.fgMuted : DS.fg).lineLimit(1)
            Spacer(minLength: 4)
            DSIcon(.chevronDown, size: 16).foregroundStyle(DS.fgSubtle)
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .frame(height: DS.Control.field)
        .contentShape(.rect)
        .dsFieldChrome(focused: false)
    }
    #endif

    @ViewBuilder
    private var iosForm: some View {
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
