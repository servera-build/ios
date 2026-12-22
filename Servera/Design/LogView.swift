import SwiftUI

/// Lines of a log: the clock time, the message, a red bar beside an error and nothing else coloured.
/// While `grows`, it stays at the newest line until someone reads further up.
struct LogView: View {
    struct Line: Identifiable, Equatable, Sendable {
        let id: Int
        let at: Date
        let text: String
        /// `error` marks the line; everything else is plain.
        var level: String?
        /// The service or the replica that wrote it, where lines of several stand together.
        var source: String?
    }

    let lines: [Line]
    var grows = false
    var empty = "No lines yet"

    var body: some View {
        if lines.isEmpty {
            Text(empty).type(.body).foregroundStyle(.fgMuted).padding(.vertical, 24)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(Format.time(line.at)).foregroundStyle(.fgSubtle)
                            if let source = line.source { Text(source).foregroundStyle(.fgMuted) }
                            Text(line.text).foregroundStyle(.fg).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .type(.caption, mono: true)
                        .padding(.vertical, 2)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) { if line.level == "error" { Rectangle().fill(.danger).frame(width: 2) } }
                    }
                }
            }
            .defaultScrollAnchor(grows ? .bottom : .top)
        }
    }
}
