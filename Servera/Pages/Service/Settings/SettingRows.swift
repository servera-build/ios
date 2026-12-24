import SwiftUI

// The rows of a service's settings. A field saves when it is left, a switch or a choice at once; what
// is saved and not deployed yet has a blue dot; what could not be saved says why under its control.

extension EnvironmentValues {
    /// How wide the column is that the controls of a pane stand in.
    @Entry var settingColumn: CGFloat = 320
}

/// The row an address or Search leads to: it comes into view and is lit for a moment.
private struct RowAnchor: ViewModifier {
    let row: String
    @Environment(ServiceSettings.self) private var settings
    @State private var lit = false

    func body(content: Content) -> some View {
        let asked = settings.target == row
        content
            .background { Rectangle().fill(.surface2).opacity(lit ? 1 : 0) }
            .id(row)
            .task(id: asked) {
                guard asked else { return }
                // What unfolds with it, or comes from the server beside it, takes its place first.
                try? await Task.sleep(for: .milliseconds(250))
                withAnimation(.panel) { settings.scroll(row, .center); lit = true }
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.panel) { lit = false }
                settings.shown()
            }
    }
}

extension View {
    /// The name an address has for this row (?target=).
    func anchored(_ row: String) -> some View { modifier(RowAnchor(row: row)) }
}

/// One setting: its name, and at its end its control, its value or its way on. With `stacks` the
/// control is a field: in a column of its own, on a phone under the name.
struct SettingRow<Lead: View, Control: View>: View {
    let title: String
    /// What the name means, for whoever points at it.
    var hint: String?
    /// It is saved and not deployed yet, and what runs instead.
    var waiting: String?
    var problem: String?
    var note: String?
    /// The note is something a machine reads.
    var monoNote = false
    var tone: Tone?
    var value: String?
    var mono: Bool
    var stacks: Bool
    /// What it holds can take several lines: its name stands beside the first.
    var tall: Bool
    /// Its name is something a machine reads, as a path.
    var monoTitle: Bool
    var action: (() -> Void)?
    let lead: Lead
    let control: Control
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.settingColumn) private var column

    init(_ title: String, hint: String? = nil, waiting: String? = nil, problem: String? = nil, note: String? = nil, tone: Tone? = nil,
         value: String? = nil, mono: Bool = false, stacks: Bool = false, tall: Bool = false, monoTitle: Bool = false, action: (() -> Void)? = nil,
         @ViewBuilder lead: () -> Lead, @ViewBuilder control: () -> Control) {
        self.title = title
        self.hint = hint
        self.waiting = waiting
        self.problem = problem
        self.note = note
        self.tone = tone
        self.value = value
        self.mono = mono
        self.stacks = stacks
        self.tall = tall
        self.monoTitle = monoTitle
        self.action = action
        self.lead = lead()
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let action {
                Button(action: action) { line.contentShape(.rect) }.buttonStyle(RowPressStyle())
            } else if stacks, !wide {
                VStack(alignment: .leading, spacing: 8) {
                    name
                    control
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 14)
            } else {
                line
            }
            if let problem {
                Text(problem).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: stacks && wide ? column : .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, wide ? 0 : -4)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.opacity)
            }
        }
        .animation(.surface, value: problem)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title).type(monoTitle ? .caption : .body, .medium, mono: monoTitle).foregroundStyle(.fg)
                    .lineLimit(type.isAccessibilitySize ? nil : stacks ? 1 : 2)
                    .fixedSize(horizontal: stacks && wide, vertical: true)
                    .help(hint ?? "")
                if let waiting { Dot(.change, label: waiting).help(waiting).transition(.scale.combined(with: .opacity)) }
            }
            .animation(.surface, value: waiting)
            if let note { Text(note).type(.caption, mono: monoNote).foregroundStyle(tone?.ink ?? .fgMuted).fixedSize(horizontal: false, vertical: true) }
        }
        .multilineTextAlignment(.leading)
        .layoutPriority(stacks ? 1 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityHint(hint ?? "")
    }

    private var line: some View {
        HStack(alignment: tall ? .top : .center, spacing: 16) {
            if Lead.self != EmptyView.self { lead }
            if type.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    name
                    if let value { shown(value).multilineTextAlignment(.leading) }
                }
                Spacer(minLength: 0)
            } else {
                name.frame(minHeight: tall ? Size.field : nil)
                Spacer(minLength: 0)
                if let value { shown(value).lineLimit(1).truncationMode(.middle) }
            }
            if stacks { control.frame(width: column) } else { control }
            if action != nil { Chevron() }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, stacks ? 6 : 10)
        .frame(minHeight: Size.row)
    }

    private func shown(_ value: String) -> some View {
        Text(value).type(mono ? .caption : .body, mono: mono).foregroundStyle(.fgMuted).monospacedDigit().textSelection(.disabled)
    }
}

extension SettingRow where Lead == EmptyView {
    init(_ title: String, hint: String? = nil, waiting: String? = nil, problem: String? = nil, note: String? = nil, tone: Tone? = nil,
         value: String? = nil, mono: Bool = false, stacks: Bool = false, tall: Bool = false, action: (() -> Void)? = nil, @ViewBuilder control: () -> Control) {
        self.init(title, hint: hint, waiting: waiting, problem: problem, note: note, tone: tone, value: value, mono: mono, stacks: stacks, tall: tall,
                  action: action, lead: { EmptyView() }, control: control)
    }
}

extension SettingRow where Lead == EmptyView, Control == EmptyView {
    init(_ title: String, hint: String? = nil, waiting: String? = nil, problem: String? = nil, note: String? = nil, monoNote: Bool = false, tone: Tone? = nil,
         value: String? = nil, mono: Bool = false, action: (() -> Void)? = nil) {
        self.init(title, hint: hint, waiting: waiting, problem: problem, note: note, tone: tone, value: value, mono: mono,
                  action: action, lead: { EmptyView() }, control: { EmptyView() })
        self.monoNote = monoNote
    }
}

/// An address to take somewhere else, whole: on a phone it stands under its name.
struct AddressRow: View {
    let title: String
    var hint: String?
    var note: String?
    let address: String
    @Environment(\.isWide) private var wide

    var body: some View {
        if wide {
            SettingRow(title, hint: hint, note: note, value: address, mono: true) { copy }
        } else {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).type(.body, .medium).foregroundStyle(.fg)
                    HostName(address).type(.caption, mono: true).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                    if let note { Text(note).type(.caption).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
                copy
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .padding(.vertical, 10)
        }
    }

    private var copy: some View { CopyButton(address, label: "Copy \(address)").padding(.trailing, wide ? -8 : 0) }
}

// MARK: - Typed

/// A setting that is typed. It saves when the field is left or Return is pressed, and says so with a
/// check; Esc puts back what was saved. What cannot be saved stays in the field with the reason.
struct SettingField: View {
    let title: String
    var hint: String?
    var waiting: String?
    let value: String
    /// Stands for an empty field, and can be typed for one too: "Automatic", "No limit".
    var prompt = ""
    /// What can be typed, in the empty field in place of that word.
    var example: String?
    var check: SettingCheck.Check?
    /// What the number is in, inside the field at its end.
    var unit: String?
    /// What is typed into a shell or read by a machine.
    var mono = false
    /// A command or an address: it wraps, and the field grows with it.
    var long = false
    /// A text of several lines: Return begins one, and it saves when it is left or with ⌘ or Control and Return.
    var lines = false
    /// The language it is coloured in. Where nothing else is said a command is one of a shell, and several lines are only text.
    var lang: Syntax.Lang?
    /// − and + at its end.
    var steps: ClosedRange<Int>?
    /// What it can be filled with from a menu at its end, and a line under them.
    var offers: [String] = []
    var offersNote: String?
    /// Shown, but not this person's to change.
    var locked = false
    var keys = Keys.code
    var mark: AnyView?
    /// What else can be done with what it holds, behind ⋯.
    var menu: AnyView?
    let save: (String) async throws -> Void

    enum Keys { case code, name, number }

    @Environment(ServiceSettings.self) private var settings
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @State private var draft: String?
    @State private var problem: String?
    @State private var saving: String?
    @State private var saved = false
    @State private var pause: Task<Void, Never>?
    /// Outlives the row: what fails once it is gone is said in a toast.
    @State private var presence = Presence()
    @FocusState private var typing: Bool
    /// The same of a coloured field, which is not SwiftUI's own.
    @State private var coding = false

    private var focused: Bool { typing || coding }
    private var code: Syntax.Lang? { lang ?? (lines ? .text : mono && long ? .shell : nil) }

    private func leave() {
        typing = false
        coding = false
    }

    private final class Presence { var here = true }

    var body: some View {
        if !settings.canEdit || locked {
            shown
        } else {
            SettingRow(title, hint: hint, waiting: waiting, problem: problem, stacks: true, tall: long || lines) { field }
                .onChange(of: focused) { _, now in if !now { commit() } }
                .onAppear { presence.here = true }
                .onDisappear {
                    presence.here = false
                    commit()
                }
        }
    }

    /// Only to be read: a long one is there whole, on a phone under its name.
    private var shown: some View {
        let long = value.count > 18 || value.contains("\n"), said = value.isEmpty ? prompt : value
        // "30 s", also where nobody set it; "No limit" is no number.
        let text = unit.map { value.isEmpty && Int(prompt) == nil ? said : "\(said) \($0)" } ?? said
        return SettingRow(title, hint: hint, waiting: waiting, stacks: long, tall: long) {
            HStack(spacing: 8) {
                if let mark { mark }
                if lines, long {
                    LinesToRead(text: text, lang: code ?? .text)
                } else {
                    CodeText(text, value.isEmpty ? .text : code ?? .text).type(mono && !value.isEmpty ? .caption : .body, mono: mono && !value.isEmpty).foregroundStyle(.fgMuted).monospacedDigit()
                        .multilineTextAlignment(wide ? .trailing : .leading).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minHeight: wide && long ? Size.field : nil)
            .frame(maxWidth: long ? .infinity : nil, alignment: wide ? .trailing : .leading)
        }
    }

    private var text: Binding<String> {
        Binding(get: { draft ?? value }, set: { typed in
            let before = draft ?? value
            // Return leaves a field that grows too; a command of several lines is pasted.
            if long, typed.count == before.count + 1, typed.contains("\n"), typed.replacing("\n", with: "") == before.replacing("\n", with: "") {
                leave()
                return
            }
            take(typed)
        })
    }

    private func take(_ typed: String) {
        guard typed != draft ?? value else { return }
        draft = typed
        problem = nil
    }

    private var field: some View {
        // A phone keeps the letters a field began with until it is left.
        let machine = mono && (focused || !text.wrappedValue.isEmpty)
        return HStack(alignment: .center, spacing: 0) {
            if let mark { mark.padding(.trailing, 10) }
            if let code {
                CodeInput(label: title, text: Binding(get: { draft ?? value }, set: take), lang: code, prompt: example ?? prompt, lines: 1...18, breaks: lines, ascii: long, focused: $coding,
                          onSubmit: { leave(); commit() }, onEscape: putBack, onTab: commit)
                    .padding(.vertical, 9)
            } else {
                TextField(title, text: text, prompt: Text(example ?? prompt).font(.step(.body)).foregroundStyle(.fgSubtle), axis: long ? .vertical : .horizontal)
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .lineLimit(long ? 1...18 : 1...1)
                    // An empty field is as high as the word that stands for it.
                    .type(machine ? .caption : .body, mono: machine)
                    .foregroundStyle(.fg)
                    .focused($typing)
                    .onSubmit { leave(); commit() }
                    // Tab in a pane's only field comes back to it: it was never left.
                    .onKeyPress(.tab) { commit(); return .ignored }
                    .modifier(Typing(keys: keys))
                    .padding(.vertical, long ? 9 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    #if os(macOS)
                    .onExitCommand(perform: putBack)
                    #endif
            }
            end
        }
        .padding(.leading, 14)
        .padding(.trailing, steps != nil || !offers.isEmpty || menu != nil ? 4 : 14)
        .frame(minHeight: Size.field)
        // Beside a text that wraps it would take some of the width: the lines would break anew, and the page jump.
        .overlay(alignment: .topTrailing) {
            if code != nil, saving != nil || saved {
                let ground = Rectangle().fill(focused ? .bg : .field)
                progress.frame(height: Size.field - 6)
                    .padding(.leading, 20)
                    .background { ground.mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.5)], startPoint: .leading, endPoint: .trailing)) }
                    .padding(.vertical, 3)
                    .padding(.trailing, 8)
                    .transition(.opacity)
            }
        }
        .contentShape(.rect)
        .onTapGesture { if code == nil { typing = true } else { coding = true } }
        .modifier(FieldGround(focused: focused, wrong: problem != nil))
    }

    /// That it is being saved, or was.
    @ViewBuilder
    private var progress: some View {
        if saving != nil {
            Spinner(size: 14).foregroundStyle(.fgMuted).padding(.horizontal, 6).accessibilityLabel("Saving")
        } else {
            DrawnCheck(size: 16).foregroundStyle(.success).padding(.horizontal, 6).accessibilityElement().accessibilityLabel("Saved")
        }
    }

    @ViewBuilder
    private var end: some View {
        if code == nil, saving != nil || saved { progress } else if let unit {
            Text(unit).type(.body).foregroundStyle(.fgSubtle).padding(.leading, 8)
        }
        if let steps {
            let now = Int(text.wrappedValue) ?? Int(prompt) ?? steps.lowerBound
            step(.minus, "Fewer \(title.lowercased())", by: -1).disabled(now <= steps.lowerBound)
            step(.plus, "More \(title.lowercased())", by: 1).disabled(now >= steps.upperBound)
        }
        if !offers.isEmpty { choices }
        if let menu {
            Menu { menu } label: { FieldEnd(icon: .ellipsis) }
                .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(QuietRound()).fixedSize()
                .accessibilityLabel("More about the \(title.lowercased())")
        }
    }

    /// Those that contain what is being typed, or all of them.
    private var choices: some View {
        let typed = (draft ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        let hits = typed.isEmpty ? offers : offers.filter { $0.lowercased().contains(typed) }
        return Menu {
            Section(offersNote ?? "") {
                ForEach((hits.isEmpty ? offers : hits).prefix(80), id: \.self) { offer in
                    Toggle(offer, isOn: chosen(offer == value) {
                        draft = offer
                        commit()
                    })
                }
            }
        } label: { FieldEnd(icon: .chevronDown) }
            .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(QuietRound()).fixedSize()
            .accessibilityLabel("\(title): choices")
    }

    private func step(_ icon: Icons, _ label: String, by amount: Int) -> some View {
        Button { move(amount) } label: { FieldEnd(icon: icon) }.buttonStyle(QuietRound()).accessibilityLabel(label)
    }

    /// Someone who steps to 4 passes 2 and 3: it is saved once they stop.
    private func move(_ by: Int) {
        guard let steps else { return }
        let now = Int(text.wrappedValue) ?? Int(prompt) ?? steps.lowerBound
        draft = String(min(steps.upperBound, max(steps.lowerBound, now + by)))
        problem = nil
        pause?.cancel()
        pause = Task {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { commit() }
        }
    }

    private func putBack() {
        draft = nil
        problem = nil
        leave()
    }

    private func commit() {
        pause?.cancel()
        guard let typed = draft else { return }
        var next = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Automatic", where the field says "Automatic, 3000".
        if [prompt, prompt.replacing(/, .*/, with: "")].contains(where: { $0.lowercased() == next.lowercased() }) { next = "" }
        guard next != saving else { return }
        guard next != value else { return putBackQuietly() }
        problem = check?(next)
        if let problem {
            // Deploy can take the page away right under it.
            if !presence.here { toasts.fail("\(title) was not saved. \(problem)") }
            return
        }
        saving = next
        Task {
            do {
                try await save(next)
                // Unless something else was typed in the meantime.
                if draft == typed { draft = nil }
                saving = nil
                withAnimation(.surface) { saved = true }
                try? await Task.sleep(for: .seconds(1.8))
                withAnimation(.surface) { saved = false }
            } catch {
                saving = nil
                if presence.here { problem = error.said } else { toasts.fail("\(settings.name): \(error.localizedDescription)") }
            }
        }
    }

    private func putBackQuietly() {
        draft = nil
        problem = nil
    }
}

/// Several lines only to be read: whole, and from a height on they move.
private struct LinesToRead: View {
    let text: String
    let lang: Syntax.Lang
    @State private var height: CGFloat = 20

    var body: some View {
        ScrollView {
            CodeText(text, lang).type(.caption, mono: true).foregroundStyle(.fgMuted)
                .multilineTextAlignment(.leading).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, 380))
    }
}

/// A mark that can be pressed at the end of a field.
struct FieldEnd: View {
    let icon: Icons

    var body: some View {
        Icon(icon, size: 16).foregroundStyle(.fgMuted)
            #if os(macOS)
            .frame(width: 32, height: 32)
            #else
            .frame(width: 42, height: 42)
            #endif
            .contentShape(.rect)
    }
}

/// How a phone's keyboard takes what is typed.
struct Typing: ViewModifier {
    let keys: SettingField.Keys

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .autocorrectionDisabled(keys != .name)
            .textInputAutocapitalization(keys == .name ? .sentences : .never)
            // This keyboard leaves two hyphens and straight quotes as they are typed: a command needs them.
            .keyboardType(keys == .number ? .numbersAndPunctuation : keys == .name ? .default : .asciiCapable)
            .submitLabel(.done)
        #else
        content.autocorrectionDisabled()
        #endif
    }
}

/// A setting that is text, by its path.
struct TextSetting: View {
    let path: String
    var hint: String?
    var prompt = ""
    var example: String?
    var check: SettingCheck.Check?
    var mono = false
    var long = false
    var lines = false
    /// The language it is coloured in; without one, what its path is read as in a list of changes.
    var lang: Syntax.Lang?
    var offers: [String] = []
    var offersNote: String?
    var locked = false
    var mark: AnyView?
    var menu: AnyView?
    /// What is meant by what was typed: an image's name, of its page's address.
    var read: (String) -> String
    @Environment(ServiceSettings.self) private var settings

    init(_ path: String, hint: String? = nil, prompt: String = "", example: String? = nil, check: SettingCheck.Check? = nil, mono: Bool = false, long: Bool = false, lines: Bool = false, lang: Syntax.Lang? = nil,
         offers: [String] = [], offersNote: String? = nil, locked: Bool = false, mark: AnyView? = nil, menu: AnyView? = nil, read: @escaping (String) -> String = { $0 }) {
        self.path = path
        self.hint = hint
        self.prompt = prompt
        self.example = example
        self.check = check
        self.mono = mono
        self.long = long
        self.lines = lines
        self.lang = lang
        self.offers = offers
        self.offersNote = offersNote
        self.locked = locked
        self.mark = mark
        self.menu = menu
        self.read = read
    }

    var body: some View {
        SettingField(title: SettingRules.labels[path] ?? path, hint: hint, waiting: settings.waiting(path), value: settings[path].string ?? "",
                     prompt: prompt, example: example, check: check, mono: mono, long: long, lines: lines, lang: lang ?? ChangeWords.lang(path), offers: offers, offersNote: offersNote, locked: locked, mark: mark, menu: menu) {
            try await settings.save(path, .text(read($0)))
        }
        .anchored(path)
    }
}

/// A setting that is a number: whole and in a range, unless it is read and written in a way of its own.
struct NumberSetting: View {
    let path: String
    var hint: String?
    var prompt = ""
    var unit: String?
    var check: SettingCheck.Check
    var steps: ClosedRange<Int>?
    var offers: [String] = []
    var offersNote: String?
    var read: (String) -> Double? = { Double($0) }
    var write: (Double) -> String = SettingCheck.plain
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        SettingField(title: SettingRules.labels[path] ?? path, hint: hint, waiting: settings.waiting(path),
                     value: settings.isSet(path) ? settings[path].double.map(write) ?? "" : "", prompt: prompt, check: check, unit: unit,
                     steps: steps, offers: offers, offersNote: offersNote, keys: .number) { text in
            try await settings.save(path, .number(text.isEmpty ? nil : read(text)))
        }
        .anchored(path)
    }
}

// MARK: - Chosen

/// A switch that saves at once, and says under it why it could not.
struct SwitchControlRow: View {
    let title: String
    var hint: String?
    var waiting: String?
    var note: String?
    var tone: Tone?
    let isOn: Bool
    let save: (Bool) async throws -> Void
    @Environment(ServiceSettings.self) private var settings
    @State private var problem: String?
    /// What it was switched to, until that is saved.
    @State private var next: Bool?

    var body: some View {
        let on = next ?? isOn
        SettingRow(title, hint: hint, waiting: waiting, problem: problem, note: note, tone: tone, value: settings.canEdit ? nil : on ? "On" : "Off") {
            if settings.canEdit {
                Toggle(title, isOn: Binding(get: { on }, set: { now in
                    next = now
                    Task {
                        do { try await save(now); problem = nil } catch { problem = error.said }
                        next = nil
                    }
                }))
                .labelsHidden().toggleStyle(.design).disabled(next != nil)
            }
        }
    }
}

/// A setting that is on or off, by its path.
struct SwitchSetting: View {
    let path: String
    var hint: String?
    @Environment(ServiceSettings.self) private var settings

    init(_ path: String, hint: String? = nil) {
        self.path = path
        self.hint = hint
    }

    var body: some View {
        SwitchControlRow(title: SettingRules.labels[path] ?? path, hint: hint, waiting: settings.waiting(path), isOn: SettingRules.isOn(path, settings[path])) {
            try await settings.save(path, .bool($0))
        }
        .anchored(path)
    }
}

struct SettingChoice: Identifiable {
    let id: String
    let label: String
    /// What it does, in the open menu only.
    var hint: String?
    var disabled = false
}

/// A setting with a few values: a field that opens a menu, where each says what it does.
struct ChoiceRow: View {
    let title: String
    var hint: String?
    var waiting: String?
    var problem: String?
    var note: String?
    let value: String
    /// What the field says, where that is more than the choice's name.
    var shown: String?
    /// How what is chosen is doing.
    var dot: Tone?
    var prompt = "Choose"
    let options: [SettingChoice]
    let pick: (String) -> Void
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        let now = options.first { $0.id == value }, says = shown ?? now?.label
        if !settings.canEdit {
            SettingRow(title, hint: hint, waiting: waiting, note: note, value: says ?? prompt)
        } else {
            SettingRow(title, hint: hint, waiting: waiting, problem: problem, note: note, stacks: true) {
                Menu {
                    ForEach(options) { option in
                        Toggle(isOn: chosen(option.id == value) { pick(option.id) }) {
                            Text(option.label)
                            if let hint = option.hint { Text(hint) }
                        }
                        .disabled(option.disabled)
                    }
                } label: {
                    FieldFace {
                        if let dot { Dot(dot) }
                        Text(says ?? prompt).type(.body).foregroundStyle(says == nil ? .fgSubtle : .fg).lineLimit(1)
                    }
                }
                .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain)
                .accessibilityLabel(title).accessibilityValue(says ?? prompt)
            }
        }
    }
}

/// Saves a choice at once, and keeps why it could not.
struct SavedChoiceRow: View {
    let path: String
    var title: String?
    let value: String
    let options: [SettingChoice]
    @Environment(ServiceSettings.self) private var settings
    @State private var problem: String?

    var body: some View {
        ChoiceRow(title: title ?? SettingRules.labels[path] ?? path, waiting: settings.waiting(path), problem: problem, value: value, options: options) { next in
            Task {
                do { try await settings.save(path, .text(next)); problem = nil } catch { problem = error.said }
            }
        }
        .anchored(path)
    }
}

/// What a field looks like that opens something: what is chosen, and the arrow.
struct FieldFace<Content: View>: View {
    var arrow = true
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) {
            content
            Spacer(minLength: 0)
            if arrow { Icon(.chevronDown, size: 16).foregroundStyle(.fgMuted) }
        }
        .padding(.leading, 14)
        // The arrow stands where a field's own mark does (FieldEnd).
        #if os(macOS)
        .padding(.trailing, 12)
        #else
        .padding(.trailing, 17)
        #endif
        .frame(maxWidth: .infinity, minHeight: Size.field)
        .background(.field, in: .rect(cornerRadius: Corner.control, style: .continuous))
        .contentShape(.rect)
    }
}

// MARK: - Advanced

/// What most services leave alone, folded at the end of a pane. A row that is set stands above the
/// fold, where it is seen; which ones do is decided when the pane opens, so none moves while it is used.
struct Advanced<Content: View>: View {
    let rows: [(id: String, set: Bool)]
    /// Settings with a row of their own that stands with one of these.
    let brings: [String: String]
    let content: (String) -> Content
    @Environment(ServiceSettings.self) private var settings
    @State private var shown: Set<String>
    @State private var open = false

    init(_ rows: [(id: String, set: Bool)], brings: [String: String] = [:], @ViewBuilder content: @escaping (String) -> Content) {
        self.rows = rows
        self.brings = brings
        self.content = content
        _shown = State(initialValue: Set(rows.filter(\.set).map(\.id)))
    }

    var body: some View {
        let above = rows.filter { shown.contains($0.id) }.map(\.id), folded = rows.filter { !shown.contains($0.id) }.map(\.id)
        ForEach(above, id: \.self) { content($0) }
        if !folded.isEmpty {
            Button {
                withAnimation(.panel) { open.toggle() }
            } label: {
                HStack(spacing: 16) {
                    Text("Advanced").type(.body, .medium).foregroundStyle(.fgMuted)
                    Spacer(minLength: 0)
                    Icon(.chevronDown, size: 16).foregroundStyle(.fgSubtle).rotationEffect(.degrees(open ? 180 : 0)).padding(.trailing, -4)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(minHeight: Size.row)
                .contentShape(.rect)
            }
            .buttonStyle(RowPressStyle())
            .accessibilityValue(open ? "Open" : "Closed")
            .onChange(of: settings.target, initial: true) { _, target in if let target, folded.contains(brings[target] ?? target) { open = true } }
        }
        if open { ForEach(folded, id: \.self) { content($0) } }
    }
}

// MARK: - In a dialog

/// A dialog that sets something: its fields, why it could not be saved, and its two buttons. Who may
/// only look reads what is set.
struct SettingForm<Fields: View>: View {
    let title: String
    var text: String?
    var submit = "Save"
    /// Takes away what the dialog sets, at the other end: "Remove Schedule".
    var removal: (label: String, run: () async throws -> Void)?
    let save: () async throws -> Void
    @ViewBuilder var fields: Fields
    @State private var problem: String?
    @State private var busy = false
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide

    init(_ title: String, text: String? = nil, submit: String = "Save", removal: (label: String, run: () async throws -> Void)? = nil,
         save: @escaping () async throws -> Void, @ViewBuilder fields: () -> Fields) {
        self.title = title
        self.text = text
        self.submit = submit
        self.removal = removal
        self.save = save
        self.fields = fields()
    }

    var body: some View {
        DialogFrame(title, text: text) {
            VStack(alignment: .leading, spacing: 20) {
                fields
                if let problem {
                    Text(problem).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                }
            }
        } footer: {
            if settings.canEdit {
                if let removal {
                    WorkButton(removal.label, .destructive) { await attempt(removal.run) }
                        .frame(maxWidth: wide ? .infinity : nil, alignment: .leading)
                        .layoutPriority(1)
                        // The buttons stand behind a space of their own.
                        .padding(.leading, wide ? -8 : 0)
                        .disabled(busy)
                }
                Button("Cancel") { dismiss() }.dialogButton(leaves: true)
                WorkButton(submit, .primary) { await attempt(save) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy)
            } else {
                Button("Done") { dismiss() }.dialogButton(leaves: true).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func attempt(_ work: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await work()
            problem = nil
        } catch is CancellationError {
        } catch { withAnimation(.panel) { problem = error.said } }
    }
}

/// A field of a dialog: its name over it, what it is in inside it, and what is wrong under it.
struct FormInput: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var unit: String?
    var mono = false
    var long = false
    /// The language it is coloured in, as in a `SettingField`.
    var lang: Syntax.Lang?
    /// How many lines it has room for at first, and at most before it scrolls; from two on Return begins one.
    var lines = 1...6
    var hint: String?
    var keys = SettingField.Keys.code
    var focusesFirst = false
    var check: SettingCheck.Check?
    /// What to say when it is empty and the dialog was sent; without it, it may be.
    var wants: String?
    /// What is wrong is said once it was left, the dialog was sent or nobody types any more.
    var patient = false
    @State private var left = false
    @FocusState private var typing: Bool
    @State private var coding = false
    @Environment(\.returns) private var returns
    @Environment(ServiceSettings.self) private var settings

    private var focused: Bool { typing || coding }
    private var code: Syntax.Lang? { lang ?? (mono && long ? .shell : nil) }
    private func focus() { if code == nil { typing = true } else { coding = true } }

    var body: some View {
        let wrong = isEmpty || patient && !left ? nil : problem
        FormField(label, hint: hint, error: wrong, wants: problem) {
            if settings.canEdit { field(wrong: wrong != nil) } else { read }
        }
        .onChange(of: focused) { _, now in if !now { left = !text.isEmpty } }
        .onChange(of: returns) { left = !text.isEmpty }
        .onChange(of: text) { if focused { left = false } }
        .task(id: text) {
            guard patient, !text.isEmpty else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { withAnimation(.surface) { left = true } }
        }
        .onAppear { if focusesFirst { focus() } }
    }

    private var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }
    private var problem: String? { isEmpty ? wants : check?(text.trimmingCharacters(in: .whitespacesAndNewlines)) }

    private var read: some View {
        let set = !text.isEmpty, shown = set ? text : prompt
        return CodeText(unit.flatMap { Double(shown) == nil ? nil : "\(shown) \($0)" } ?? shown, set ? code ?? .text : .text)
            .type(mono && set ? .caption : .body, mono: mono && set).foregroundStyle(set ? .fg : .fgMuted).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: Size.field, alignment: .leading)
            .background(.field, in: .rect(cornerRadius: Corner.control, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(label)
    }

    private func field(wrong: Bool) -> some View {
            HStack(spacing: 8) {
                if let code {
                    CodeInput(label: label, text: $text, lang: code, prompt: prompt, lines: lines, breaks: lines.lowerBound > 1, focused: $coding).padding(.vertical, 9)
                } else {
                    TextField(label, text: $text, prompt: Text(prompt).font(.step(.body)).foregroundStyle(.fgSubtle), axis: long ? .vertical : .horizontal)
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .lineLimit(long ? 1...6 : 1...1)
                        .type(mono ? .caption : .body, mono: mono)
                        .foregroundStyle(.fg)
                        .focused($typing)
                        .modifier(Typing(keys: keys))
                        .padding(.vertical, long ? 9 : 0)
                }
                if let unit { Text(unit).type(.body).foregroundStyle(.fgSubtle) }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: Size.field)
            .contentShape(.rect)
            .onTapGesture(perform: focus)
            .modifier(AskedGround(focused: focused, wrong: wrong))
            // A coloured field hears that itself.
            .modifier(TakesAsked(text: text, focused: $typing))
    }

    /// It is red as well while it is asked for what it wants, which is known inside its `FormField`.
    private struct AskedGround: ViewModifier {
        let focused: Bool
        let wrong: Bool
        @Environment(\.asked) private var asked
        func body(content: Content) -> some View { content.modifier(FieldGround(focused: focused, wrong: wrong || asked > 0)) }
    }
}

/// Something in a dialog that is on or off, and what that does.
struct FormSwitch: View {
    let label: String
    var hint: String?
    @Binding var isOn: Bool
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).type(.body, .medium).foregroundStyle(.fg)
                if let hint { Text(hint).type(.caption).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            if settings.canEdit {
                Toggle(label, isOn: $isOn).labelsHidden().toggleStyle(.design)
            } else {
                Text(isOn ? "On" : "Off").type(.body).foregroundStyle(.fgMuted)
            }
        }
        .accessibilityElement(children: settings.canEdit ? .contain : .combine)
    }
}
