import SwiftUI
import UniformTypeIdentifiers

/// What a folder becomes, and Deploy. It shows a field for each value that only a person knows; when
/// there is none, there is only the button.
struct FolderDialog: View {
    let work: FolderWork
    /// The plan that is to be something new, although it is there already.
    @State private var again: UUID?

    var body: some View {
        switch work.stage {
        case .working(let says, let done):
            DialogFrame(work.name, text: says) { FolderProgress(done: done).accessibilityLabel(says) }
        case .failed(let problem, let packed):
            FolderStopped(work: work, problem: problem, again: packed != nil)
        case .planned(let planned, let packed):
            if planned.plan.kind == "unclear" { FolderStopped(work: work, problem: planned.plan.problem ?? "", again: false) } else {
                let update = planned.update != nil && again != planned.id
                FolderReview(work: work, folder: packed, asks: FolderQuestions(planned, env: packed.env, update: update),
                             instead: planned.update == nil ? nil : { withAnimation(.panel) { again = update ? planned.id : nil } })
                    .id("\(planned.id)\(update)")
            }
        }
    }
}

/// How far it is.
private struct FolderProgress: View {
    let done: Double

    var body: some View {
        GeometryReader { geo in Capsule().fill(.accent).frame(width: geo.size.width * max(0.02, min(1, done))) }
            .frame(height: 6)
            .background(.surface2, in: .capsule)
            .padding(.vertical, 6)
            .accessibilityElement()
            .accessibilityValue("\(Int((done * 100).rounded()))%")
    }
}

/// Nothing came of it: why, and what helps.
private struct FolderStopped: View {
    let work: FolderWork
    let problem: String
    let again: Bool
    @State private var choosing = false

    var body: some View {
        DialogFrame(work.name) {
            Text(problem).type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } footer: {
            if again { Button("Try Again") { work.again() }.modifier(MainDialogButton()) } else { Button("Choose Another Folder…") { choosing = true }.dialogButton() }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: UTType.folders) { if case .success(let url) = $0 { work.open([url], for: work.place) } }
    }
}

private struct FolderReview: View {
    let work: FolderWork
    let folder: PackedFolder
    let asks: FolderQuestions
    /// Something new in place of a new version, or the other way round.
    let instead: (() -> Void)?
    @State private var values: [String: String]
    @State private var start: [String: String] = [:]
    @State private var databases: [String: FolderQuestions.Where.Kind] = [:]
    @State private var pressed = false
    @State private var deploying = false
    /// The field that is to take the keyboard, and how often one was asked to.
    @State private var next: (id: String, count: Int) = ("", 0)
    @State private var returns = 0

    init(work: FolderWork, folder: PackedFolder, asks: FolderQuestions, instead: (() -> Void)?) {
        (self.work, self.folder, self.asks, self.instead) = (work, folder, asks, instead)
        _values = State(initialValue: Dictionary(asks.own.map { ($0.name, asks.value($0) ?? "") }) { $1 })
    }

    private var plan: FolderPlan { asks.planned.plan }
    private var missing: Int { asks.needed.filter { (values[$0.name] ?? "").isBlank }.count }
    private var chosen: [FolderQuestions.Choice] { asks.update ? [] : asks.databases.filter { $0.among.count > 1 } }

    private var says: String {
        guard asks.update, let there = asks.planned.update else { return plan.summary }
        // On the projects page the project is what is recognised; on its map, the app.
        let what = work.place.project == nil ? there.project : there.services.keys.sorted().joined(separator: " and ")
        return "A new version of \(what)\(there.environment == "production" ? "" : " in \(there.environment)")\(there.address.map { ", \($0)" } ?? "")"
    }

    private var notes: [String] {
        plan.notes + (!asks.planned.address && plan.apps.contains(where: \.answers) ? ["It gets an address when this Servera has a domain."] : [])
    }

    private var more: String? {
        let own = asks.own.count, optional = asks.optional.count
        if own > 0 { return "\(Format.plural(own, "value")) from your .env\(optional > 0 ? ", \(optional) optional" : "")" }
        return optional > 0 ? Format.plural(optional, "optional value") : nil
    }

    var body: some View {
        let secrets = asks.secrets(folder.left)
        let empty = notes.isEmpty && asks.starts.isEmpty && asks.needed.isEmpty && chosen.isEmpty && more == nil && secrets.isEmpty
        DialogFrame(work.name, text: says) {
            if !empty {
                #if os(macOS)
                // A field's edge is drawn around it, where the scrolling part would cut it.
                DialogScroll { questions(secrets).padding(.vertical, 2) }.padding(.vertical, -2)
                #else
                questions(secrets)
                #endif
            }
        } footer: {
            if let instead {
                InsteadButton(title: asks.update ? work.place.project == nil ? "Make a New Project" : "Add It as Another App" : "Make It a New Version", action: instead)
                    .disabled(deploying)
            }
            WorkButton(deploying ? "Deploy" : FolderQuestions.deploys(missing: missing, of: asks.needed.count), missing == 0 ? .primary : .secondary, action: deploy)
                // Return puts something new online, but does not replace what is there: that is read first.
                .keyboardShortcut(asks.update || missing > 0 ? nil : .defaultAction)
                .environment(\.returns, returns)
        }
        .onAppear { focusFirst() }
    }

    private func questions(_ secrets: [String]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(notes, id: \.self) { note in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Icon(.circleAlert, size: 16).foregroundStyle(.warning).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }.accessibilityHidden(true)
                            Text(note).type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            ForEach(asks.starts, id: \.name) { app in
                let wrong = pressed && (start[app.name] ?? "").isBlank, label = asks.starts.count > 1 ? "Start command of \(app.name)" : "Start command"
                FormField(label, hint: "Nothing in the folder says how it starts", error: wrong ? "Type the command that starts it" : nil) {
                    CodeLine(label: label, text: Binding { start[app.name] ?? "" } set: { start[app.name] = $0 }, lang: .shell, wrong: wrong, onSubmit: enter) { pasted in
                        guard pasted.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline) else { return false }
                        start[app.name] = FolderQuestions.oneLine(pasted)
                        return true
                    }
                        .environment(\.asked, asked("start:\(app.name)"))
                }
            }
            ForEach(asks.needed, id: \.name) { value($0) }
            ForEach(chosen) { database in
                FormField(database.name) {
                    PickerButton(database.name, selection: Binding { databases[database.id] ?? database.among[0].kind } set: { databases[database.id] = $0 },
                                 options: database.among.map { at in (at.kind, { if case .service = at.kind { true } else { false } }() ? "\(at.name) of this project" : at.name) }, asField: true)
                }
            }
            if more != nil || !secrets.isEmpty {
                VStack(spacing: 0) {
                    if let more {
                        FoldRow(title: more) { VStack(alignment: .leading, spacing: 20) { ForEach(asks.own + asks.optional, id: \.name) { value($0) } }.padding(.top, 2) }
                    }
                    if more != nil, !secrets.isEmpty { Hairline().padding(.horizontal, 20) }
                    if !secrets.isEmpty {
                        // An archive was sent as it is, and the server left them out.
                        FoldRow(title: "\(Format.plural(secrets.count, "file")) with secrets \(folder.files > 0 ? "stayed on \(Self.device)" : "left out")") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(secrets, id: \.self) { Text($0).type(.caption, mono: true).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true) }
                            }
                        }
                    }
                }
                .padding(.horizontal, -20)
                .padding(.vertical, -8)
            }
        }
    }

    #if os(macOS)
    private static let device = "your computer"
    #else
    private static let device = "this device"
    #endif

    private func value(_ v: FolderPlan.Variable) -> some View {
        let among = plan.apps.count
        return FolderValue(variable: v, apps: among > 1 && v.apps.count < among ? v.apps.joined(separator: ", ") : nil, text: Binding { values[v.name] ?? "" } set: { values[v.name] = $0 },
                           asked: asked(v.name), paste: { paste($0, into: v.name) }, enter: enter)
    }

    private func paste(_ text: String, into name: String) {
        guard let given = FolderQuestions.pasted(text, into: name, known: (asks.needed + asks.own + asks.optional).map(\.name)) else { return }
        withAnimation(.panel) { values.merge(given) { $1 } }
        // The line that was pasted into may be gone, and what came is whole.
        if let next = fields.first(where: \.empty) { focus(next.id) }
    }

    // MARK: Keys

    private func asked(_ id: String) -> Int { next.id == id ? next.count : 0 }
    private func focus(_ id: String) { next = (id, next.count + 1) }

    /// The fields that have to be answered, in their order, and whether they are.
    private var fields: [(id: String, empty: Bool)] {
        asks.starts.map { ("start:\($0.name)", (start[$0.name] ?? "").isBlank) } + asks.needed.map { ($0.name, (values[$0.name] ?? "").isBlank) }
    }

    /// On a phone the keyboard would cover what is to be read.
    private func focusFirst() {
        #if os(macOS)
        if let first = fields.first { focus(first.id) }
        #endif
    }

    /// Return goes to the next empty field; only the button goes on without one.
    private func enter() {
        if let next = fields.first(where: \.empty) { focus(next.id) } else { returns += 1 }
    }

    private func deploy() async throws {
        withAnimation(.panel) { pressed = true }
        if let still = asks.starts.first(where: { (start[$0.name] ?? "").isBlank }) { return focus("start:\(still.name)") }
        deploying = true
        defer { deploying = false }
        try await work.deploy(asks.answers(values: values, start: start, databases: databases))
    }
}

/// Turns the question round; nothing is sent, so there is nothing to wait for.
private struct InsteadButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.fillsActions) private var fills

    var body: some View {
        Button(title, action: action).buttonStyle(.pill(.ghost, fills ? .tall : .regular, fill: fills)).modifier(AsideButton())
    }
}

/// One value. A private key has many lines and gets the room for them.
private struct FolderValue: View {
    let variable: FolderPlan.Variable
    /// The apps that read it, where not all do.
    let apps: String?
    @Binding var text: String
    let asked: Int
    let paste: (String) -> Void
    let enter: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                // A long name breaks after an underscore.
                Text(variable.name.replacingOccurrences(of: "_", with: "_\u{200B}")).type(.caption, .medium, mono: true).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let apps { Text(apps).type(.caption).foregroundStyle(.fgSubtle).multilineTextAlignment(.trailing) }
            }
            .accessibilityHidden(true)
            if text.contains(where: \.isNewline) {
                TextArea(variable.name, text: $text, mono: true, lines: 5...5, lang: .value)
            } else if variable.secret == true {
                FolderLine(label: variable.name, text: $text, prompt: variable.value ?? "", asked: asked, paste: paste, enter: enter)
            } else {
                CodeLine(label: variable.name, text: $text, lang: .value, prompt: variable.value ?? "", onSubmit: enter) { pasted in
                    guard pasted.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline) else { return false }
                    paste(pasted)
                    return true
                }
                .environment(\.asked, asked)
            }
            if let hint = variable.hint { Text(Self.linked(FolderQuestions.hint(hint))).type(.caption).foregroundStyle(.fgSubtle).tint(Ink.fg.color(on: .over)).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// An address in what the folder says opens.
    private static func linked(_ hint: String) -> AttributedString {
        guard let match = hint.firstMatch(of: /https:\/\/[^\s)>\]"']+[^\s)>\]"'.,;:]/), let url = URL(string: String(match.output)) else { return AttributedString(hint) }
        var link = AttributedString(match.output.dropFirst(8))
        link.link = url
        link.underlineStyle = .single
        return AttributedString(hint[..<match.range.lowerBound]) + link + AttributedString(hint[match.range.upperBound...])
    }
}

/// The field of a secret.
private struct FolderLine: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var asked = 0
    let paste: (String) -> Void
    let enter: () -> Void
    @State private var focused = false

    var body: some View {
        PasteLine(label: label, text: $text, prompt: prompt, secure: true, asked: asked, focus: { focused = $0 }, paste: paste, enter: enter)
            .padding(.horizontal, 14)
            .frame(minHeight: Size.field)
            .modifier(FieldGround(focused: focused))
    }
}
