import Compression
import CryptoKit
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

// MARK: - CRC-32

/// CRC-32 (IEEE 802.3), the checksum zip and gzip both carry. Slicing by eight keeps a 1 GB zip's
/// check well under the time it takes to inflate it.
struct CRC32 {
    private var state: UInt32 = 0xFFFF_FFFF

    var value: UInt32 { ~state }

    /// Eight 256-entry tables: table 0 is the classic byte-at-a-time one, table k advances a byte
    /// that sits k bytes further back.
    private static let tables: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 8 * 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
            t[i] = c
        }
        for i in 0..<256 {
            for k in 1..<8 {
                let prev = t[(k - 1) * 256 + i]
                t[k * 256 + i] = t[Int(prev & 0xFF)] ^ (prev >> 8)
            }
        }
        return t
    }()

    mutating func update(_ bytes: UnsafeRawBufferPointer) {
        guard var p = bytes.baseAddress, !bytes.isEmpty else { return }
        var n = bytes.count
        var c = state
        Self.tables.withUnsafeBufferPointer { t in
            while n >= 8 {
                let lo = c ^ p.loadUnaligned(as: UInt32.self).littleEndian
                let hi = p.loadUnaligned(fromByteOffset: 4, as: UInt32.self).littleEndian
                c = t[7 * 256 + Int(lo & 0xFF)] ^ t[6 * 256 + Int((lo >> 8) & 0xFF)]
                    ^ t[5 * 256 + Int((lo >> 16) & 0xFF)] ^ t[4 * 256 + Int(lo >> 24)]
                    ^ t[3 * 256 + Int(hi & 0xFF)] ^ t[2 * 256 + Int((hi >> 8) & 0xFF)]
                    ^ t[1 * 256 + Int((hi >> 16) & 0xFF)] ^ t[Int(hi >> 24)]
                p += 8
                n -= 8
            }
            while n > 0 {
                c = t[Int((c ^ UInt32(p.load(as: UInt8.self))) & 0xFF)] ^ (c >> 8)
                p += 1
                n -= 1
            }
        }
        state = c
    }

    mutating func update(_ data: Data) {
        data.withUnsafeBytes { update($0) }
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc = CRC32()
        crc.update(data)
        return crc.value
    }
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

        let gzip = try GzipFileWriter(url: to)
        var finished = false
        defer { if !finished { gzip.abandon() } }

        let zeros = [UInt8](repeating: 0, count: 1024)
        for (name, entry) in chosen {
            if let target = entry.linkTarget {
                try writeHeader(name: name, link: target, size: 0, mode: 0o777, to: gzip)
                continue
            }
            let contents = try tree.data(entry.path)
            // The size written is what was read: a file that changed since the walk stays consistent.
            try writeHeader(name: name, link: nil, size: Int64(contents.count),
                            mode: entry.executable ? 0o755 : 0o644, to: gzip)
            let chunk = 1 << 20
            var offset = 0
            while offset < contents.count {
                let end = min(offset + chunk, contents.count)
                try contents[(contents.startIndex + offset)..<(contents.startIndex + end)].withUnsafeBytes {
                    try gzip.write($0)
                }
                done += Int64(end - offset)
                offset = end
                progress(min(1, Double(done) / Double(totalInput)))
            }
            let pad = (512 - contents.count % 512) % 512
            if pad > 0 { try zeros.withUnsafeBytes { try gzip.write(UnsafeRawBufferPointer(rebasing: $0[0..<pad])) } }
        }
        // Two empty blocks end a tar.
        try zeros.withUnsafeBytes { try gzip.write($0) }
        let result = try gzip.finish()
        finished = true
        progress(1)
        return result
    }

    // MARK: tar

    private static func writeHeader(name: String, link: String?, size: Int64, mode: Int,
                                     to gzip: GzipFileWriter) throws {
        let nameBytes = Array(name.utf8)
        let linkBytes = link.map { Array($0.utf8) } ?? []
        let ascii = { (b: [UInt8]) in b.allSatisfy { $0 < 0x80 } }

        // ustar holds a name up to 100 bytes, or 255 split at a "/" into prefix and name. Anything
        // longer, or not ASCII, goes into a PAX record that readers prefer over the header's fields.
        var pax: [(String, [UInt8])] = []
        var headerName = nameBytes
        var headerPrefix: [UInt8] = []
        if !ascii(nameBytes) {
            pax.append(("path", nameBytes))
        } else if nameBytes.count > 100 {
            if let split = ustarSplit(nameBytes) {
                headerPrefix = Array(nameBytes[..<split])
                headerName = Array(nameBytes[(split + 1)...])
            } else {
                pax.append(("path", nameBytes))
            }
        }
        if !pax.isEmpty { headerName = Array(nameBytes.suffix(100)) }
        if linkBytes.count > 100 || !ascii(linkBytes) { pax.append(("linkpath", linkBytes)) }
        if size > 0o77777777777 { pax.append(("size", Array(String(size).utf8))) }

        if !pax.isEmpty {
            var records: [UInt8] = []
            for (key, value) in pax { records += paxRecord(key, value) }
            let base = (name as NSString).lastPathComponent
            let paxName = Array(("PaxHeaders.0/" + base).utf8.prefix(100))
            try gzip.write(header(name: paxName, prefix: [], link: [], size: Int64(records.count),
                                  mode: 0o644, type: UInt8(ascii: "x")))
            try gzip.write(records + [UInt8](repeating: 0, count: (512 - records.count % 512) % 512))
        }
        try gzip.write(header(name: headerName, prefix: headerPrefix, link: Array(linkBytes.prefix(100)),
                              size: link == nil ? min(size, 0o77777777777) : 0, mode: mode,
                              type: link == nil ? UInt8(ascii: "0") : UInt8(ascii: "2")))
    }

    /// The index of a "/" that splits a name into a ustar prefix (≤ 155 bytes) and name (≤ 100).
    private static func ustarSplit(_ name: [UInt8]) -> Int? {
        guard name.count <= 256 else { return nil }
        for i in name.indices where name[i] == UInt8(ascii: "/") {
            if i > 155 { return nil }
            if i > 0 && name.count - i - 1 <= 100 && name.count - i - 1 > 0 { return i }
        }
        return nil
    }

    /// "<length> <key>=<value>\n", where the length counts its own digits.
    private static func paxRecord(_ key: String, _ value: [UInt8]) -> [UInt8] {
        let body = 1 + key.utf8.count + 1 + value.count + 1
        var length = body + String(body).count
        if String(length).count != String(body).count { length = body + String(length).count }
        return Array("\(length) \(key)=".utf8) + value + [UInt8(ascii: "\n")]
    }

    private static func header(name: [UInt8], prefix: [UInt8], link: [UInt8], size: Int64, mode: Int,
                               type: UInt8) -> [UInt8] {
        var h = [UInt8](repeating: 0, count: 512)
        func put(_ bytes: [UInt8], at offset: Int, max: Int) {
            for (i, b) in bytes.prefix(max).enumerated() { h[offset + i] = b }
        }
        func octal(_ value: Int64, at offset: Int, width: Int) {
            // width - 1 zero-padded digits and a NUL, as Go and bsdtar write them.
            let digits = String(value, radix: 8)
            put(Array((String(repeating: "0", count: max(0, width - 1 - digits.count)) + digits).utf8),
                at: offset, max: width - 1)
        }
        put(name, at: 0, max: 100)
        octal(Int64(mode), at: 100, width: 8)
        octal(0, at: 108, width: 8)
        octal(0, at: 116, width: 8)
        octal(size, at: 124, width: 12)
        octal(0, at: 136, width: 12)
        h[156] = type
        put(link, at: 157, max: 100)
        put(Array("ustar\0".utf8), at: 257, max: 6)
        put(Array("00".utf8), at: 263, max: 2)
        put(prefix, at: 345, max: 155)
        // The checksum counts its own field as spaces.
        for i in 148..<156 { h[i] = UInt8(ascii: " ") }
        let sum = h.reduce(0) { $0 + Int($1) }
        let digits = String(sum, radix: 8)
        put(Array((String(repeating: "0", count: max(0, 6 - digits.count)) + digits).utf8), at: 148, max: 6)
        h[154] = 0
        h[155] = UInt8(ascii: " ")
        return h
    }
}

// MARK: - gzip

/// Writes a gzip file (RFC 1952) as bytes arrive: raw DEFLATE from the Compression framework
/// between gzip's own header and trailer, hashed with SHA-256 on the way to disk.
private final class GzipFileWriter {
    private let url: URL
    private let handle: FileHandle
    private let stream: UnsafeMutablePointer<compression_stream>
    private let outCapacity = 1 << 20
    private let out: UnsafeMutablePointer<UInt8>
    private var crc = CRC32()
    private var inputSize: UInt32 = 0
    private var hasher = SHA256()
    private var written: Int64 = 0
    private var closed = false

    init(url: URL) throws {
        self.url = url
        guard FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil) else {
            throw DropArchiveError.unreadable("the archive cannot be written")
        }
        handle = try FileHandle(forWritingTo: url)
        stream = .allocate(capacity: 1)
        out = .allocate(capacity: outCapacity)
        guard compression_stream_init(stream, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            // Every property is set, so deinit runs: mark it closed and free by hand.
            closed = true
            stream.deallocate()
            out.deallocate()
            try? handle.close()
            throw DropArchiveError.unreadable("the compressor cannot start")
        }
        stream.pointee.dst_ptr = out
        stream.pointee.dst_size = outCapacity
        // ID1 ID2, CM deflate, no flags, MTIME 0, XFL 0, OS unknown.
        try emit([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 255])
    }

    deinit {
        if !closed { release() }
    }

    func write(_ bytes: [UInt8]) throws {
        try bytes.withUnsafeBytes { try write($0) }
    }

    func write(_ bytes: UnsafeRawBufferPointer) throws {
        guard let base = bytes.baseAddress, !bytes.isEmpty else { return }
        crc.update(bytes)
        inputSize &+= UInt32(truncatingIfNeeded: bytes.count)
        stream.pointee.src_ptr = base.assumingMemoryBound(to: UInt8.self)
        stream.pointee.src_size = bytes.count
        while stream.pointee.src_size > 0 {
            guard compression_stream_process(stream, 0) == COMPRESSION_STATUS_OK else {
                throw DropArchiveError.unreadable("the compressor failed")
            }
            if stream.pointee.dst_size == 0 { try drain() }
        }
    }

    /// Ends the stream, writes the trailer and closes the file.
    func finish() throws -> (bytes: Int64, sha256: String) {
        stream.pointee.src_size = 0
        while true {
            let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
            guard status != COMPRESSION_STATUS_ERROR else { throw DropArchiveError.unreadable("the compressor failed") }
            if status == COMPRESSION_STATUS_END || stream.pointee.dst_size == 0 { try drain() }
            if status == COMPRESSION_STATUS_END { break }
        }
        let c = crc.value
        let n = inputSize
        try emit([UInt8(c & 0xFF), UInt8((c >> 8) & 0xFF), UInt8((c >> 16) & 0xFF), UInt8(c >> 24),
                  UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8(n >> 24)])
        try handle.synchronize()
        release()
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (written, hex)
    }

    /// Closes and removes a half-written archive.
    func abandon() {
        if !closed { release() }
        try? FileManager.default.removeItem(at: url)
    }

    private func drain() throws {
        let count = outCapacity - stream.pointee.dst_size
        if count > 0 { try emit(UnsafeRawBufferPointer(start: out, count: count)) }
        stream.pointee.dst_ptr = out
        stream.pointee.dst_size = outCapacity
    }

    private func emit(_ bytes: [UInt8]) throws {
        try bytes.withUnsafeBytes { try emit($0) }
    }

    private func emit(_ bytes: UnsafeRawBufferPointer) throws {
        hasher.update(bufferPointer: bytes)
        try handle.write(contentsOf: Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: bytes.baseAddress!),
                                          count: bytes.count, deallocator: .none))
        written += Int64(bytes.count)
    }

    private func release() {
        closed = true
        compression_stream_destroy(stream)
        stream.deallocate()
        out.deallocate()
        try? handle.close()
    }
}
