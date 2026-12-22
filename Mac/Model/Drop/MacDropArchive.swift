import Compression
import Darwin
import Foundation

// A folder or a zip dropped on the Mac app, read and packed into the gzipped tar `servera up`
// sends. The app is sandboxed and may not run tar, ditto or unzip, so the zip reader, the tar
// writer and gzip are all here, on Foundation, Compression and CryptoKit alone.

/// One file of a dropped item: its path relative to the item's root, "/"-separated.
struct DropEntry: Sendable, Hashable {
    let path: String
    let size: Int64          // uncompressed bytes (0 for a symlink)
    let executable: Bool
    let linkTarget: String?  // non-nil for a symlink
}

/// A dropped item's files, from a folder or a zip.
protocol DropTree: Sendable {
    /// The folder's name, or the zip's without ".zip" (or its single top folder's name once unwrapped).
    var name: String { get }
    /// Every file (no directory entries), sorted by path.
    var entries: [DropEntry] { get }
    /// A file's whole contents. Throws DropArchiveError for missing / unreadable / corrupt.
    func data(_ path: String) throws -> Data
}

enum DropArchiveError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case notAZip
    case zip64Unsupported
    case unsupportedMethod(Int)
    case tooLarge(Int64)
    case tooManyEntries(Int)
    case corrupt(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let reason): "It could not be read: \(reason)."
        case .notAZip: "The file is not a zip."
        case .zip64Unsupported: "Zips in the ZIP64 format are not supported."
        case .unsupportedMethod(let method): "The zip uses a compression method that is not supported (\(method))."
        case .tooLarge: "The zip is larger than 1 GB unpacked."
        case .tooManyEntries: "The zip has more than 100,000 files."
        case .corrupt(let reason): "The zip is damaged: \(reason)."
        }
    }
}

/// Byte order for paths, as Go's sort.Strings and tar readers see them; String's own `<` compares
/// Unicode-normalized, which could order two paths differently from the server.
private func byteOrder(_ a: String, _ b: String) -> Bool {
    a.utf8.lexicographicallyPrecedes(b.utf8)
}

// MARK: - Folder

/// A folder on disk. `prune` is asked for each directory's relative path ("node_modules",
/// "apps/web/node_modules", ".git"); true skips descending into it, and the skipped directory's
/// path is recorded in `pruned` (so the caller can say what it left out). Hidden files are included.
/// Symlinks are recorded as symlinks (not followed). Packages/bundles are treated as plain directories.
struct FolderTree: DropTree {
    let name: String
    let entries: [DropEntry]
    let pruned: [String]
    private let root: URL
    private let links: [String: String]

    init(url: URL, prune: @Sendable (String) -> Bool) throws {
        // A dropped symlink to a folder stands for that folder.
        let root = url.resolvingSymlinksInPath()
        var st = stat()
        guard lstat(root.path(percentEncoded: false), &st) == 0 else {
            throw DropArchiveError.unreadable(String(cString: strerror(errno)))
        }
        guard st.st_mode & S_IFMT == S_IFDIR else { throw DropArchiveError.unreadable("it is not a folder") }
        self.root = root
        name = root.lastPathComponent

        var entries: [DropEntry] = []
        var pruned: [String] = []
        var links: [String: String] = [:]
        // Depth-first with an explicit stack: deep trees cannot overflow the call stack.
        var pending: [String] = [""]
        while let dir = pending.popLast() {
            let dirPath = dir.isEmpty ? root.path(percentEncoded: false) : root.appending(path: dir).path(percentEncoded: false)
            for child in try Self.names(in: dirPath, shown: dir.isEmpty ? name : dir) {
                let rel = dir.isEmpty ? child : dir + "/" + child
                let full = dirPath.hasSuffix("/") ? dirPath + child : dirPath + "/" + child
                var info = stat()
                guard lstat(full, &info) == 0 else { continue }
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    if prune(rel) { pruned.append(rel) } else { pending.append(rel) }
                case S_IFREG:
                    entries.append(DropEntry(path: rel, size: Int64(info.st_size),
                                             executable: info.st_mode & 0o111 != 0, linkTarget: nil))
                case S_IFLNK:
                    guard let target = Self.linkTarget(full) else { continue }
                    entries.append(DropEntry(path: rel, size: 0, executable: false, linkTarget: target))
                    links[rel] = target
                default:
                    continue // sockets, pipes, devices: nothing a deploy can carry
                }
            }
        }
        self.entries = entries.sorted { byteOrder($0.path, $1.path) }
        self.pruned = pruned.sorted(by: byteOrder)
        self.links = links
    }

    /// A directory's names, their bytes exactly as stored: the server's Linux file system tells
    /// "café" composed from "café" decomposed, so the names go as `servera up` (readdir) sends them.
    private static func names(in path: String, shown: String) throws -> [String] {
        guard let dir = opendir(path) else {
            throw DropArchiveError.unreadable("the folder \(shown) cannot be opened")
        }
        defer { closedir(dir) }
        var names: [String] = []
        while let entry = readdir(dir) {
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix(length), as: UTF8.self) }
            if name != "." && name != ".." { names.append(name) }
        }
        return names
    }

    /// A symlink's target, its bytes as stored (for the same reason as the names).
    private static func linkTarget(_ path: String) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX) + 1)
        let length = buffer.withUnsafeMutableBufferPointer { readlink(path, $0.baseAddress!, $0.count - 1) }
        guard length > 0 else { return nil }
        return String(decoding: buffer[..<length], as: UTF8.self)
    }

    func data(_ path: String) throws -> Data {
        // A symlink's contents are its target, as in a zip.
        if let target = links[path] { return Data(target.utf8) }
        guard !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
            throw DropArchiveError.unreadable("\(path) is not in the folder")
        }
        do {
            return try Data(contentsOf: root.appending(path: path))
        } catch CocoaError.fileReadNoSuchFile {
            throw DropArchiveError.unreadable("\(path) is no longer there")
        } catch {
            throw DropArchiveError.unreadable("\(path) cannot be read")
        }
    }
}

// MARK: - Zip

/// A zip file, read from its central directory. Entries under "__MACOSX/" and any ".DS_Store" are
/// dropped. When every remaining entry lies under one top folder, that folder is unwrapped (paths
/// lose it, `name` becomes it). Limits: DropArchive.maxBytes total uncompressed, DropArchive.maxEntries
/// entries. Absolute paths and ".." components are rejected as corrupt; directory entries are skipped.
/// data(_:) inflates on demand and checks the CRC-32.
struct ZipTree: DropTree {
    let name: String
    let entries: [DropEntry]
    /// The whole zip, mapped: reading an entry costs a page fault, not a file read.
    private let archive: Data
    private let items: [String: Item]

    private struct Item: Sendable {
        let headerOffset: Int
        let method: UInt16
        let compressedSize: Int
        let size: Int
        let crc: UInt32
    }

    init(url: URL) throws {
        let archive: Data
        do {
            archive = try Data(contentsOf: url, options: .alwaysMapped)
        } catch {
            throw DropArchiveError.unreadable("the file cannot be opened")
        }
        self.archive = archive

        struct Raw {
            var path: String
            var item: Item
            var executable: Bool
            var isLink: Bool
        }
        var dirs = Set<String>()
        var raws: [Raw] = try archive.withUnsafeBytes { buf in
            let count = buf.count
            func u16(_ at: Int) -> Int { Int(buf.loadUnaligned(fromByteOffset: at, as: UInt16.self).littleEndian) }
            func u32(_ at: Int) -> Int { Int(buf.loadUnaligned(fromByteOffset: at, as: UInt32.self).littleEndian) }

            // The end of central directory record is the last 22 bytes, unless a comment (up to
            // 64 KiB) follows it: search backwards.
            guard count >= 22 else { throw DropArchiveError.notAZip }
            var eocd = -1
            var at = count - 22
            let lowest = max(0, count - 22 - 0xFFFF)
            while at >= lowest {
                if u32(at) == 0x0605_4B50 && at + 22 + u16(at + 20) == count { eocd = at; break }
                at -= 1
            }
            if eocd < 0 {
                // A comment whose length field lies (some tools pad the end): take any signature.
                at = count - 22
                while at >= lowest {
                    if u32(at) == 0x0605_4B50 { eocd = at; break }
                    at -= 1
                }
            }
            guard eocd >= 0 else { throw DropArchiveError.notAZip }
            if eocd >= 20 && u32(eocd - 20) == 0x0706_4B50 { throw DropArchiveError.zip64Unsupported }
            let total = u16(eocd + 10)
            let cdSize = u32(eocd + 12)
            let cdOffset = u32(eocd + 16)
            if cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF { throw DropArchiveError.zip64Unsupported }
            guard u16(eocd + 4) == 0, u16(eocd + 6) == 0, u16(eocd + 8) == total else {
                throw DropArchiveError.corrupt("it is split across several files")
            }
            guard total <= DropArchive.maxEntries else { throw DropArchiveError.tooManyEntries(total) }
            guard cdOffset + cdSize <= eocd else { throw DropArchiveError.corrupt("its file list is out of place") }

            var raws: [Raw] = []
            raws.reserveCapacity(total)
            var p = cdOffset
            for _ in 0..<total {
                guard p + 46 <= eocd, u32(p) == 0x0201_4B50 else {
                    throw DropArchiveError.corrupt("its file list is cut short")
                }
                let madeBy = u16(p + 4)
                let flags = u16(p + 8)
                let method = u16(p + 10)
                let crc = UInt32(u32(p + 16))
                let compressed = u32(p + 20)
                let size = u32(p + 24)
                let nameLen = u16(p + 28)
                let extraLen = u16(p + 30)
                let commentLen = u16(p + 32)
                let external = u32(p + 38)
                let offset = u32(p + 42)
                guard p + 46 + nameLen <= eocd else { throw DropArchiveError.corrupt("its file list is cut short") }
                let nameBytes = UnsafeRawBufferPointer(rebasing: buf[(p + 46)..<(p + 46 + nameLen)])
                p += 46 + nameLen + extraLen + commentLen
                if compressed == 0xFFFF_FFFF || size == 0xFFFF_FFFF || offset == 0xFFFF_FFFF {
                    throw DropArchiveError.zip64Unsupported
                }

                // Bit 11 says UTF-8; older tools write the local code page, which cannot be known,
                // so a name that is not valid UTF-8 is read as Latin-1 rather than refused.
                var path = String(validating: nameBytes, as: UTF8.self)
                    ?? String(decoding: nameBytes.map { UInt16($0) }, as: UTF16.self)
                let host = madeBy >> 8
                let mode = host == 3 ? external >> 16 : 0
                let fileType = mode & Int(S_IFMT)
                // Zips from old Windows tools separate with backslashes; a Unix name may hold one.
                if host != 3 { path = path.replacingOccurrences(of: "\\", with: "/") }
                let isDir = path.hasSuffix("/") || fileType == Int(S_IFDIR) || (host == 0 && external & 0x10 != 0)

                if path.hasPrefix("/") || path.contains("\0") { throw DropArchiveError.corrupt("\(path) points outside the zip") }
                let parts = path.split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }
                if parts.contains("..") { throw DropArchiveError.corrupt("\(path) points outside the zip") }
                if let first = parts.first, first.count == 2, first.last == ":" {
                    throw DropArchiveError.corrupt("\(path) points outside the zip")
                }
                guard !parts.isEmpty else { continue }
                if parts.first == "__MACOSX" || parts.last == ".DS_Store" || parts.last == "._.DS_Store" { continue }
                path = parts.joined(separator: "/")
                if isDir { dirs.insert(path); continue }

                if flags & 1 != 0 { throw DropArchiveError.unreadable("it is protected with a password") }
                guard method == 0 || method == 8 else { throw DropArchiveError.unsupportedMethod(method) }
                guard offset + 30 <= cdOffset, method == 8 || compressed == size else {
                    throw DropArchiveError.corrupt("the entry for \(path) is out of place")
                }
                raws.append(Raw(path: path,
                                item: Item(headerOffset: offset, method: UInt16(method), compressedSize: compressed,
                                           size: size, crc: crc),
                                executable: fileType == Int(S_IFREG) && mode & 0o111 != 0,
                                isLink: fileType == Int(S_IFLNK)))
            }
            return raws
        }

        // ditto without --sequesterRsrc keeps a file's extended attributes in an AppleDouble
        // "._name" beside it rather than under __MACOSX: drop those whose "name" is in the zip.
        for raw in raws {
            var dir = raw.path[...]
            while let slash = dir.lastIndex(of: "/") {
                dir = dir[..<slash]
                dirs.insert(String(dir))
            }
        }
        let present = dirs.union(raws.map(\.path))
        raws.removeAll { raw in
            let slash = raw.path.lastIndex(of: "/")
            let base = slash.map { raw.path[raw.path.index(after: $0)...] } ?? raw.path[...]
            guard base.hasPrefix("._"), base.count > 2 else { return false }
            let parent = slash.map { String(raw.path[...$0]) } ?? ""
            return present.contains(parent + base.dropFirst(2))
        }

        // One top folder holding everything (ditto --keepParent, Finder's Compress) is the item.
        var top: Substring?
        var unwrap = !raws.isEmpty
        for raw in raws {
            guard let slash = raw.path.firstIndex(of: "/") else { unwrap = false; break }
            let first = raw.path[..<slash]
            if top == nil { top = first } else if top != first { unwrap = false; break }
        }
        let cut = unwrap ? (top?.utf8.count ?? 0) + 1 : 0
        if unwrap, let top {
            name = String(top)
        } else {
            let base = url.lastPathComponent
            name = base.lowercased().hasSuffix(".zip") ? String(base.dropLast(4)) : base
        }

        var items: [String: Item] = [:]
        items.reserveCapacity(raws.count)
        var linkRaws: [(path: String, raw: Raw)] = []
        var fileRaws: [(path: String, raw: Raw)] = []
        var totalBytes: Int64 = 0
        for raw in raws {
            let path = String(Substring(raw.path.utf8.dropFirst(cut)))
            guard items.updateValue(raw.item, forKey: path) == nil else {
                throw DropArchiveError.corrupt("it holds \(path) twice")
            }
            if raw.isLink {
                linkRaws.append((path, raw))
            } else {
                totalBytes += Int64(raw.item.size)
                fileRaws.append((path, raw))
            }
        }
        guard totalBytes <= DropArchive.maxBytes else { throw DropArchiveError.tooLarge(totalBytes) }
        // A file that is also another file's folder could not be unpacked.
        for path in items.keys {
            var dir = path[...]
            while let slash = dir.lastIndex(of: "/") {
                dir = dir[..<slash]
                if items[String(dir)] != nil { throw DropArchiveError.corrupt("\(dir) is both a file and a folder") }
            }
        }
        self.items = items

        var entries = fileRaws.map {
            DropEntry(path: $0.path, size: Int64($0.raw.item.size), executable: $0.raw.executable, linkTarget: nil)
        }
        for (path, raw) in linkRaws {
            guard raw.item.size <= 4096 else { throw DropArchiveError.corrupt("the link \(path) is too long") }
            let target = try Self.extract(raw.item, path: path, from: archive)
            guard let text = String(data: target, encoding: .utf8), !text.isEmpty, !text.contains("\0") else {
                throw DropArchiveError.corrupt("the link \(path) has no target")
            }
            entries.append(DropEntry(path: path, size: 0, executable: false, linkTarget: text))
        }
        self.entries = entries.sorted { byteOrder($0.path, $1.path) }
    }

    func data(_ path: String) throws -> Data {
        guard let item = items[path] else { throw DropArchiveError.unreadable("\(path) is not in the zip") }
        return try Self.extract(item, path: path, from: archive)
    }

    private static func extract(_ item: Item, path: String, from archive: Data) throws -> Data {
        // The local header's own sizes may be zero (a data descriptor follows the data); only its
        // name and extra lengths are needed to find where the data starts.
        let start: Int = try archive.withUnsafeBytes { buf in
            let at = item.headerOffset
            guard at + 30 <= buf.count,
                  buf.loadUnaligned(fromByteOffset: at, as: UInt32.self).littleEndian == 0x0403_4B50 else {
                throw DropArchiveError.corrupt("the entry for \(path) is missing")
            }
            let nameLen = Int(buf.loadUnaligned(fromByteOffset: at + 26, as: UInt16.self).littleEndian)
            let extraLen = Int(buf.loadUnaligned(fromByteOffset: at + 28, as: UInt16.self).littleEndian)
            return at + 30 + nameLen + extraLen
        }
        guard start + item.compressedSize <= archive.count else {
            throw DropArchiveError.corrupt("\(path) is cut short")
        }
        let source = archive[archive.startIndex + start ..< archive.startIndex + start + item.compressedSize]

        let out: Data
        if item.method == 0 {
            out = Data(source)
        } else if item.size == 0 {
            out = Data()
        } else {
            var buffer = Data(count: item.size)
            let written = buffer.withUnsafeMutableBytes { dst in
                source.withUnsafeBytes { src in
                    // COMPRESSION_ZLIB is raw DEFLATE, exactly what zip's method 8 stores.
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, item.size,
                                              src.bindMemory(to: UInt8.self).baseAddress!, src.count, nil,
                                              COMPRESSION_ZLIB)
                }
            }
            guard written == item.size else { throw DropArchiveError.corrupt("\(path) does not unpack") }
            out = buffer
        }
        guard CRC32.checksum(out) == item.crc else { throw DropArchiveError.corrupt("\(path) fails its checksum") }
        return out
    }
}

// MARK: - Packing

enum DropArchive {
    static let maxBytes: Int64 = 1 << 30
    static let maxEntries = 100_000

    /// Packs the given files of `tree` into a gzipped tar at `to` (created or overwritten), as
    /// `servera up` does: regular files and symlinks, sorted by path, with `stripPrefix` taken off
    /// the front (files not under it are skipped). Modes are normalized (0755 executables, 0644
    /// other files, 0777 symlinks as `servera up` writes them), owners are 0 and unnamed and the
    /// mtime is the epoch, so the same files always make the same archive. Streams one file at a
    /// time. Returns the archive's size and lowercase hex SHA-256.
    static func pack(_ tree: any DropTree, files: [String], stripPrefix: String = "", to: URL,
                     progress: (Double) -> Void = { _ in }) throws -> (bytes: Int64, sha256: String) {
        let prefix = stripPrefix.isEmpty || stripPrefix.hasSuffix("/") ? stripPrefix : stripPrefix + "/"
        let byPath = Dictionary(tree.entries.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })

        var chosen: [(name: String, entry: DropEntry)] = []
        var seen = Set<String>()
        for path in files where path.hasPrefix(prefix) && seen.insert(path).inserted {
            let name = String(path.dropFirst(prefix.count))
            guard !name.isEmpty else { continue }
            guard let entry = byPath[path] else { throw DropArchiveError.unreadable("\(path) is not in it") }
            chosen.append((name, entry))
        }
        guard !chosen.isEmpty else { throw DropArchiveError.unreadable("there are no files to send") }
        chosen.sort { byteOrder($0.name, $1.name) }

        let totalInput = max(1, chosen.reduce(Int64(0)) { $0 + $1.entry.size })
        var done: Int64 = 0
        progress(0)

        let archive = try TarGz(url: to)
        var finished = false
        defer { if !finished { archive.abandon() } }

        for (name, entry) in chosen {
            if let target = entry.linkTarget {
                try archive.add(name, link: target)
                continue
            }
            let contents = try tree.data(entry.path)
            // The size written is what was read: a file that changed since the walk stays consistent.
            try archive.begin(name, size: Int64(contents.count), executable: entry.executable)
            let chunk = 1 << 20
            var offset = 0
            while offset < contents.count {
                let end = min(offset + chunk, contents.count)
                try contents[(contents.startIndex + offset)..<(contents.startIndex + end)].withUnsafeBytes { try archive.write($0) }
                done += Int64(end - offset)
                offset = end
                progress(min(1, Double(done) / Double(totalInput)))
            }
            try archive.end()
        }
        let result = try archive.finish()
        finished = true
        progress(1)
        return result
    }
}
