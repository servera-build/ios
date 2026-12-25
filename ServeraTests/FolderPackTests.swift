import Compression
import Foundation
import Testing
@testable import Servera

/// The server's own cases of what a folder leaves behind (internal/plan/vectors.json, copied by
/// scripts/sync-plan.py): the server, the dashboard and the apps give the same answers.
struct FolderRulesTests {
    private struct Cases: Decodable {
        struct Beside: Decodable { let folder: String; let files: [String]; let why: String }
        struct Values: Decodable { let env: String; let `is`: [String: String] }
        struct Ignored: Decodable { let files: [String: String]; let paths: [String: Bool] }
        let files, folders, env: [String: String]
        let keys, starts: [String: Bool]
        let beside: [Beside]
        let values: [Values]
        let ignore: [Ignored]
    }

    private final class Here {}
    private let cases: Cases
    private let rules = FolderRules.shared

    init() throws {
        let url = try #require(Bundle(for: Here.self).url(forResource: "vectors", withExtension: "json"))
        cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    @Test func leavesTheSameBehind() {
        #expect(!cases.files.isEmpty && !cases.folders.isEmpty)
        for (path, why) in cases.files { #expect((rules.file(path)?.rawValue ?? "") == why, "\(path)") }
        for (path, why) in cases.folders { #expect((rules.folder(path)?.rawValue ?? "") == why, "\(path)") }
        for one in cases.beside { #expect((rules.folder(one.folder, beside: one.files)?.rawValue ?? "") == one.why, "\(one.folder) \(one.files)") }
    }

    @Test func knowsAKey() {
        for (text, yes) in cases.keys { #expect(rules.holdsKey(text) == yes, "\(text)") }
        for (text, yes) in cases.starts { #expect(rules.startsAsKey(text) == yes, "\(text)") }
    }

    @Test func readsAndNamesAnEnv() {
        for (text, names) in cases.env { #expect(FolderEnv.namesOnly(text) == names) }
        for one in cases.values { #expect(Dictionary(FolderEnv.read(one.env).map { ($0.name, $0.value) }) { $1 } == one.is) }
        let read = FolderEnv.read("A=\"x\\ny\" # note\nB='a#b'\nC=a#b # note\nKEY=\"-----BEGIN\nabc==\n-----END\"\nexport D = 1 \nE=\n")
        #expect(read.map(\.name) == ["A", "B", "C", "KEY", "D", "E"])
        #expect(read.map(\.value) == ["x\ny", "a#b", "a#b", "-----BEGIN\nabc==\n-----END", "1", ""])
    }

    @Test func ignoresAsGitDoes() {
        for one in cases.ignore {
            var ignore = FolderIgnore()
            for (path, text) in one.files.sorted(by: { $0.key.count < $1.key.count }) where !text.isEmpty {
                ignore.add(at: path == ".gitignore" ? "" : String(path.dropLast("/.gitignore".count)), text)
            }
            for (path, yes) in one.paths {
                let parts = path.components(separatedBy: "/")
                let leaves = parts.indices.contains { ignore.has(parts[...$0].joined(separator: "/"), dir: $0 + 1 < parts.count) }
                #expect(leaves == yes, "\(path) of \(one.files)")
            }
        }
    }

    /// Git on a Mac would never have shown these, so the person counts on them staying.
    @Test func keepsBackInEitherCaseAndTakesBackOnlyAsWritten() {
        var ignore = FolderIgnore()
        ignore.add(at: "", "/Secrets.json\nPrivate/\n*.PEM\nDump-?.sql\nx[!a]\n*.md\n!README.md\n")
        for path in ["secrets.json", "Secrets.json", "a/key.pem", "dump-1.SQL", "xA", "readme.md"] { #expect(ignore.has(path, dir: false), "\(path)") }
        #expect(ignore.has("web/private", dir: true))
        for path in ["README.md", "xa", "a/secrets.json", "private", "my-secrets.json"] { #expect(!ignore.has(path, dir: false), "\(path)") }
    }
}

/// The dashboard's cases of packing (web/src/lib/pack.test.ts), on a real folder and a real archive.
struct FolderPackTests {
    private indirect enum Thing: ExpressibleByStringLiteral, ExpressibleByDictionaryLiteral {
        case file(String), folder([(String, Thing)])
        init(stringLiteral value: String) { self = .file(value) }
        init(dictionaryLiteral elements: (String, Thing)...) { self = .folder(elements) }
    }

    /// A folder that goes away with the test.
    private final class Made {
        let url = FileManager.default.temporaryDirectory.appending(path: "packs-\(UUID().uuidString)")
        init(_ thing: Thing) throws { try Self.make(thing, at: url) }
        deinit { try? FileManager.default.removeItem(at: url) }

        private static func make(_ thing: Thing, at url: URL) throws {
            switch thing {
            case .file(let text): try Data(text.utf8).write(to: url)
            case .folder(let of):
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                for (name, one) in of { try make(one, at: url.appending(path: name)) }
            }
        }
    }

    private struct Entry: Equatable { var text = "", link: String?; var mode = 0 }

    /// Reads a tar.gz back: the long names of its extra headers too.
    private func unpack(_ url: URL) throws -> [String: Entry] {
        let packed = try Data(contentsOf: url)
        #expect(packed.prefix(3) == Data([0x1F, 0x8B, 8]))
        let filter = try InputFilter<Data>(.decompress, using: .zlib) { [body = packed.dropFirst(10).dropLast(8)] count in
            defer { self.at.value += count }
            return Data(body.dropFirst(self.at.value).prefix(count))
        }
        at.value = 0
        var raw = [UInt8]()
        while let more = try filter.readData(ofLength: 1 << 20) { raw += more }
        #expect(raw.count % 512 == 0)
        func text(_ from: Int, _ count: Int) -> String { String(decoding: raw[from..<(from + count)].prefix { $0 != 0 }, as: UTF8.self) }
        func octal(_ from: Int, _ count: Int) -> Int { Int(text(from, count).trimmingCharacters(in: .whitespaces), radix: 8) ?? -1 }
        var out: [String: Entry] = [:], long: String?, i = 0
        while i < raw.count, raw[i] != 0 {
            let size = octal(i + 124, 12)
            #expect(octal(i + 148, 8) == raw[i..<(i + 512)].enumerated().reduce(0) { $0 + (148..<156 ~= $1.offset ? 32 : Int($1.element)) })
            let body = String(decoding: raw[(i + 512)..<(i + 512 + size)], as: UTF8.self)
            if text(i + 156, 1) == "x" {
                long = body.firstMatch(of: /\d+ path=(.*)\n/).map { String($0.1) }
            } else {
                let prefix = text(i + 345, 155), short = text(i, 100)
                out[long ?? (prefix.isEmpty ? short : "\(prefix)/\(short)")] = Entry(text: body, link: text(i + 156, 1) == "2" ? text(i + 157, 100) : nil, mode: octal(i + 100, 8))
                long = nil
            }
            i += 512 + (size + 511) / 512 * 512
        }
        return out
    }
    private final class At { var value = 0 }
    private let at = At()

    private final class Told: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [PackedFolder.Step] = []
        func add(_ step: PackedFolder.Step) { lock.withLock { all.append(step) } }
        var steps: [PackedFolder.Step] { lock.withLock { all } }
    }

    @Test func packsWhatAnAppIsMadeOfAndSaysWhatStayed() throws {
        let long = String(repeating: "a", count: 60), file = String(repeating: "b", count: 60) + ".txt"
        let made = try Made([
            "package.json": "{}", "index.js": "listen()", ".gitignore": "uploads/\n*.log\n", "debug.log": "x",
            "uploads": ["a.png": "x"], "node_modules": ["express": ["index.js": "x"]], ".git": ["HEAD": "x"], ".DS_Store": "x",
            ".env": "STRIPE_KEY=sk_live_1\nPORT=4000\nDATABASE_URL=\"postgres://u:p@db.example.com/shop\"\n",
            ".env.local": "STRIPE_KEY=sk_test_2\n", ".env.development": "STRIPE_KEY=sk_dev\nDEV_ONLY=1\n", ".env.example": "STRIPE_KEY=\n",
            "config": ["master.key": "abc\n", "cert.pem": "-----BEGIN CERTIFICATE-----", "key.pem": "-----BEGIN PRIVATE KEY-----", "deploy_key": "-----BEGIN OPENSSH PRIVATE KEY-----"],
            "env": ["pyvenv.cfg": "x", "bin": ["python": "x"]],
            .init(long): [.init(file): "long"], "günlük.txt": "accents", "empty": [:], "zero.txt": "", "run.sh": "#!/bin/sh\n",
        ])
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: made.url.appending(path: "run.sh").path())
        try FileManager.default.createSymbolicLink(atPath: made.url.appending(path: "current").path(), withDestinationPath: "index.js")
        let told = Told()
        let packed = try PackedFolder.pack([made.url], name: "shop") { told.add($0) }
        let files = try unpack(packed.file)
        #expect(files.mapValues(\.text) == [
            "package.json": "{}", "index.js": "listen()", ".gitignore": "uploads/\n*.log\n",
            ".env": "STRIPE_KEY=[kept]\nPORT=4000\nDATABASE_URL=postgres://\n", ".env.local": "STRIPE_KEY=[kept]\n", ".env.development": "STRIPE_KEY=[kept]\nDEV_ONLY=1\n", ".env.example": "STRIPE_KEY=\n",
            "config/cert.pem": "-----BEGIN CERTIFICATE-----", "\(long)/\(file)": "long", "günlük.txt": "accents", "zero.txt": "", "run.sh": "#!/bin/sh\n", "current": "",
        ])
        #expect(files["current"]?.link == "index.js")
        #expect(files["run.sh"]?.mode == 0o755 && files["index.js"]?.mode == 0o644)
        #expect(packed.name == "shop" && packed.files == files.count && packed.type == "application/gzip")
        #expect(packed.env == ["": ["STRIPE_KEY": "sk_test_2", "PORT": "4000", "DATABASE_URL": "postgres://u:p@db.example.com/shop", "RAILS_MASTER_KEY": "abc"]])
        #expect(Dictionary(uniqueKeysWithValues: packed.left.map { ($0.path, $0.why) }) == [
            ".env": .secret, ".env.local": .secret, ".env.development": .secret, ".git/": .history, "config/deploy_key": .secret, "config/key.pem": .secret,
            "config/master.key": .secret, "debug.log": .ignored, "env/": .installed, "node_modules/": .installed, "uploads/": .ignored,
        ])
        #expect(told.steps.contains { if case .pack = $0 { true } else { false } })
    }

    @Test func packsALargeFileWholeAndCleansUp() throws {
        let made = try Made(["big.txt": .file(String(repeating: "x", count: 9_000_001))])
        var packed: PackedFolder? = try PackedFolder.pack([made.url], name: "a")
        let file = try #require(packed?.file)
        #expect(try unpack(file)["big.txt"]?.text.utf8.count == 9_000_001)
        packed = nil
        #expect(!FileManager.default.fileExists(atPath: file.path()))
    }

    @Test func givesUpOnMoreThanAnApp() throws {
        let many = try Made(["a.js": "", "videos": ["a": "", "b": "", "c": ""]])
        #expect { try PackedFolder.pack([many.url], name: "home", most: .init(files: 3)) } throws: { "\($0.localizedDescription)".hasPrefix("This folder holds more than 3 files, most of it in videos.") }
        let heavy = try Made(["a.js": .file(String(repeating: "x", count: 11))])
        #expect { try PackedFolder.pack([heavy.url], name: "home", most: .init(bytes: 10)) } throws: { "\($0.localizedDescription)".hasPrefix("This folder holds more than 10 B. ") }
    }

    @Test func saysAtOnceThatAnAlbumIsNotAnApp() throws {
        let made = try Made(["a.jpg": ""])
        let photo = try FileHandle(forWritingTo: made.url.appending(path: "a.jpg"))
        try photo.truncate(atOffset: 30 << 20)
        try photo.close()
        #expect { try PackedFolder.pack([made.url], name: "Holidays") } throws: { $0.localizedDescription.contains("only pictures") }
    }

    @Test func takesSeveralThingsWithoutAFolder() throws {
        let made = try Made(["index.html": "<p>", "css": ["site.css": "p {}"], "other.txt": "no"])
        let packed = try PackedFolder.pack(["index.html", "css"].map { made.url.appending(path: $0) }, name: "website")
        #expect(try unpack(packed.file).mapValues(\.text) == ["index.html": "<p>", "css/site.css": "p {}"])
    }

    @Test func stopsWhenItIsToldTo() async throws {
        let made = try Made(["b": "c"]), url = made.url
        let job = Task.detached {
            while !Task.isCancelled { await Task.yield() }
            return try PackedFolder.pack([url], name: "a")
        }
        job.cancel()
        await #expect(throws: CancellationError.self) { _ = try await job.value }
        withExtendedLifetime(made) {}
    }
}
