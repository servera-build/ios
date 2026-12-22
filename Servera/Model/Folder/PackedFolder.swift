import Darwin
import Foundation

/// A folder of this device as one file for `POST /plans` (ADR 0106): without what is installed or built
/// again on the server and without secrets, as the dashboard and `servera up` pack one. Or an archive,
/// which is sent as it is.
final class PackedFolder: Sendable {
    struct Left: Equatable, Sendable { let path: String; let why: FolderWhy }
    /// The values of its .env files by folder, "" for the folder itself: they stay here until Deploy.
    typealias Env = [String: [String: String]]
    enum Step: Equatable, Sendable { case read(files: Int), pack(done: Int64, total: Int64) }

    let name: String
    let file: URL
    let bytes: Int64
    /// How many files were packed; none for an archive.
    let files: Int
    /// What stayed here, folders with a slash at the end.
    let left: [Left]
    let env: Env
    /// Packed by this app, so it goes when nobody needs it any more.
    private let made: Bool
    /// The archive the person chose is read until then.
    private let access: FolderAccess?

    /// The most the server takes: unpacked (internal/archive), and packed.
    struct Most: Sendable { var files = 100_000, bytes: Int64 = 2 << 30, depth = 32 }
    static let most: Int64 = 1 << 30

    private init(name: String, file: URL, bytes: Int64, files: Int, left: [Left], env: Env, made: Bool, access: FolderAccess? = nil) {
        (self.name, self.file, self.bytes, self.files) = (name, file, bytes, files)
        (self.left, self.env, self.made, self.access) = (left, env, made, access)
    }

    deinit { if made { try? FileManager.default.removeItem(at: file) } }

    var type: String { file.pathExtension.lowercased() == "zip" ? "application/zip" : "application/gzip" }

    /// A .zip or a .tar.gz.
    static func archive(_ url: URL, name: String, access: FolderAccess?) throws -> PackedFolder {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        return PackedFolder(name: name, file: url, bytes: Int64(size), files: 0, left: [], env: [:], made: false, access: access)
    }

    /// Reads a folder, or what was given without one, and packs what an app is made of.
    static func pack(_ urls: [URL], name: String, most: Most = Most(), tell: @escaping @Sendable (Step) -> Void = { _ in }) throws -> PackedFolder {
        var reader = FolderReader(most: most, tell: tell)
        try Self.fetched(urls) { try reader.read($0) }
        // Nothing in an album can run, and a gigabyte of it need not travel to be told so.
        if !reader.files.isEmpty, reader.bytes > 20 << 20, reader.files.allSatisfy({ FolderReader.pictures.contains(($0.path as NSString).pathExtension.lowercased()) }) {
            throw FolderProblem("There are only pictures in this folder, and nothing that shows them. Add an index.html.")
        }
        let to = FileManager.default.temporaryDirectory.appending(path: "folder-\(UUID().uuidString).tar.gz")
        let size = try reader.write(to: to)
        return PackedFolder(name: name, file: to, bytes: size, files: reader.files.count, left: reader.left, env: reader.env, made: true)
    }
}

#if os(iOS)
extension PackedFolder {
    /// A folder of iCloud Drive or another app is fetched before it is read.
    fileprivate static func fetched(_ urls: [URL], read: ([URL]) throws -> Void) throws {
        guard urls.count == 1, let url = urls.first else { return try read(urls) }
        var refused: NSError?, failure: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, error: &refused) { url in do { try read([url]) } catch { failure = error } }
        if let error = failure ?? refused { throw error }
    }
}
#else
extension PackedFolder {
    fileprivate static func fetched(_ urls: [URL], read: ([URL]) throws -> Void) throws { try read(urls) }
}
#endif

/// The right to read what the person chose, for as long as it is kept.
final class FolderAccess: Sendable {
    private let url: URL
    private let scoped: Bool
    init(_ url: URL) { self.url = url; scoped = url.startAccessingSecurityScopedResource() }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

/// Goes through a folder and keeps what an app is made of.
private struct FolderReader {
    struct Found {
        let path: String
        let from: String
        let size, modified: Int64
        var executable = false
        /// Sent in place of what the file holds.
        var content: Data?
        var link: String?
    }

    let most: PackedFolder.Most
    let tell: @Sendable (PackedFolder.Step) -> Void
    private(set) var files: [Found] = []
    private(set) var left: [PackedFolder.Left] = []
    private(set) var env: PackedFolder.Env = [:]
    private(set) var bytes: Int64 = 0

    private let rules = FolderRules.shared
    private var ignore = FolderIgnore()
    /// What the folders right inside it weigh.
    private var parts: [String: (files: Int, bytes: Int64)] = [:]
    /// Which .env a value came from.
    private var ranks: [String: Int] = [:]
    private static let small: Int64 = 1 << 20

    static let pictures: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "raw", "cr2", "nef", "arw", "dng", "tif", "tiff", "psd", "mov", "mp4", "m4v", "avi", "mkv", "mp3", "m4a", "wav", "flac", "aac"]

    init(most: PackedFolder.Most, tell: @escaping @Sendable (PackedFolder.Step) -> Void) { (self.most, self.tell) = (most, tell) }

    // MARK: Reading

    private typealias Inside = (name: String, from: String, info: stat)

    mutating func read(_ urls: [URL]) throws {
        let given = try urls.map { url -> Inside in
            let path = url.path(percentEncoded: false), whole = path.hasSuffix("/") ? String(path.dropLast()) : path
            var info = stat()
            guard stat(whole, &info) == 0 else { throw Self.unread(url.lastPathComponent) }
            return (url.lastPathComponent, whole, info)
        }
        if given.count == 1, Self.isFolder(given[0].info) { try walk(given[0].from, called: given[0].name, at: "", depth: 0) } else { try walk(given, at: "", depth: 0) }
    }

    private static func isFolder(_ info: stat) -> Bool { info.st_mode & S_IFMT == S_IFDIR }
    private static func changed(_ path: String) -> FolderProblem { FolderProblem("\(path) changed while it was read. \(FolderProblem.give) the folder again.") }
    private static func unread(_ path: String) -> FolderProblem { FolderProblem("\(path) could not be read.") }

    private mutating func walk(_ dir: String, called name: String, at: String, depth: Int) throws {
        try Task.checkCancellation()
        if depth > most.depth { throw FolderProblem("There are folders within folders more than \(most.depth) deep in \(at.prefix { $0 != "/" }).") }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { throw Self.unread(name) }
        try walk(names.compactMap { name in
            var info = stat()
            // One that went away while the folder was read.
            return lstat("\(dir)/\(name)", &info) == 0 ? (name, "\(dir)/\(name)", info) : nil
        }, at: at, depth: depth)
    }

    private mutating func walk(_ inside: [Inside], at: String, depth: Int) throws {
        let inside = inside.map { (name: $0.name.precomposedStringWithCanonicalMapping, from: $0.from, info: $0.info) }.sorted { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
        let files = inside.filter { !Self.isFolder($0.info) }.map(\.name)
        if !at.isEmpty, let why = files.lazy.compactMap(rules.holds).first { return left.append(.init(path: at + "/", why: why)) }
        for name in [".gitignore", ".serveraignore"] {
            if let own = inside.first(where: { $0.name == name && !Self.isFolder($0.info) }) { ignore.add(at: at, try text(own.from, name)) }
        }
        for one in inside {
            let path = at.isEmpty ? one.name : "\(at)/\(one.name)"
            guard Self.isFolder(one.info) else { try take(path, from: one.from, at: at, one.info); continue }
            if let why = rules.folder(path) ?? rules.folder(path, beside: files) ?? (ignore.has(path, dir: true) ? .ignored : nil) {
                if why != .junk { left.append(.init(path: path + "/", why: why)) }
            } else { try walk(one.from, called: path, at: path, depth: depth + 1) }
        }
    }

    private mutating func take(_ path: String, from: String, at: String, _ info: stat) throws {
        let kind = info.st_mode & S_IFMT, link = kind == S_IFLNK
        guard link || kind == S_IFREG else { return }
        let size = link ? 0 : Int64(info.st_size), small = !link && size <= Self.small, name = FolderRules.base(path)
        var why = rules.file(path)
        if why == .junk { return }
        var found = Found(path: path, from: from, size: size, modified: Int64(max(0, info.st_mtimespec.tv_sec)), executable: info.st_mode & 0o111 != 0)
        if small, rules.isEnv(path) {
            // Its names go with the folder, so that the plan knows them; its values stay.
            let content = try text(from, path)
            for (key, value) in FolderEnv.read(content) { keep(at, name, key, value) }
            found.content = Data(FolderEnv.namesOnly(content).utf8)
            files.append(found)
        } else if small, name == "master.key" {
            let app = at == "config" ? "" : at.hasSuffix("/config") ? String(at.dropLast(7)) : at
            keep(app, ".env", "RAILS_MASTER_KEY", try text(from, path).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if why == nil, ignore.has(path, dir: false) { why = .ignored }
        if why == nil, small {
            let holds = rules.mayHoldKey(path)
            let start = try text(from, path, first: holds ? nil : 256)
            if rules.startsAsKey(holds ? String(decoding: start.utf8.prefix(256), as: UTF8.self) : start) || holds && rules.holdsKey(start) { why = .secret }
        }
        if let why { return left.append(.init(path: path, why: why)) }
        if link {
            guard let to = try? FileManager.default.destinationOfSymbolicLink(atPath: from) else { return }
            found.link = to
        }
        files.append(found)
        try weigh(path, size)
        if files.count % 50 == 0 { tell(.read(files: files.count)) }
    }

    private func text(_ from: String, _ path: String, first: Int? = nil) throws -> String {
        guard let handle = FileHandle(forReadingAtPath: from) else { throw Self.changed(path) }
        defer { try? handle.close() }
        do {
            let data = if let first { try handle.read(upToCount: first) } else { try handle.readToEnd() }
            return String(decoding: data ?? Data(), as: UTF8.self)
        } catch { throw Self.changed(path) }
    }

    /// Counts a file, and gives up when there is more than an app is made of.
    private mutating func weigh(_ path: String, _ size: Int64) throws {
        bytes += size
        let part = path.contains("/") ? String(path.prefix { $0 != "/" }) : ""
        parts[part, default: (0, 0)].files += 1
        parts[part]!.bytes += size
        let heavy = bytes > most.bytes
        guard heavy || files.count > most.files else { return }
        let heaviest = parts.max { heavy ? $0.value.bytes < $1.value.bytes : $0.value.files < $1.value.files }?.key ?? ""
        throw FolderProblem("This folder holds more than \(heavy ? Format.bytes(Double(most.bytes)) : "\(Format.count(most.files)) files")\(heaviest.isEmpty ? "" : ", most of it in \(heaviest)"). "
            + "\(FolderProblem.give) the folder of the app itself, or name what it does not need in a .gitignore.")
    }

    /// What a later one of these says goes before; .env.test and .env.development are not for a server.
    private static let order = [".env", ".env.production", ".env.local", ".env.production.local"]

    private mutating func keep(_ at: String, _ file: String, _ name: String, _ value: String) {
        guard !value.isEmpty, let rank = Self.order.firstIndex(of: file.lowercased()) else { return }
        let key = "\(at)\n\(name)"
        if let was = ranks[key], was > rank { return }
        ranks[key] = rank
        env[at, default: [:]][name] = value
    }

    // MARK: Packing

    func write(to url: URL) throws -> Int64 {
        let archive = try TarGz(url: url)
        do {
            var done: Int64 = 0, told: Int64 = 0
            for file in files {
                try Task.checkCancellation()
                if let link = file.link { try archive.add(file.path, link: link, modified: file.modified); continue }
                if let content = file.content {
                    try archive.begin(file.path, size: Int64(content.count), executable: false, modified: file.modified)
                    try content.withUnsafeBytes { try archive.write($0) }
                    try archive.end()
                    continue
                }
                guard let handle = FileHandle(forReadingAtPath: file.from) else { throw Self.changed(file.path) }
                defer { try? handle.close() }
                try archive.begin(file.path, size: file.size, executable: file.executable, modified: file.modified)
                // Exactly as much as the header says: a log that grows meanwhile is cut.
                var missing = file.size
                while missing > 0 {
                    try autoreleasepool {
                        guard let piece = try? handle.read(upToCount: Int(min(missing, 4 << 20))), !piece.isEmpty else { throw Self.changed(file.path) }
                        try piece.withUnsafeBytes { try archive.write($0) }
                        missing -= Int64(piece.count)
                        done += Int64(piece.count)
                    }
                    try Task.checkCancellation()
                    if done - told >= max(1, bytes / 200) { told = done; tell(.pack(done: done, total: bytes)) }
                }
                try archive.end()
            }
            return try archive.finish().bytes
        } catch {
            archive.abandon()
            throw error is FolderProblem || error is CancellationError ? error : FolderProblem("There is no room to pack it.")
        }
    }
}
