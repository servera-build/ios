import Foundation
import Testing
@testable import Servera

/// Lines that make one message, also when another service writes between two of them.
@MainActor
struct LogMessageTests {
    private func line(_ id: Int, _ place: String?, _ text: String, at seconds: Double = 0, error: Bool = false) -> LogView.Line {
        LogView.Line(id: id, at: Date(timeIntervalSince1970: 1_800_000_000 + seconds), text: text, level: error ? "error" : nil, place: place)
    }

    private var lines: [LogView.Line] { [
        line(1, "api", "TypeError: x is undefined", error: true),
        line(2, "worker", "job 7 done"),
        line(3, "api", "    at pay (pay.js:3:1)"),
        line(4, "worker", "job 8 done"),
        line(5, "worker", "  took 3 ms"),
        line(6, "api", "    at main (main.js:9:1)"),
        line(7, "api", "Listening on :80"),
        line(8, "api", "    at late (late.js:1:1)", at: 5),
        line(9, nil, "  nobody's"),
    ] }

    /// As `GET /projects/{id}/logs` answers.
    @Test func whatAFunctionPrinted() throws {
        let page = try APIClient.jsonDecoder.decode(PrintedPage.self, from: Data("""
        {"entries": [{"id": 9007199254740993, "ts": "2026-12-28T10:00:00Z", "service": "hello", "deploymentId": null, "replica": "hello-1-ab12", "stream": "stdout", "level": "info", "message": "hi"}],
         "newest": "2026-12-28T10:00:00Z_4", "oldest": "2026-12-28T10:00:00Z_4", "hasMore": false}
        """.utf8))
        #expect(page.lines == [PrintedLine(id: 9_007_199_254_740_993, message: "hi", level: "info", replica: "hello-1-ab12")] && page.newest != nil)
        #expect(try APIClient.jsonDecoder.decode(PrintedPage.self, from: Data(#"{"entries": null}"#.utf8)).lines.isEmpty)
    }

    @Test func messages() {
        #expect(lines.message(at: 0) == [0, 2, 5] && lines.message(at: 5) == [0, 2, 5] && lines.message(at: 2) == [0, 2, 5])
        #expect(lines.message(at: 1) == [1] && lines.message(at: 4) == [3, 4])
        #expect(lines.message(at: 7) == [7], "what comes seconds later is no part of it")
        #expect(lines.message(at: 8) == [8])
        #expect(lines.firsts.map(\.id) == [1, 2, 4, 7, 8, 9])
    }

    /// Its red goes on, and a line right after another's shows who wrote it.
    @Test func marks() {
        let layout = LogLayout()
        var look = LogLayout.Look()
        look.width = 600
        layout.lay(lines, look)
        #expect(layout.items.map { $0.mark.contains(.fails) } == [true, false, true, false, false, true, false, false, false])
        #expect(layout.items.map { $0.mark.contains(.goesOn) } == [false, false, false, false, true, false, false, false, false])
        #expect(layout.message(of: 6) == [0, 2, 5])
        #expect(layout.text(layout.message(0)) == "TypeError: x is undefined\n    at pay (pay.js:3:1)\n    at main (main.js:9:1)")
        #expect(layout.whole(layout.message(0), around: 2) == [2] && layout.whole(layout.message(4), around: 4) == [3, 4])
    }

    /// The mark of a cut row is one letter more, and has to fit as well.
    @Test func cutRowsLeaveRoomForTheirMark() {
        var look = LogLayout.Look()
        look.columns = [.init(id: "service", letters: 12)]
        (look.width, look.size, look.stacks) = (402, 44, true)
        for (most, text) in [(1, String(repeating: "a", count: 90)), (1, String(repeating: "ä", count: 90)), (2, "o.*, json_agg(i.*) AS items")] {
            let layout = LogLayout()
            look.most = most
            layout.lay([line(1, nil, text)], look)
            let shape = layout.items[0].shape
            #expect(shape.cut)
            #expect(layout.textX + CGFloat(shape.rows.last!.count + 1) * layout.letter <= look.width - look.inset)
        }
    }

    /// Beside the time there is room for a name, or it stands under it.
    @Test func aNameGoesUnderTheTimeWithLargeText() {
        var look = LogLayout.Look()
        look.columns = [.init(id: "service", letters: 12)]
        (look.width, look.stacks) = (402, true)
        let small = LogLayout(), large = LogLayout()
        small.lay([line(1, nil, "ok")], look)
        look.size = 44
        large.lay([line(1, nil, "ok")], look)
        #expect(small.headRows == 1 && large.headRows == 2)
        look.columns = []
        let own = LogLayout()
        own.lay([line(1, nil, "ok")], look)
        #expect(own.stacks && own.headRows == 1 && own.textX == look.inset, "a service's own log has only the time above it")
        look.size = 13
        own.lay([line(1, nil, "ok")], look)
        #expect(!own.stacks && own.textX > look.inset)
        #expect(large.rowsY(large.items[0]) >= 2 * large.row && large.items[0].bottom >= large.rowsY(large.items[0]) + large.row)
    }
}
