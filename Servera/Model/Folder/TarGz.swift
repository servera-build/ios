import Compression
import CryptoKit
import Darwin
import Foundation

/// Why a folder cannot be sent, in a sentence for the person who chose it.
struct FolderProblem: Error, LocalizedError, Equatable {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }

    /// How a folder gets here: from Finder, or out of the system's file chooser.
    #if os(macOS)
    static let give = "Drop"
    #else
    static let give = "Choose"
    #endif
}

/// Writes a gzipped tar as its files arrive, never more than a piece of one in memory. The apps are
/// sandboxed and may not run tar.
final class TarGz {
    private let gzip: GzipFileWriter
    /// What is still missing of the file that was begun, and how large it is.
    private var open: (size: Int64, left: Int64) = (0, 0)
    private static let zeros = [UInt8](repeating: 0, count: 1024)

    init(url: URL) throws { gzip = try GzipFileWriter(url: url) }

    /// A link, which has nothing in it.
    func add(_ name: String, link: String, modified: Int64 = 0) throws {
        try header(name: name, link: link, size: 0, mode: 0o777, modified: modified)
    }

    /// Begins a file: exactly `size` bytes follow in `write`, then `end`.
    func begin(_ name: String, size: Int64, executable: Bool, modified: Int64 = 0) throws {
        try header(name: name, link: nil, size: size, mode: executable ? 0o755 : 0o644, modified: modified)
        open = (size, size)
    }

    func write(_ bytes: UnsafeRawBufferPointer) throws {
        open.left -= Int64(bytes.count)
        try gzip.write(bytes)
    }

    func end() throws {
        precondition(open.left == 0, "a file in an archive has the size its header says")
        let pad = Int((512 - open.size % 512) % 512)
        if pad > 0 { try gzip.write(Array(Self.zeros[..<pad])) }
    }

    /// Two empty blocks end a tar. The archive's size and its SHA-256.
    func finish() throws -> (bytes: Int64, sha256: String) {
        try gzip.write(Self.zeros)
        return try gzip.finish()
    }

    /// Closes and removes a half-written archive.
    func abandon() { gzip.abandon() }

    // MARK: tar

    private func header(name: String, link: String?, size: Int64, mode: Int, modified: Int64) throws {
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
            if let split = Self.ustarSplit(nameBytes) {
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
            for (key, value) in pax { records += Self.paxRecord(key, value) }
            let base = (name as NSString).lastPathComponent
            let paxName = Array(("PaxHeaders.0/" + base).utf8.prefix(100))
            try gzip.write(Self.block(name: paxName, prefix: [], link: [], size: Int64(records.count),
                                  mode: 0o644, modified: modified, type: UInt8(ascii: "x")))
            try gzip.write(records + [UInt8](repeating: 0, count: (512 - records.count % 512) % 512))
        }
        try gzip.write(Self.block(name: headerName, prefix: headerPrefix, link: Array(linkBytes.prefix(100)),
                              size: link == nil ? min(size, 0o77777777777) : 0, mode: mode, modified: modified,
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

    private static func block(name: [UInt8], prefix: [UInt8], link: [UInt8], size: Int64, mode: Int, modified: Int64, type: UInt8) -> [UInt8] {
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
        octal(modified, at: 136, width: 12)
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
            throw FolderProblem("There is no room to pack it.")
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
            throw FolderProblem("It could not be packed.")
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
                throw FolderProblem("It could not be packed.")
            }
            if stream.pointee.dst_size == 0 { try drain() }
        }
    }

    /// Ends the stream, writes the trailer and closes the file.
    func finish() throws -> (bytes: Int64, sha256: String) {
        stream.pointee.src_size = 0
        while true {
            let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
            guard status != COMPRESSION_STATUS_ERROR else { throw FolderProblem("It could not be packed.") }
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
