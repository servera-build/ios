import SwiftUI
import Testing
@testable import Servera

/// The dashboard's own cases (web/src/lib/syntax.test.ts), and what the apps do with the parts.
struct SyntaxTests {
    private static let samples = [
        "",
        "\n\n",
        "node server.js --port=3000 && PORT=80 exec \"a b\" | tee $LOG # note",
        #"{"a": [1, -2.5e3, true], "b": "x\"y", "c": ${{COUNT}}}"#,
        #"{"open": "never closed"#,
        "services:\n  web:\n    image: \"nginx:${TAG}\" # note\n    ports: [80, *a]\n  - - x",
        "# note\nexport A=1\nB=\"two\nlines\" # after\nC='x'\nD: 4\nnonsense\nE=${{Postgres.DATABASE_URL}}?a=${{A}}${{B}}",
        "Authorization: Bearer ${{TOKEN}}\nX-Retry: 3\nbroken",
        "select id, 'it''s' from users where a = 1 -- note",
        "<a href=\"x\">text</a><!-- note",
        #"…, "name": "Item 1" }, { "id": 2, "na…"#,
        "A: b, c, X-Team: shop",
        "## Title\n- `a` b https://x.y/z",
        "postgres://user:p@ss@host:5432/db?sslmode=disable&x=1#y",
        "-----BEGIN KEY-----\nabc==\n-----END KEY-----\n\\",
        "emoji 👩‍👩‍👧 = \"ü ${A} 👋\" # 🎉",
        "\u{FEFF}echo 🎉\"x\" ${{A}}",
    ]

    /// The coloured parts, as kind:text.
    private func read(_ text: String, _ lang: Syntax.Lang) -> [String] {
        Syntax.parts(text, lang).map { "\($0.kind.rawValue):\((text as NSString).substring(with: $0.range))" }
    }

    /// In order, apart, within the text, and never through a letter.
    private func holds(_ text: String, _ lang: Syntax.Lang) -> Bool {
        let whole = text as NSString
        var at = 0
        for part in Syntax.parts(text, lang) {
            guard part.range.location >= at, part.range.length > 0, NSMaxRange(part.range) <= whole.length else { return false }
            guard String(utf16CodeUnits: Array(text.utf16)[part.range.location..<NSMaxRange(part.range)].map { $0 }, count: part.range.length) == whole.substring(with: part.range) else { return false }
            at = NSMaxRange(part.range)
        }
        return String(Syntax.coloured(text, lang, on: .page).characters) == text
    }

    @Test func neverChangesTheText() {
        // Text as it is while it is typed: cut anywhere, and in any order.
        let all = Array(Self.samples.joined(separator: "\n"))
        for lang in Syntax.Lang.allCases {
            for text in Self.samples { #expect(holds(text, lang), "\(lang): \(text)") }
            for i in stride(from: 0, to: all.count, by: 9) {
                let text = String(all[i..<min(i + 90, all.count)])
                #expect(holds(text, lang), "\(lang): \(text)")
            }
        }
    }

    @Test func keepsAReferenceWhole() {
        for lang in Syntax.Lang.allCases {
            for text in ["x ${{Postgres.DATABASE_URL}} y", "\"${{A}}${{B}}\"", "A=${{ shared.KEY }}", "{\"a\": ${{N}}}", "'${{A}}"] {
                #expect(read(text, lang).filter { $0.hasPrefix("reference:") } == text.matches(of: /\$\{\{.*?\}\}/).map { "reference:\($0.output)" }, "\(lang): \(text)")
            }
        }
    }

    @Test func readsACommand() {
        #expect(read("sudo npm run build --mode=prod && PORT=80 node \"my app.js\"", .shell) == ["key:sudo", "key:npm", "literal:--mode", "punct:=", "punct:&&", "literal:PORT", "punct:=", "number:80", "key:node", "string:\"my app.js\""])
        #expect(read("curl -fsS http://localhost:3000/health", .shell) == ["key:curl", "literal:-fsS", "key:http", "punct:://", "punct::", "number:3000"])
        #expect(read("echo $HOME/a#b # note", .shell) == ["key:echo", "variable:$HOME", "comment:# note"])
        #expect(read("a \\\n  b\nc", .shell) == ["key:a", "key:c"])
        #expect(read("a && \\\n  b", .shell) == ["key:a", "punct:&&", "key:b"])
        #expect(read("A=x \\\r\n  b \\\n--c", .shell) == ["literal:A", "punct:=", "key:b", "literal:--c"])
        // Where output goes is no command, and neither is what is said to sudo.
        #expect(read("node a.js > log 2>&1", .shell) == ["key:node", "punct:>", "number:2", "punct:>&", "number:1"])
        #expect(read("sudo -u www-data -E php artisan", .shell) == ["key:sudo", "literal:-u", "literal:-E", "key:php"])
        #expect(read("sudo -u \"$U\" php", .shell) == ["key:sudo", "literal:-u", "string:\"$U\"", "key:php"])
        #expect(read("env -i A=1 node", .shell) == ["key:env", "literal:-i", "literal:A", "punct:=", "number:1", "key:node"])
        #expect(read("--port 80 -v", .shell) == ["literal:--port", "number:80", "literal:-v"])
    }

    @Test func readsAComposeFile() {
        #expect(read("a: don't # note\r", .yaml) == ["key:a", "punct::", "comment: # note\r"])
        #expect(read("url: http://x/?a=1&b=2*c", .yaml) == ["key:url", "punct::"])
        #expect(read("note: Turn off the light, 5 times", .yaml) == ["key:note", "punct::"])
        #expect(read("- image: nginx:${TAG} # x", .yaml) == ["punct:- ", "key:image", "punct::", "variable:${TAG}", "comment: # x"])
        #expect(read("a: &one \"x y\" # z\n<<: *one\nb: 5", .yaml) == ["key:a", "punct::", "literal: &one", "string:\"x y\"", "comment: # z", "key:<<", "punct::", "literal: *one", "key:b", "punct::", "number: 5"])
        #expect(read("[80, \"a\", *b, it's]", .yaml) == ["punct:[", "number:80", "punct:,", "string:\"a\"", "punct:,", "literal:*b", "punct:,", "punct:]"])
    }

    @Test func readsTheRest() {
        #expect(read("<p>Don't worry, it's <a href='x'>fine</a></p>", .output) == ["key:<p>", "key:<a", "literal:href", "string:'x'", "key:>", "key:</a></p>"])
        #expect(read("{a: 1.5e3}", .mongo) == ["punct:{", "key:a", "punct::", "number:1.5e3", "punct:}"])
        #expect(read("a != 1 -- x\nb->>'c',-- d", .sql) == ["punct:!=", "number:1", "comment:-- x", "punct:->>", "string:'c'", "punct:,", "comment:-- d"])
    }

    @Test func readsAnEnvFile() {
        #expect(read("# all\nPORT=3000\nexport KEY=\"a\nB=c\"\nCOLOR=#fff # white\nON=true", .env) == [
            "comment:# all", "key:PORT", "punct:=", "number:3000", "literal:export ", "key:KEY", "punct:=", "string:\"a\nB=c\"", "key:COLOR", "punct:=", "comment: # white", "key:ON", "punct:=", "literal:true",
        ])
        #expect(read("A='{\"on\": true}'\nB=${{Db.URL}}?ssl=1", .env) == [
            "key:A", "punct:='{", "key:\"on\"", "punct::", "literal:true", "punct:}'", "key:B", "punct:=", "reference:${{Db.URL}}", "punct:?", "literal:ssl", "punct:=",
        ])
        #expect(read("A= # note\nB=  x", .env) == ["key:A", "punct:=", "comment: # note", "key:B", "punct:=  "])
        // A dollar in a password is a dollar: only ${{…}} leads elsewhere.
        #expect(read("PASS=pa$$word", .env) == ["key:PASS", "punct:="])
    }

    /// What Windows writes may begin with a byte order mark, which counts as a letter.
    @Test func countsAByteOrderMark() {
        #expect(Syntax.parts("\u{FEFF}A=1", .env).map(\.range) == [NSRange(location: 0, length: 2), NSRange(location: 2, length: 1), NSRange(location: 3, length: 1)])
        #expect(String(Syntax.coloured("\u{FEFF}echo 🎉\"x\"", .shell, on: .page).characters) == "\u{FEFF}echo 🎉\"x\"")
    }

    @Test func tellsWhatOneValueIs() {
        #expect(read("{\"job\": \"x\"}", .value) == ["punct:{", "key:\"job\"", "punct::", "string:\"x\"", "punct:}"])
        #expect(read(" 42 ", .value) == ["number:42"])
        #expect(read("just some text", .value) == [])
        #expect(read("https://${{HOST}}/jobs?q=1", .value) == ["key:https", "punct:://", "reference:${{HOST}}", "punct:?", "literal:q", "punct:="])
    }

    @Test func readsWhatAListShowsOfARequest() {
        #expect(read("X-Key: a, b, X-Team: shop", .headerList) == ["key:X-Key", "punct::", "punct:, ", "key:X-Team", "punct::"])
        // A long body begins where it was cut, within a string or outside one.
        #expect(read("…em 1\", \"id\": 2 }", .value) == ["string:em 1\"", "punct:,", "key:\"id\"", "punct::", "number:2", "punct:}"])
        #expect(read("…, \"id\": 2, \"na…", .value) == ["punct:,", "key:\"id\"", "punct::", "number:2", "punct:,", "string:\"na…"])
        #expect(read("…\"id\": 2", .value) == ["key:\"id\"", "punct::", "number:2"])
        #expect(read("…and so on, he said", .value) == [])
    }

    @Test func readsTheJSONInWhatAProgramPrinted() {
        #expect(read("[INFO] started\n[2026-01-02 10:00] ok", .output) == [])
        #expect(read("200 OK\n{\n  \"sent\": 3\n}", .output) == ["punct:{", "key:\"sent\"", "punct::", "number:3", "punct:}"])
    }

    @Test func readsLongTextQuickly() {
        let took = ContinuousClock().measure {
            for lang in Syntax.Lang.allCases {
                for c in ["a", " ", "a ", "a\\\n", "\"", "'", "\\", "1", "-", "- ", "=", "&x", "&x ", "! ", "<", "<!--", "/", "/*", ":", "[", "{", "#", "${", "$(", "\r", "\n", " \n"] { _ = Syntax.parts(String(repeating: c, count: 50_000 / c.count), lang) }
            }
        }
        #expect(took < .seconds(10))
        // What is longer still is left as it is.
        #expect(Syntax.parts(String(repeating: "{\"a\":1}", count: 10_000), .json) == [])
    }

    // MARK: How it looks

    @Test func aReferenceStepsBackFromItsName() {
        func looks(_ broken: Bool) -> [Syntax.Look] { Syntax.looks("a ${{ Db.URL }}", .value) { _ in broken }.map(\.look) }
        #expect(looks(false) == [.brace, .path, .brace])
        #expect(looks(true) == [.brace, .broken, .brace])
        #expect(Syntax.looks("${{ Db.URL }}", .value).map(\.range) == [NSRange(location: 0, length: 4), NSRange(location: 4, length: 6), NSRange(location: 10, length: 3)])
    }

    @Test func breaksALongValueWhereItDid() {
        for text in ["postgres://user:pw@host:5432/db?sslmode=disable&a=b-c", "a--b", "x=", "https://${{HOST}}/a,b", "👋/👋"] {
            #expect(String(Syntax.coloured(text, .value, on: .page, breaks: true).characters) == text.followed.replacing("${{", with: "$\u{2060}{{"))
        }
    }

    @Test func keepsTheColoursOfWordsThatHoldTogether() {
        let plain = Syntax.coloured("servera reset-password --user a-b", .shell, on: .page), held = plain.held
        #expect(String(held.characters) == "servera reset\u{2011}password \u{2011}\u{2011}user a\u{2011}b")
        #expect(held.runs.map(\.foregroundColor) == plain.runs.map(\.foregroundColor))
        #expect(held.runs.count > 2)
    }

    /// A body of several lines among other changes says what is in it, not only how its first line begins.
    @Test func whatIsListedGoesOnInOneLine() {
        let body = "{\n  \"n\": 3,\r\n  \"who\": \"${{PART}}\"\n}\n", plain = Syntax.coloured(body, .value, on: .page), flowed = plain.inOneLine
        #expect(String(flowed.characters) == "{ \"n\": 3, \"who\": \"${{PART}}\" }")
        #expect(body.inOneLine == String(flowed.characters))
        func colour(_ part: String, _ text: AttributedString) -> Color? { text.range(of: part).flatMap { text[$0].foregroundColor } }
        for part in ["PART", "\"n\"", "3"] { #expect(colour(part, flowed) == colour(part, plain)) }
        // Empty lines and tabs go with the break, spaces inside a line stay, and what has no break stays as it is.
        for text in ["{ \"a\": \"x  y\",\r\n\n\t\"b\": 1\n}", "\n\n a\n", "a\n", "\n", "a  b", ""] {
            #expect(String(Syntax.coloured(text, .value, on: .over).inOneLine.characters) == text.inOneLine)
        }
        #expect("{ \"a\": \"x  y\",\r\n\n\t\"b\": 1\n}".inOneLine == "{ \"a\": \"x  y\", \"b\": 1 }")
        // A comment ends where its line did.
        let command = Syntax.coloured("npm ci # first\nnpm start", .shell, on: .page).inOneLine
        #expect(String(command.characters) == "npm ci # first npm start")
        #expect(colour("# first", command) != nil && colour("start", command) != colour("# first", command))
    }

    @Test func tellsTheLanguageOfASetting() {
        #expect(ChangeWords.lang("deploy.startCommand") == .shell)
        #expect(["url", "method", "headers", "body", "retries", "timeoutSeconds"].map { ChangeWords.lang("source.request.\($0)") } == [.value, nil, .headerList, .value, nil, nil])
        #expect(ChangeWords.lang("source.image") == nil)
    }

    // MARK: In a text view

    @MainActor @Test func paintsOnlyWhatLooksOtherwise() throws {
        final class Watch: NSObject, NSTextStorageDelegate {
            var edited: [NSRange] = [], letters = false
            func textStorage(_ storage: NSTextStorage, didProcessEditing mask: Edits, range: NSRange, changeInLength delta: Int) {
                edited.append(range)
                if mask.contains(.editedCharacters) { letters = true }
            }
        }
        let text = "A=1\nB=\"two\" # note\nC=${{Db.URL}}", storage = NSTextStorage(string: text)
        let font = CodeInk.font(.caption), paint = CodePaint(base: CodeKind.base(font), ground: .page)
        paint.paint(storage, Syntax.looks(text, .env), afresh: true)
        #expect(storage.string == text)
        func colour(_ part: String) -> GridColor? { storage.attribute(.foregroundColor, at: (storage.string as NSString).range(of: part).location, effectiveRange: nil) as? GridColor }
        #expect(colour("A") == CodePaint.colour(.key, .page))
        #expect(colour("\"two\"") == CodePaint.colour(.string, .page))
        #expect(colour("Db.URL") == CodePaint.colour(.path, .page))
        #expect(storage.attribute(.font, at: (text as NSString).range(of: "# note").location, effectiveRange: nil) as? CodeFont != font)

        let watch = Watch()
        storage.delegate = watch
        paint.paint(storage, Syntax.looks(text, .env), afresh: false)
        #expect(watch.edited.isEmpty)
        // A letter more in the first line leaves the others as they are.
        storage.replaceCharacters(in: NSRange(location: 3, length: 0), with: NSAttributedString(string: "x", attributes: paint.base))
        watch.edited = []
        watch.letters = false
        paint.paint(storage, Syntax.looks(storage.string, .env), afresh: false)
        #expect(!watch.letters)
        #expect(watch.edited.allSatisfy { NSMaxRange($0) <= 5 })
        #expect(storage.string == "A=1x\nB=\"two\" # note\nC=${{Db.URL}}")
        #expect(colour("1x") == paint.base[.foregroundColor] as? GridColor)
    }
}

#if os(macOS)
private typealias Edits = NSTextStorageEditActions
#else
private typealias Edits = NSTextStorage.EditActions
#endif
