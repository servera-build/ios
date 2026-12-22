import SwiftUI

/// What an upgrade over some releases brings, newest first, as one list. The notes are the
/// changelog's: sections of entries, most of them led by their gist in bold ("- **Functions.** A
/// service can be…").
struct ReleaseNews {
    struct Item: Identifiable {
        let id: Int
        let title: String
        /// Markdown; empty when the title says it all.
        let text: String
        /// The one kind that is said: it is a reason not to wait (ADR 0069).
        let security: Bool
    }

    /// What has to be done or known first; "Nothing to do" is left out.
    private(set) var before: [String] = []
    /// What is new, what matters most first.
    private(set) var items: [Item] = []
    /// Notes nobody wrote as a list: shown as they are.
    private(set) var text = ""

    private static let order = ["security", "added", "changed", "removed", "fixed"]

    init(_ releases: [SetRelease]) {
        var found: [(rank: Int, title: String, text: String, security: Bool)] = []
        var loose: [String] = []
        for release in releases {
            let (sections, intro) = Self.sections(Self.linked(release.notes, page: release.url))
            for (name, list) in sections {
                if name == "upgrade notes" {
                    before += list.filter { !$0.lowercased().hasPrefix("nothing to do") }
                    continue
                }
                for entry in list {
                    let (title, text) = Self.item(entry)
                    found.append((Self.order.firstIndex(of: name) ?? 1, title, text, name == "security"))
                }
            }
            if sections.isEmpty, !intro.isEmpty { loose.append(intro) }
        }
        // Within a kind the newest release stays first, and its own order is kept.
        items = found.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            .map { Item(id: $0.offset, title: $0.element.title, text: $0.element.text, security: $0.element.security) }
        text = loose.joined(separator: "\n\n")
    }

    /// The entries under each heading, each on one line, and what stands before the first of them.
    private static func sections(_ notes: String) -> ([(String, [String])], String) {
        var sections: [(String, [String])] = [], intro: [String] = []
        var section = "", open = false
        for line in notes.replacing("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            if let h = line.wholeMatch(of: /#{1,4}\s+(.+?)\s*/) {
                section = h.1.lowercased()
                open = false
            } else if let bullet = line.wholeMatch(of: /[-*]\s+(.*)/) {
                let entry = bullet.1.trimmingCharacters(in: .whitespaces)
                if let i = sections.firstIndex(where: { $0.0 == section }) { sections[i].1.append(entry); if i != sections.count - 1 { sections.append(sections.remove(at: i)) } }
                else { sections.append((section, [entry])) }
                open = true
            } else if open, line.contains(/^\s{2,}\S/) {
                // A list inside an entry reads on as part of it.
                let i = sections.count - 1
                sections[i].1[sections[i].1.count - 1] += " " + line.trimmingCharacters(in: .whitespaces).replacing(/^[-*]\s+/, with: "")
            } else if line.allSatisfy(\.isWhitespace) {
                if !open { intro.append("") }
            } else {
                open = false
                intro.append(String(line))
            }
        }
        return (sections, intro.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static let long = 100

    /// The bold gist, or the first sentence when the gist only begins one, or there is none.
    private static func item(_ entry: String) -> (String, String) {
        if let lead = entry.prefixMatch(of: /\*\*(.+?)\*\*\s*/), lead.1.contains(/[.:!?]["”')]*$/) {
            return (title(String(lead.1)), entry[lead.range.upperBound...].trimmingCharacters(in: .whitespaces))
        }
        let all = entry.replacing("**", with: "")
        let end = all.firstMatch(of: /[.!?](?=\s+[A-Z(`"\[])/)?.range.upperBound
        let gist = title(end.map { String(all[..<$0]) } ?? all)
        if gist.count <= long { return (gist, end.map { all[$0...].trimmingCharacters(in: .whitespaces) } ?? "") }
        // A sentence too long for a title gives its first part; the whole of it is then what opens.
        let start = gist.prefix(long)
        let colon = gist.firstMatch(of: /[:;]\s/)?.range.lowerBound
        let cuts: [String.Index?] = [colon, start.range(of: ", ", options: .backwards)?.lowerBound, start.range(of: " (", options: .backwards)?.lowerBound]
        if let cut = cuts.compactMap(\.self).first(where: { (12...long).contains(gist.distance(from: gist.startIndex, to: $0)) }) { return (String(gist[..<cut]), all) }
        guard gist.count > long * 14 / 10 else { return (gist, "") }
        return ("\(start[..<(start.lastIndex(of: " ") ?? start.endIndex)])…", all)
    }

    /// A title has no marks in it: no code, no links, no full stop.
    private static func title(_ markdown: String) -> String {
        markdown.replacing(/`([^`]+)`/) { $0.1 }.replacing(/\[([^\]]+)\]\([^)]*\)/) { $0.1 }
            .trimmingCharacters(in: .whitespaces).replacing(/[.:]$/, with: "")
    }

    /// Links to files of the repository, which the notes write as paths, open that release's copy.
    private static func linked(_ notes: String, page: String) -> String {
        guard let m = page.wholeMatch(of: /(https:\/\/[^\/]+\/[^\/]+\/[^\/]+)\/releases\/tag\/([^\/]+)/) else { return notes }
        return notes.replacing(/\]\((?!https?:|#)([^)\s]+)\)/) { "](\(m.1)/blob/\(m.2)/\($0.1))" }
    }
}

/// What releases bring, on the page: first what has to be done or known, then one line for each new
/// thing.
struct NewsPanes: View {
    let releases: [SetRelease]
    var before = true
    @State private var all = false

    /// As many entries as are read at a glance; the rest are asked for.
    private static let many = 6

    var body: some View {
        let news = ReleaseNews(releases)
        let items = all || news.items.count <= Self.many + 2 ? news.items : Array(news.items.prefix(Self.many))
        if before, !news.before.isEmpty {
            Pane("Before you update") {
                ForEach(news.before, id: \.self) { NewsText($0).padding(.horizontal, 20).padding(.vertical, 16) }
            }
        }
        if !items.isEmpty || !news.text.isEmpty {
            Pane("What’s new") {
                ForEach(items) { NewsRow(item: $0) }
                if items.count < news.items.count { ActionRow("Show \(news.items.count - items.count) More", icon: .chevronDown) { withAnimation(.panel) { all = true } } }
                if !news.text.isEmpty { NewsText(news.text).padding(.horizontal, 20).padding(.vertical, 16) }
            }
        }
    }
}

/// One new thing in a line, and the rest of what its notes say when it is pressed.
private struct NewsRow: View {
    let item: ReleaseNews.Item

    var body: some View {
        let kind = item.security ? "Security" : nil
        if item.text.isEmpty { Row(item.title, value: kind) } else { FoldRow(title: item.title, value: kind) { NewsText(item.text) } }
    }
}

private struct NewsText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { LinkedText(text).type(.body).lineSpacing(4).foregroundStyle(.fgMuted).frame(maxWidth: .infinity, alignment: .leading) }
}

/// The same in a dialog, for reading again later.
struct NewsDialog: View {
    let version: String
    let releases: [SetRelease]

    var body: some View {
        let news = ReleaseNews(releases)
        DialogFrame("What’s New in \(Version.plain(version))") {
            if news.items.isEmpty {
                NewsText(news.text.isEmpty ? "Its release has no notes." : news.text)
            } else {
                DialogList(cap: 560) { list(news) }.padding(.horizontal, -20)
            }
        }
    }

    private func list(_ news: ReleaseNews) -> some View {
        VStack(spacing: 0) {
            ForEach(news.items) { item in
                if item.id != news.items.first?.id { Hairline().padding(.horizontal, 20) }
                NewsRow(item: item)
            }
        }
    }
}
