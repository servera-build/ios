import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

enum Clipboard {
    @MainActor static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

/// Copies a value, and answers in place with a check.
struct CopyButton: View {
    let value: String
    var label = "Copy"
    /// Its word instead of its mark, inside a field.
    var worded = false
    @State private var copied = 0
    @State private var showing = false

    init(_ value: String, label: String = "Copy", worded: Bool = false) {
        self.value = value
        self.label = label
        self.worded = worded
    }

    var body: some View {
        Button {
            Clipboard.copy(value)
            copied += 1
        } label: {
            if worded {
                Text(showing ? "Copied" : "Copy").type(.caption, .medium).foregroundStyle(showing ? .fgMuted : .fg)
                    .padding(.horizontal, 10).frame(minWidth: 56).frame(height: 28)
            } else {
                Group {
                    if showing { DrawnCheck(size: 16) } else { Icon(.copy, size: 16) }
                }
                .foregroundStyle(.fgMuted)
                .frame(width: Size.target, height: Size.target)
            }
        }
        .buttonStyle(QuietRound())
        .accessibilityLabel(showing ? "Copied" : label)
        .help(label)
        .sensoryFeedback(.success, trigger: copied)
        .task(id: copied) {
            guard copied > 0 else { return }
            showing = true
            try? await Task.sleep(for: .seconds(1.6))
            showing = false
        }
    }
}

/// A value to take away, with its copy button built in; a secret stays masked until it is shown.
struct CopyField: View {
    let value: String
    var secret = false
    /// Off where the dialog's own button copies it.
    var copies = true
    @State private var shown = false

    init(_ value: String, secret: Bool = false, copies: Bool = true) {
        self.value = value
        self.secret = secret
        self.copies = copies
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(secret && !shown ? String(repeating: "•", count: min(value.count, 24)) : value)
                .type(.body, mono: true)
                .foregroundStyle(.fg)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if secret {
                IconButton(shown ? .eyeOff : .eye, shown ? "Hide" : "Show", size: 16) { shown.toggle() }
            }
            if copies { CopyButton(value, worded: true) }
        }
        .padding(.leading, 14)
        .padding(.trailing, copies ? 6 : 14)
        .frame(height: Size.field)
        .background(.field, in: .rect(cornerRadius: Corner.control, style: .continuous))
    }
}

/// Something to run or to paste elsewhere, whole, with one button to copy it.
struct CodeBlock: View {
    let code: String
    var title: String?
    /// What Copy takes when it differs from what is shown (a masked secret).
    var copies: String?
    let lang: Syntax.Lang

    init(_ code: String, _ lang: Syntax.Lang = .shell, title: String? = nil, copies: String? = nil) {
        self.code = code
        self.lang = lang
        self.title = title
        self.copies = copies
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack {
                    Text(title).type(.caption, .medium).foregroundStyle(.fgMuted)
                    Spacer()
                    CopyButton(copies ?? code, label: "Copy \(title)", worded: true)
                }
                .padding(.leading, 16)
                .padding(.trailing, 6)
                .frame(height: 40)
            }
            HStack(alignment: .top, spacing: 8) {
                CodeText(code, lang)
                    .type(.caption, mono: true)
                    .lineSpacing(4)
                    .foregroundStyle(.fg)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, title == nil ? 12 : 0)
                if title == nil { CopyButton(copies ?? code, worded: true).padding(.top, 6) }
            }
            .padding(.leading, 16)
            .padding(.trailing, title == nil ? 6 : 16)
            .padding(.bottom, title == nil ? 0 : 14)
        }
        .background(.field, in: .rect(cornerRadius: Corner.card, style: .continuous))
    }
}
