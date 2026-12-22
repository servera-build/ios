import SwiftUI

/// How lines are written down.
enum LogFormat: String, CaseIterable {
    case text, json, csv

    var name: String { self == .text ? "Text" : rawValue.uppercased() }
    var ending: String { self == .text ? "log" : self == .json ? "jsonl" : "csv" }

    /// The most lines one file holds.
    static let most = 50_000

    func written(_ lines: [LogRecord]) -> String {
        switch self {
        case .json: lines.map { $0.json().json }.joined(separator: "\n")
        case .csv: (["timestamp,service,level,message,attributes,deployment,replica"] + lines.map { l in
            [l.ts, l.serviceName, l.level, l.message, l.attributes.isEmpty ? "" : WrittenJSON.object(l.attributes).json, l.deployment, l.replica].map(Self.cell).joined(separator: ",")
        }).joined(separator: "\n")
        case .text: lines.map { l in
            "\(l.ts) \(l.serviceName) [\(l.level)] \(LogText.plain(l.message))\(l.attributes.isEmpty ? "" : " " + WrittenJSON.object(l.attributes).json)"
        }.joined(separator: "\n")
        }
    }

    private static func cell(_ s: String) -> String {
        s.contains { "\",\r\n".contains($0) } ? "\"\(s.replacing("\"", with: "\"\""))\"" : s
    }

    /// "storefront-production-2026-12-22-14-02.log"
    static func file(_ name: String, _ ending: String) -> String {
        let date = Date.now.formatted(Date.VerbatimFormatStyle(format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))-\(minute: .twoDigits)", timeZone: .current, calendar: .current))
        return "\(name)-\(date).\(ending)"
    }
}

/// Hands a text to the person as a file: a Mac asks where it goes, a phone where it is sent.
@MainActor
enum HandedFile {
    static func give(_ text: String, name: String) throws {
        #if os(macOS)
        MacSave.text(text, name: name)
        #else
        let url = URL.temporaryDirectory.appending(path: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        sheet.popoverPresentationController?.sourceView = top?.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: (top?.view.bounds.midX ?? 0), y: (top?.view.bounds.midY ?? 0), width: 1, height: 1)
        sheet.popoverPresentationController?.permittedArrowDirections = []
        top?.present(sheet, animated: true)
        #endif
    }
}

/// The lines of a search as a file, or on the clipboard: all of its span, not only what the list has read.
struct LogDownloadDialog: View {
    let name: String
    let feed: LogFeed
    /// How many lines there are, once that is known.
    let total: Int?
    @State private var format = LogFormat.text
    @State private var read: Int?
    @State private var task: Task<Void, Never>?
    @State private var copying = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts: Toasts?

    private var all: Int? { total.map { min($0, LogFormat.most) } }

    private var said: String {
        if let read, let all, all > 1000 { return "\(Format.count(read)) of \(Format.plural(all, "line"))" }
        guard let total, let all else { return feed.span.name() }
        return "\(total > LogFormat.most ? "The newest \(Format.count(LogFormat.most)) of \(Format.count(total)) lines" : Format.plural(all, "line")) · \(feed.span.name())"
    }

    var body: some View {
        DialogFrame("Download") {
            VStack(alignment: .leading, spacing: 16) {
                Segmented("Format", selection: $format, options: LogFormat.allCases.map { ($0, $0.name) }).disabled(read != nil)
                Text(said).type(.body).monospacedDigit().foregroundStyle(.fgMuted).contentTransition(.numericText())
                if let failure { Text(failure).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true) }
            }
        } footer: {
            button("Copy", copies: true)
            button(Size.target > 40 ? "Share…" : "Download", copies: false)
        }
        .onDisappear { task?.cancel() }
    }

    private func button(_ title: String, copies: Bool) -> some View {
        WorkButton(title, copies ? .secondary : .primary) {
            copying = copies
            failure = nil
            read = 0
            defer { read = nil }
            let work = Task { try await lines() }
            task = Task { await withTaskCancellationHandler { _ = await work.result } onCancel: { work.cancel() } }
            do {
                let lines = try await work.value
                let format = format
                let text = await Task.detached { format.written(lines) }.value
                if copies {
                    Clipboard.copy(text)
                    dismiss()
                    toasts?.show("\(Format.plural(lines.count, "line")) copied")
                } else {
                    let file = LogFormat.file(name, format.ending)
                    #if os(macOS)
                    dismiss()
                    // The panel stands on the window, once the dialog has left it.
                    try? await Task.sleep(for: .milliseconds(350))
                    #endif
                    try HandedFile.give(text, name: file)
                }
            } catch is CancellationError {
            } catch { failure = error.localizedDescription }
        }
        .disabled(read != nil || total == 0)
    }

    /// Every line of the search, oldest first: page by page from the newest.
    private func lines() async throws -> [LogRecord] {
        var pages: [[LogRecord]] = []
        var before: String?
        var n = 0
        while n < LogFormat.most {
            try Task.checkCancellation()
            let page = try await feed.source.page(feed.q, feed.span, before: before, limit: 1000)
            guard !page.lines.isEmpty else { break }
            pages.append(page.lines)
            n += page.lines.count
            withAnimation(.press) { read = min(n, LogFormat.most) }
            guard page.more, let oldest = page.oldest else { break }
            before = oldest
        }
        return Array(pages.reversed().joined().suffix(LogFormat.most))
    }
}
