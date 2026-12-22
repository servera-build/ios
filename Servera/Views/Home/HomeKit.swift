import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// Small pieces the Projects top, Servers and Agents share: a section with a count and an info
// button, the info button itself, a copyable snippet and a meter.

/// What the dashboard says in a tooltip: an ⓘ that shows it in a popover, on a phone too.
struct HomeInfoButton: View {
    let text: String
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "info.circle")
                .font(.ui.footnote)
                .foregroundStyle(Theme.fgSubtle)
                .padding(4)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More about this")
        .popover(isPresented: $shown) {
            Text(text)
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fg)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 280, alignment: .leading)
                .padding(16)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// A part of a screen as the dashboard's Section: its title, how many it holds, an ⓘ, and an
/// action on the right.
struct HomeSection<Content: View, Action: View>: View {
    let title: String
    var count: Int?
    var info: String?
    @ViewBuilder var action: Action
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        // Section on the dashboard: the title (18 semibold), its count, (i) and action over a hairline.
        DSSection(title: title, count: count, info: info) { action } content: { content }
        #else
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                Text(title).font(.ui.headline).foregroundStyle(Theme.fg)
                if let count {
                    Text("\(count)").font(.ui.headline).foregroundStyle(Theme.fgSubtle).monospacedDigit()
                }
                if let info { HomeInfoButton(text: info) }
                Spacer(minLength: 8)
                action
            }
            content
        }
        #endif
    }
}

extension HomeSection where Action == EmptyView {
    init(_ title: String, count: Int? = nil, info: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.count = count
        self.info = info
        self.action = EmptyView()
        self.content = content()
    }
}

/// A command or snippet in a monospaced block, with its copy button, as the dashboard's CodeBlock.
struct HomeSnippet: View {
    let code: String
    var title: String?
    @State private var copied = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    #if os(macOS)
    /// AgentsPage.tsx's Snippet: highlighted, on --log-bg with an inset hairline, a labelled Copy.
    private var macBody: some View {
        let oneLine = !code.contains("\n") && title == nil
        return VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack {
                    Text(title).ds(DS.Text.caption, design: .mono).foregroundStyle(DS.fgMuted)
                    Spacer()
                    macCopy
                }
                .padding(.leading, 14).padding(.trailing, 6)
                .frame(height: 36)
                .dsHairline(.bottom)
            }
            HStack(alignment: oneLine ? .center : .top, spacing: 0) {
                Text(DSHighlight.code(code, DSHighlight.guess(code, title: title)))
                    .ds(DS.Text.caption, design: .mono, leading: .relaxed)
                    .foregroundStyle(DS.fg)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                if title == nil { macCopy.padding(.trailing, 6).padding(.top, oneLine ? 0 : 6) }
            }
        }
        .background(DS.logBg, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
    }

    /// CopyInline: the icon and the word, green once copied.
    private var macCopy: some View {
        Button {
            UIPasteboard.general.string = code
            copied = true
        } label: {
            HStack(spacing: 6) {
                DSIcon(copied ? .check : .copy, size: 14)
                Text(copied ? "Copied" : "Copy")
            }
            .ds(DS.Text.caption, .medium, leading: .none)
            .foregroundStyle(copied ? DS.success : DS.fgMuted)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "Copied" : title.map { "Copy \($0)" } ?? "Copy")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
    }
    #endif

    private var iosBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack {
                    Text(title).font(.ui.caption.monospaced()).foregroundStyle(Theme.fgMuted)
                    Spacer()
                    copy
                }
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .frame(height: 38)
                Rectangle().fill(Theme.border).frame(height: 1)
            }
            HStack(alignment: code.contains("\n") ? .top : .center, spacing: 8) {
                Text(code)
                    .font(.ui.footnote.monospaced())
                    .foregroundStyle(Theme.fg)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    .padding(.leading, 14)
                if title == nil { copy.padding(.top, code.contains("\n") ? 6 : 0) }
            }
            .padding(.trailing, title == nil ? 6 : 14)
        }
        .background(Theme.bgSubtle, in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
    }

    private var copy: some View {
        Button {
            UIPasteboard.general.string = code
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.ui.footnote)
                .foregroundStyle(copied ? Theme.success : Theme.fgMuted)
                .frame(width: 36, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.map { "Copy \($0)" } ?? "Copy")
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// A ratio against its limit: a neutral bar, red only past 90% (the figure beside it says so too).
struct HomeMeter: View {
    let percent: Double
    var label = ""

    var body: some View {
        let v = max(0, min(100, percent))
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surface3)
                Capsule()
                    .fill(v > 90 ? Theme.danger : Theme.fg.opacity(0.8))
                    .frame(width: proxy.size.width * max(v, 1.5) / 100)
            }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.5), value: v)
        .accessibilityElement()
        .accessibilityLabel("\(label) used")
        .accessibilityValue("\(Int(v.rounded())) percent")
    }
}

/// A failure said inline, in the danger colour, as the dashboard's ErrorState in a form.
struct HomeErrorLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.circle").font(.ui.footnote)
            Text(text).font(.ui.footnote).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Theme.danger)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An error's words with a capital first letter, as the dashboard shows them.
func homeMessage(_ error: Error) -> String {
    let text = error.localizedDescription
    return text.prefix(1).uppercased() + text.dropFirst()
}

/// The dashboard's size="md" buttons in a row of actions: the accent for the primary one, a quiet
/// surface for the rest, no surface at all for a ghost.
struct HomeCompactButton: ButtonStyle {
    var primary = false
    var quiet = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui.subheadline.weight(.medium))
            .foregroundStyle(primary ? Theme.accentFg : quiet ? Theme.fgMuted : Theme.fg)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background {
                if primary {
                    RoundedRectangle(cornerRadius: Theme.control).fill(Theme.accent.opacity(configuration.isPressed ? 0.85 : 1))
                } else if !quiet || configuration.isPressed {
                    RoundedRectangle(cornerRadius: Theme.control).fill(configuration.isPressed ? Theme.surface3 : Theme.surface2)
                }
            }
            .overlay {
                if !primary, !quiet { RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1) }
            }
            .fixedSize()
    }
}

extension String {
    /// The string, or nil when it is empty.
    var homeNonEmpty: String? { isEmpty ? nil : self }
}
