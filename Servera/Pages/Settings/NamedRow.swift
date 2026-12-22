import SwiftUI

// What You, Agents and Tokens, People and Sign-In have in common: rows that are somebody or
// something with a name, and menus that say what one looks up now and then.

/// A row that is a person, a place or a key. Its name is read whole: on a phone it takes another
/// line rather than being cut.
struct NamedRow<Lead: View, Trail: View>: View {
    let name: String
    /// A quiet word after the name: "you".
    var aside: String?
    var note: String?
    var tone: Tone?
    var value: String?
    var valueTone: Tone?
    /// The moment behind a value like "3 hr ago", in full under the pointer.
    var at: Date?
    /// The name says what the value is, so a long value gives way to it: "Workspace".
    var isLabel = false
    var action: (() -> Void)?
    @ViewBuilder var lead: Lead
    @ViewBuilder var trail: Trail
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var type

    init(_ name: String, aside: String? = nil, note: String? = nil, tone: Tone? = nil, value: String? = nil, valueTone: Tone? = nil, at: Date? = nil, isLabel: Bool = false, action: (() -> Void)? = nil,
         @ViewBuilder lead: () -> Lead, @ViewBuilder trail: () -> Trail) {
        self.name = name
        self.aside = aside
        self.note = note
        self.tone = tone
        self.value = value
        self.valueTone = valueTone
        self.at = at
        self.isLabel = isLabel
        self.action = action
        self.lead = lead()
        self.trail = trail()
    }

    var body: some View {
        HStack(spacing: 0) {
            if let action {
                Button(action: action) { line.contentShape(.rect) }.buttonStyle(RowPressStyle())
            } else {
                line
            }
            trail.padding(.trailing, 20)
        }
    }

    /// An email address goes on at its dots and its at sign, and is not hyphenated.
    private static func breaking(_ name: String) -> String {
        guard let at = name.firstIndex(of: "@") else { return name }
        return name[..<at].replacing(".", with: ".\u{200B}") + "@\u{200B}" + name[name.index(after: at)...]
    }

    /// On a phone what the row has to add takes the width of both, not what the value leaves of it.
    private var noteUnderBoth: Bool { !wide && note != nil && value != nil && !type.isAccessibilitySize }

    @ViewBuilder
    private var worth: some View {
        if let value, !type.isAccessibilitySize {
            Text(value).type(.body).foregroundStyle(valueTone?.ink ?? .fgMuted).monospacedDigit().lineLimit(1).truncationMode(.middle)
                .layoutPriority(wide ? 0 : 1)
                .help(at.map { Format.dateTime($0) } ?? "")
        }
    }

    /// What the words leave over. A plain spacer takes half of the row before the name is measured, and a
    /// name that would fit breaks.
    private var room: some View { Spacer(minLength: 0).layoutPriority(-1) }

    private var line: some View {
        HStack(spacing: 16) {
            lead
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    (Text(wide ? name : Self.breaking(name)).font(.step(.body, .medium)).foregroundStyle(.fg)
                        + Text(aside.map { "  \($0)" } ?? "").font(.step(.body)).foregroundStyle(.fgMuted))
                        .lineLimit(type.isAccessibilitySize ? 5 : wide ? 1 : 3)
                        .help(name)
                    if noteUnderBoth {
                        room
                        worth
                    }
                }
                if let note {
                    Text(note).type(.caption).foregroundStyle(tone?.ink ?? .fgMuted).lineLimit(type.isAccessibilitySize ? 6 : wide ? 1 : 3)
                }
                if let value, type.isAccessibilitySize {
                    Text(value).type(.caption).foregroundStyle(valueTone?.ink ?? .fgMuted)
                }
            }
            .multilineTextAlignment(.leading)
            .layoutPriority(isLabel ? 2 : 0)
            if !noteUnderBoth {
                room
                worth
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, wide ? 16 : 6)
        // Two lines are as high as one: a list keeps its rhythm.
        .padding(.vertical, wide ? 8 : 10)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .combine)
    }
}

/// What stands before a name, in one width, so that every row's words start at the same place.
struct RowLead<Content: View>: View {
    var width: CGFloat = 24
    @ViewBuilder var content: Content

    var body: some View {
        content.foregroundStyle(.fgMuted).frame(width: width).accessibilityHidden(true)
    }
}

/// What a named list ends with: "Invite People", "Show 9 More", its mark in the width of the marks above.
struct ListAction: View {
    let title: String
    let icon: Icons
    var width: CGFloat = 24
    let action: () -> Void

    init(_ title: String, _ icon: Icons, width: CGFloat = 24, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.width = width
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Icon(icon, size: 20).frame(width: width)
                Text(title).type(.body, .medium).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.fgMuted)
            .padding(.horizontal, 20)
            .frame(minHeight: Size.row)
            .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
    }
}

/// A row's menu: first the facts one looks up now and then, a line each, then what it does.
struct FactsMenu<Content: View>: View {
    let label: String
    let facts: [String]
    @ViewBuilder var content: Content

    init(_ label: String, facts: [String?], @ViewBuilder content: () -> Content) {
        self.label = label
        self.facts = facts.compactMap { $0 }.filter { !$0.isEmpty }
        self.content = content()
    }

    var body: some View {
        RowMenu(label) {
            #if os(macOS)
            Section { ForEach(facts, id: \.self) { Text($0) } }
            content
            #else
            Section { content } header: { Text(facts.joined(separator: "\n")) }
            #endif
        }
    }
}

/// A choice of a menu that cannot be taken now, with why under it.
struct KeptButton: View {
    let title: String
    let why: String?
    let action: () -> Void

    init(_ title: String, why: String?, action: @escaping () -> Void) {
        self.title = title
        self.why = why
        self.action = action
    }

    var body: some View {
        Button(role: .destructive, action: action) {
            Text(title)
            if let why { Text(why) }
        }
        .disabled(why != nil)
    }
}

/// A list that could not be read: what it is, why, and the way to try again.
struct UnreadRow: View {
    let title: String
    let why: String
    let retry: () async -> Void

    init(_ title: String, _ why: String, retry: @escaping () async -> Void) {
        self.title = title
        self.why = why
        self.retry = retry
    }

    var body: some View {
        Row(title, note: why, tone: .danger) { WorkButton("Try Again", .secondary, .small) { await retry() } }
    }
}

/// A person: their picture, or the first letters of their name, quieter than in the bar.
struct PersonPicture: View {
    let name: String
    var address: String?
    /// One that was just chosen, instead of the one that is stored.
    var chosen: Image?
    var size: CGFloat = 32
    @Environment(Session.self) private var session
    @State private var stored: UIImage?

    private var letters: String {
        name.split { " @.".contains($0) }.prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    var body: some View {
        Group {
            if let chosen {
                chosen.resizable().scaledToFill()
            } else if let stored, address != nil {
                Image(uiImage: stored).resizable().scaledToFill()
            } else {
                Text(letters)
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(.fgMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.surface3)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
        .task(id: address) {
            guard let address, !address.isEmpty else { stored = nil; return }
            stored = await AvatarImages.image(address, client: session.client)
        }
    }
}

extension View {
    /// One step of a dialog that goes on to another. The card takes the new height at once, so the
    /// step before is gone at once too, rather than fading while it is cut off.
    func dialogStep() -> some View { transition(.asymmetric(insertion: .opacity, removal: .identity)) }

    /// Marks the place of a row that is new, for a moment.
    func fresh(_ on: Bool) -> some View { modifier(FreshGround(on: on)) }

    /// Runs again whenever the window comes back to the front.
    func whenBack(_ load: @escaping () async -> Void) -> some View { modifier(WhenBack(load: load)) }
}

private struct FreshGround: ViewModifier {
    let on: Bool
    @State private var lit = false

    func body(content: Content) -> some View {
        content
            .background { Rectangle().fill(.surface3).opacity(lit ? 1 : 0) }
            .task(id: on) {
                guard on else { return }
                lit = true
                try? await Task.sleep(for: .seconds(0.9))
                withAnimation(.easeOut(duration: 1.5)) { lit = false }
            }
    }
}

private struct WhenBack: ViewModifier {
    let load: () async -> Void
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.onChange(of: phase) { _, now in if now == .active { Task { await load() } } }
    }
}

// MARK: - What an app may not do

extension APIError {
    /// Only the dashboard does this: a provider's sign-in needs a browser, an account may have no
    /// password to confirm, and an older installation knows no way for an app to confirm one.
    var onlyInDashboard: Bool { (status == 403 || status == 409) && code != "confirm_identity" && (message ?? "").contains("dashboard") }
}

/// What stands in a pane until it is known who is signed in, and what they may see.
struct UnknownPerson: View {
    @Environment(Session.self) private var session

    var body: some View {
        if session.user == nil {
            Group {
                if let failure = session.failure { PageError(failure, retry: session.load) } else { SkeletonRows(3, marks: true) }
            }
            .whenBack(session.load)
        }
    }
}

/// Opens a pane of the dashboard in the browser.
struct DashboardButton: View {
    let pane: String
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open Dashboard") { openURL(session.installation.dashboardURL.appending(path: "settings/\(pane)")) }
            .buttonStyle(.pill(.secondary, .small))
    }
}

/// What went wrong in a dialog, in the installation's words, with the way on when there is one.
struct Problem: View {
    let error: Error
    /// The dashboard's pane that can do it instead.
    var pane = "you"

    init(_ error: Error, pane: String = "you") {
        self.error = error
        self.pane = pane
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(error.said).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
            if (error as? APIError)?.onlyInDashboard == true { DashboardButton(pane: pane) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}
