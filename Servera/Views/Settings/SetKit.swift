import SwiftUI

// The pieces Settings' panes share, beyond Kit/Form.swift: a section with a count and an (i), a
// status line with its action, initials, a copyable field, the note a failed check leaves, and the
// way to the dashboard for what the server keeps to a signed-in browser.

/// A pane's section, as the dashboard's Section: its title and count, an (i) that says more, and the
/// one action that fits on its right.
struct SetSection<Content: View, Action: View>: View {
    let title: String
    var count: Int?
    var info: String?
    @ViewBuilder var action: Action
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                Text(title).font(.ui.headline).foregroundStyle(Theme.fg)
                if let count { Text("\(count)").font(.ui.subheadline).foregroundStyle(Theme.fgSubtle).monospacedDigit() }
                if let info { SetInfoButton(text: info) }
                Spacer(minLength: 8)
                action
            }
            .frame(minHeight: 34)
            content
        }
    }
}

extension SetSection where Action == EmptyView {
    init(_ title: String, count: Int? = nil, info: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.count = count
        self.info = info
        self.action = EmptyView()
        self.content = content()
    }
}

/// The dashboard's (i): what a section is for, in a popover rather than a paragraph on the screen.
struct SetInfoButton: View {
    let text: String
    @State private var shown = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        Button { shown = true } label: {
            Image(systemName: "info.circle").font(.ui.subheadline).foregroundStyle(Theme.fgSubtle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About this")
        .popover(isPresented: $shown) {
            Text(text)
                .font(.ui.footnote)
                .foregroundStyle(Theme.fg)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(16)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// A pane's first line: where things stand as a dot and a sentence, a line under it, and its action.
struct SetStatus<Action: View>: View {
    let tone: Color
    let title: String
    var detail: String?
    var pulsing = false
    @ViewBuilder var action: Action

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                StatusLine(tone: tone, title: title, detail: detail)
                Spacer(minLength: 8)
                action
            }
            VStack(alignment: .leading, spacing: 14) {
                StatusLine(tone: tone, title: title, detail: detail)
                action
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SetStatus where Action == EmptyView {
    init(tone: Color, title: String, detail: String? = nil) {
        self.tone = tone
        self.title = title
        self.detail = detail
        self.action = EmptyView()
    }
}

/// A person, as the dashboard marks members and authors: their picture filling the circle edge
/// to edge (ADR 0084), or their initials on a quiet circle without one.
struct SetInitials: View {
    let name: String
    var size: CGFloat = 34
    var outlined = false
    /// Their picture's address on the installation, when they have one.
    var avatar: String?
    @Environment(Session.self) private var session: Session?
    @State private var image: UIImage?

    private var text: String {
        let parts = name.contains("@") ? [name.trimmingCharacters(in: .whitespaces)]
            : name.split(whereSeparator: { " ._-".contains($0) }).map(String.init)
        let first = parts.first?.first.map(String.init) ?? "?"
        let second = parts.count > 1 ? parts[1].first.map(String.init) ?? "" : ""
        return (first + second).uppercased()
    }

    var body: some View {
        Group {
            if let image, avatar != nil {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size)
                    .background(Theme.surface3)
                    .clipShape(.circle)
            } else {
                Text(text)
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(Theme.fgMuted)
                    .frame(width: size, height: size)
                    .background(outlined ? Color.clear : Theme.surface3, in: .circle)
                    .overlay { if outlined { Circle().strokeBorder(Theme.borderStrong, lineWidth: 1.5) } }
            }
        }
        .accessibilityHidden(true)
        .task(id: avatar) {
            guard let avatar, !avatar.isEmpty, let client = session?.client else { image = nil; return }
            image = await AvatarImages.image(avatar, client: client)
        }
    }
}

/// People's pictures, kept by address while the app runs: the address changes with each upload,
/// so a kept picture is never stale, and a list of members asks for each one once.
@MainActor
enum AvatarImages {
    private static var kept: [String: UIImage] = [:]

    static func image(_ address: String, client: APIClient) async -> UIImage? {
        if let image = kept[address] { return image }
        guard let data = try? await client.data(at: address), let image = UIImage(data: data) else { return nil }
        kept[address] = image
        return image
    }
}

/// A small dot in a state's colour, next to the word that says the state.
struct SetDot: View {
    let tone: Color
    var body: some View { Circle().fill(tone).frame(width: 8, height: 8).accessibilityHidden(true) }
}

/// A value to copy (an invitation link, a redirect URI): the text in a field's ground and a Copy button.
struct SetCopyField: View {
    let value: String
    var label = "Copy"
    @State private var copied = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        HStack(spacing: 10) {
            Text(value)
                .font(.ui.footnote.monospaced())
                .foregroundStyle(Theme.fg)
                .textSelection(.enabled)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied ? "Copied" : "Copy") {
                UIPasteboard.general.string = value
                copied = true
            }
            .font(.ui.subheadline.weight(.medium))
            .foregroundStyle(copied ? Theme.success : Theme.fg)
            .accessibilityLabel(label)
            .sensoryFeedback(.success, trigger: copied) { _, new in new }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(Theme.field, in: .rect(cornerRadius: Theme.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// Why a check did not go through (a test message, a registry sign-in) and what to do; the other
/// side's own answer folds away below it.
struct SetProblemNote: View {
    /// The note's place in a sheet's scroll view, to bring it into view.
    static let anchor = "set-problem-note"
    let summary: String
    var fix: String?
    var raw: String?
    @State private var open = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(summary.prefix(1).uppercased() + summary.dropFirst())
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(Theme.danger)
            if let fix, !fix.isEmpty { Text(fix).font(.ui.subheadline).foregroundStyle(Theme.fg) }
            if let raw, !raw.isEmpty, raw != summary {
                DisclosureGroup("What it answered", isExpanded: $open) {
                    Text(raw)
                        .font(.ui.caption.monospaced())
                        .foregroundStyle(Theme.fgMuted)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
                .font(.ui.caption.weight(.medium))
                .tint(Theme.fgMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.danger.opacity(0.1), in: .rect(cornerRadius: Theme.control))
        .id(Self.anchor)
    }
}

/// A sheet's text field, label above, as the dashboard's dialogs lay them out (FieldRow without a
/// row's padding).
struct SetField: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var hint: String?
    var mono = false
    var secure = false
    var keyboard: UIKeyboardType = .default
    var capitalization: TextInputAutocapitalization = .never
    var error: String?

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            Group {
                if secure { SecureField(placeholder, text: $text) } else { TextField(placeholder, text: $text) }
            }
            .font(mono ? .body.monospaced() : .body)
            .keyboardType(keyboard)
            .textInputAutocapitalization(capitalization)
            .autocorrectionDisabled()
            .foregroundStyle(Theme.fg)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Theme.field, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(error == nil ? Theme.border : Theme.danger, lineWidth: 1))
            if let error {
                Text(error).font(.ui.caption).foregroundStyle(Theme.danger)
            } else if let hint {
                Text(hint).font(.ui.caption).foregroundStyle(Theme.fgSubtle).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One of a few choices, each with a line on what it means, as the dashboard's Choice cards: rows of
/// one grouped list with a check on the chosen one.
struct SetChoiceList<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String, detail: String)]
    var disabled: (Value) -> Bool = { _ in false }

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        CardList {
            ForEach(options, id: \.value) { option in
                Button { selection = option.value } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                            Text(option.detail).font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "checkmark")
                            .font(.ui.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.fg)
                            .opacity(selection == option.value ? 1 : 0)
                    }
                    .padding(.horizontal, KitInset.row)
                    .padding(.vertical, 11)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(disabled(option.value))
                .opacity(disabled(option.value) ? 0.45 : 1)
                .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// A sheet's frame: a title, Cancel (or Back) on the left, the one action on the right, and the
/// content scrolling at a readable width.
struct SetSheet<Content: View>: View {
    let title: String
    var cancel = "Cancel"
    var onCancel: (() -> Void)?
    var action: String?
    var actionEnabled = true
    var busy = false
    var run: (() -> Void)?
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) { content }
                        .padding(20)
                        .frame(maxWidth: 620, alignment: .leading)
                        .frame(maxWidth: .infinity)
                }
                .onChange(of: busy) {
                    // A check that failed leaves its note at the end of the form: bring it into view.
                    guard !busy else { return }
                    withAnimation { proxy.scrollTo(SetProblemNote.anchor, anchor: .bottom) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(cancel) { if let onCancel { onCancel() } else { dismiss() } }
                }
                if let action, let run {
                    ToolbarItem(placement: .confirmationAction) {
                        if busy {
                            ProgressView()
                        } else {
                            Button(action) {
                                #if os(iOS)
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                #else
                                NSApp.keyWindow?.makeFirstResponder(nil)
                                #endif
                                run()
                            }
                            .fontWeight(.semibold)
                            .disabled(!actionEnabled)
                        }
                    }
                }
            }
        }
    }
}

/// A row of a list that names something and what it is: a mark, a title, a line under it, and what
/// it holds on the right.
struct SetItemRow<Lead: View, Trailing: View>: View {
    let title: String
    var detail: String?
    var mono = false
    var dimmed = false
    @ViewBuilder var lead: Lead
    @ViewBuilder var trailing: Trailing

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        HStack(spacing: 12) {
            lead
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(mono ? .subheadline.monospaced().weight(.medium) : .subheadline.weight(.medium))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(3)
                }
            }
            .opacity(dimmed ? 0.6 : 1)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, 11)
        .frame(minHeight: 52)
        .contentShape(.rect)
    }
}

/// A state as words and a dot on the right of a row: "Delivered 3 min ago ●".
struct SetStateLabel: View {
    let text: String
    let tone: Color

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        HStack(spacing: 6) {
            Text(text).font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
            SetDot(tone: tone)
        }
    }
}

/// A row's "…" menu, as the dashboard's More button.
struct SetMoreMenu<Items: View>: View {
    let label: String
    @ViewBuilder var items: Items

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        Menu { items } label: {
            Image(systemName: "ellipsis")
                .font(.ui.subheadline.weight(.semibold))
                .foregroundStyle(Theme.fgMuted)
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
        .accessibilityLabel(label)
    }
}

/// A one-colour mark: a brand's own shape (Settings' asset catalog) or a symbol, in the text's colour.
struct SetMark: View {
    let name: String
    var size: CGFloat = 20
    var tone: Color = Theme.fg

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        Group {
            if name.hasPrefix("set-") || name.hasPrefix("logo-") {
                Image(name).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: name).resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .foregroundStyle(tone)
        .accessibilityHidden(true)
    }
}

/// A GitHub account's avatar from github.com, a circle for a person and a rounded square for an
/// organization; its initial while it loads or when it cannot.
struct SetGitHubAvatar: View {
    let login: String
    var organization = false
    var size: CGFloat = 32

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: organization ? (size <= 24 ? 4 : Theme.control) : size / 2)
        AsyncImage(url: URL(string: "https://github.com/\(login.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? login).png?size=96")) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Text(login.prefix(1).uppercased())
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(Theme.fgMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.surface3)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

// MARK: - The dashboard, for what only a signed-in browser may do

/// An action the installation keeps to a dashboard session: an API token (this phone's included)
/// is refused it (requireSession, sessionPrincipal). Its button opens the dashboard there instead.
struct SetDashboardOnly: Identifiable, Equatable {
    let id = UUID()
    /// The action, as the dashboard's button names it.
    let title: String
    /// The Settings pane it lives on (its #hash).
    let pane: String
    /// Why it opens the dashboard, when it is not the session rule.
    var message: String?
}

private struct DashboardOnlyDialog: ViewModifier {
    @Binding var item: SetDashboardOnly?
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.alert(item?.title ?? "", isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), presenting: item) { action in
            Button("Cancel", role: .cancel) {}
            Button("Open Dashboard") { openURL(setDashboardURL(session.installation, pane: action.pane)) }
        } message: { action in
            Text(action.message ?? "This can only be done from the dashboard, in a browser where you are signed in.")
        }
    }
}

extension View {
    /// Offers the dashboard for an action the installation keeps to a browser session.
    func dashboardOnly(_ item: Binding<SetDashboardOnly?>) -> some View { modifier(DashboardOnlyDialog(item: item)) }
}

/// The dashboard's Settings pane on the installation, for the system's browser.
/// What a person does to a control, in a sentence: "click" on the Mac, "tap" on a phone.
#if os(macOS)
let setPress = "click"
#else
let setPress = "tap"
#endif

func setDashboardURL(_ installation: Installation, pane: String) -> URL {
    var components = URLComponents(url: installation.dashboardURL, resolvingAgainstBaseURL: false) ?? URLComponents()
    components.path = "/settings"
    components.fragment = pane
    return components.url ?? installation.dashboardURL
}

// MARK: - Time and sizes, in the dashboard's words

/// "3 min ago", "in 6 days", "yesterday"; a date past a month (lib/format.ts, relativeTime).
func setRelative(_ date: Date?, now: Date = .now) -> String {
    #if os(macOS)
    // The dashboard's own words (relativeTime): "10 hr ago", "yesterday".
    return DSFormat.relative(date, now: now)
    #else
    guard let date else { return "—" }
    let seconds = date.timeIntervalSince(now)
    if abs(seconds) < 10 { return "just now" }
    if abs(seconds) >= 86_400 * 30 { return setDate(date) }
    let f = RelativeDateTimeFormatter()
    f.locale = Locale(identifier: "en_GB")
    f.dateTimeStyle = .named
    f.unitsStyle = .full
    let value: Int
    let unit: Calendar.Component
    switch abs(seconds) {
    case ..<60: (value, unit) = (Int(seconds.rounded()), .second)
    case ..<3600: (value, unit) = (Int((seconds / 60).rounded()), .minute)
    case ..<86_400: (value, unit) = (Int((seconds / 3600).rounded()), .hour)
    default: (value, unit) = (Int((seconds / 86_400).rounded()), .day)
    }
    var parts = DateComponents()
    parts.setValue(value, for: unit)
    return f.localizedString(from: parts)
    #endif
}

/// "4 Mar 2026".
func setDate(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).day().month(.abbreviated).year())
}

/// "4 Mar 2026, 17:05".
func setDateTime(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "en_GB")))
}

/// "17:05".
func setClock(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
}

/// "Today", "Yesterday", "4 Mar", "4 Mar 2025" (lib/format.ts, dayLabel).
func setDayLabel(_ date: Date, now: Date = .now) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "Today" }
    if calendar.isDateInYesterday(date) { return "Yesterday" }
    let style = Date.FormatStyle(locale: Locale(identifier: "en_GB")).day().month(.abbreviated)
    return calendar.component(.year, from: date) == calendar.component(.year, from: now)
        ? date.formatted(style) : date.formatted(style.year())
}

/// "296 KB" in binary units, as the dashboard counts them.
func setBytes(_ n: Int64?) -> String {
    guard let n else { return "—" }
    let units = ["B", "KB", "MB", "GB", "TB"]
    var v = Double(n)
    var i = 0
    while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
    return i == 0 ? "\(Int(v)) \(units[i])" : String(format: "%.1f %@", v, units[i])
}

/// "1 project", "3 projects".
func setCount(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

/// An error page's markup and entities taken out of a channel's answer, cut to a line (plainError).
func setPlainError(_ text: String, max: Int = 160) -> String {
    var text = text
    if let page = text.range(of: #"<(!doctype|html|head|body)\b"#, options: [.regularExpression, .caseInsensitive]), page.lowerBound > text.startIndex {
        text = String(text[..<page.lowerBound]).replacingOccurrences(of: #"[\s:;,-]+$"#, with: "", options: .regularExpression)
    }
    let plain = text
        .replacingOccurrences(of: #"<[^>]*>"#, with: " ", options: .regularExpression)
        .replacingOccurrences(of: #"&[a-z]+;"#, with: " ", options: [.regularExpression, .caseInsensitive])
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    return plain.count > max ? String(plain.prefix(max - 1)).trimmingCharacters(in: .whitespaces) + "…" : plain
}

/// A GET whose failure the caller keeps as a value, for loads that run side by side.
func setFetch<T: Decodable & Sendable>(_ client: APIClient, _ path: String, query: [String: String] = [:]) async -> Result<T, Error> {
    do { return .success(try await client.get(path, query: query)) } catch { return .failure(error) }
}

/// A load's outcome on a screen's state: the new value, or the reason it failed unless there was a
/// value already (a refresh that fails keeps what is shown).
func setApply<T>(_ result: Result<T, Error>, to old: Loadable<T>) -> Loadable<T> {
    switch result {
    case .success(let value): return .loaded(value)
    case .failure(let error): return old.value != nil ? old : .failed(error.localizedDescription)
    }
}

extension View {
    /// A destructive action's confirmation, anchored on this view (the row or the button it came
    /// from), shown while `item` is the one with this id.
    func setConfirm<Item: Identifiable>(_ item: Binding<Item?>, id: Item.ID, title: String, action: String, message: String,
                                        run: @escaping () -> Void) -> some View {
        confirmationDialog(title, isPresented: Binding(get: { item.wrappedValue?.id == id }, set: { if !$0 { item.wrappedValue = nil } }),
                           titleVisibility: .visible) {
            Button(action, role: .destructive, action: run)
        } message: {
            Text(message)
        }
    }
}

#if os(macOS)
// MARK: - The Mac's look (docs/mac-design.md)

extension SetSection {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("\(title)\(Text(count.map { "  \($0)" } ?? "").fontWeight(.regular).foregroundStyle(DS.fgSubtle))")
                    .ds(DS.Text.title, .semibold, design: .display, tracking: -0.01)
                    .foregroundStyle(DS.fg)
                    .monospacedDigit()
                    .accessibilityAddTraits(.isHeader)
                if let info { DSInfoTip(info) }
                Spacer(minLength: 8)
                action
            }
            .frame(minHeight: 36)
            .padding(.bottom, 12)
            .dsHairline(.bottom)
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(.top, 12)
        }
    }
}

extension SetInfoButton {
    var macBody: some View { DSInfoTip(text) }
}

extension SetCopyField {
    var macBody: some View { DSCopyField(value, label: label) }
}

extension SetProblemNote {
    var macBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(summary.prefix(1).uppercased() + summary.dropFirst()).ds(DS.Text.body, .medium).foregroundStyle(DS.danger)
            if let fix, !fix.isEmpty { Text(fix).ds(DS.Text.body).foregroundStyle(DS.fg) }
            if let raw, !raw.isEmpty, raw != summary {
                DisclosureGroup(isExpanded: $open) {
                    Text(raw).ds(DS.Text.caption, design: .mono).foregroundStyle(DS.fgMuted).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                } label: {
                    Text("What it answered").ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(DS.dangerSoft, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .id(Self.anchor)
    }
}

extension SetField {
    var macBody: some View {
        DSField(label: label, hint: hint, error: error) {
            DSTextField(placeholder, text: $text, secure: secure, mono: mono, invalid: error != nil)
        }
    }
}

extension SetChoiceList {
    var macBody: some View {
        VStack(spacing: 8) {
            ForEach(options, id: \.value) { option in
                DSChoice(on: selection == option.value, title: option.title, text: option.detail) { selection = option.value }
                    .disabled(disabled(option.value))
            }
        }
    }
}

extension SetSheet {
    var macBody: some View {
        DSDialog(title: title, size: .lg) {
            VStack(alignment: .leading, spacing: 20) { content }
        } footer: {
            DSButton(cancel, variant: .ghost) { if let onCancel { onCancel() } else { dismiss() } }
                .keyboardShortcut(.cancelAction)
            if let action, let run {
                DSButton(action, variant: .primary, loading: busy) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    run()
                }
                .disabled(!actionEnabled)
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

extension SetItemRow {
    var macBody: some View {
        HStack(spacing: 12) {
            lead
            VStack(alignment: .leading, spacing: 2) {
                Text(title).ds(DS.Text.body, .medium, design: mono ? .mono : .sans).foregroundStyle(DS.fg).lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail).ds(DS.Text.caption).foregroundStyle(DS.fgMuted).lineLimit(3)
                }
            }
            .opacity(dimmed ? 0.6 : 1)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
        .contentShape(.rect)
    }
}

extension SetStateLabel {
    var macBody: some View {
        HStack(spacing: 6) {
            Text(text).ds(DS.Text.caption).foregroundStyle(DS.fgMuted).lineLimit(1)
            Circle().fill(tone).frame(width: 8, height: 8)
        }
    }
}

extension SetMoreMenu {
    var macBody: some View {
        Menu { items } label: {
            DSIcon(.ellipsis, size: 16).foregroundStyle(DS.fgMuted).frame(width: 32, height: 32).contentShape(.rect)
        }
        .menuStyle(.button).toggleStyle(.automatic)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(label)
        .accessibilityLabel(label)
    }
}
#endif

#if os(macOS)
extension SetMark {
    /// The dashboard's icon where it has one for the symbol; a brand's own mark otherwise.
    @ViewBuilder
    var macBody: some View {
        if !(name.hasPrefix("set-") || name.hasPrefix("logo-")), let icon = DSIcons(symbol: name) {
            DSIcon(icon, size: min(size, 20)).foregroundStyle(tone).frame(width: size, height: size)
        } else {
            iosBody
        }
    }
}
#endif
