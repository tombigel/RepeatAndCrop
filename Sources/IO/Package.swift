// Project packages (spec/SPEC.md §4): a ZIP holding project.json and artwork files.
// A small reader and writer of our own: stored and deflated entries only, every rule
// of §4 step 2 checked before anything is used. Never throws past `read`'s error.

import Compression
import Foundation

enum ProjectPackage {
    static let maxEntries = 1_000
    static let maxProjectBytes = 10 * 1024 * 1024
    static let maxTotalBytes = 1024 * 1024 * 1024

    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    /// True when the bytes start like a ZIP (`PK\x03\x04`).
    static func isPackage(_ data: Data) -> Bool {
        data.starts(with: [0x50, 0x4B, 0x03, 0x04])
    }

    /// The project and every entry's bytes, or a Failure naming the broken rule.
    static func read(_ data: Data) throws -> (project: Project, entries: [String: Data]) {
        let entries = try entries(of: data)
        guard let json = entries["project.json"] else { throw Failure(message: "the package has no project.json") }
        let project = try Project.decode(json)
        return (project, entries)
    }

    // MARK: Reading

    private struct Central {
        var name: String
        var flags: UInt16
        var method: UInt16
        var crc: UInt32
        var compressed: Int
        var size: Int
        var offset: Int
    }

    static func entries(of data: Data) throws -> [String: Data] {
        let b = [UInt8](data)
        func u16(_ o: Int) -> Int { o + 2 <= b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : -1 }
        func u32(_ o: Int) -> Int { o + 4 <= b.count ? u16(o) | u16(o + 2) << 16 : -1 }
        func fail(_ m: String) -> Failure { Failure(message: "the package can't be read: \(m)") }

        // End of central directory: the last "PK\x05\x06" within 64 KB + 22 of the end.
        guard b.count >= 22 else { throw fail("too short") }
        var eocd = -1
        var i = b.count - 22
        let stop = max(0, b.count - 22 - 65_535)
        while i >= stop {
            if b[i] == 0x50 && b[i + 1] == 0x4B && b[i + 2] == 0x05 && b[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw fail("no ZIP directory") }
        let count = u16(eocd + 10)
        let dirSize = u32(eocd + 12), dirOffset = u32(eocd + 16)
        guard count >= 0, count <= maxEntries else { throw fail("more than \(maxEntries) entries") }
        guard dirOffset >= 0, dirSize >= 0, dirOffset + dirSize <= eocd else { throw fail("a damaged directory") }

        var central: [Central] = []
        var names = Set<String>()
        var total = 0
        var p = dirOffset
        for _ in 0..<count {
            guard u32(p) == 0x0201_4B50 else { throw fail("a damaged directory entry") }
            let flags = UInt16(u16(p + 8)), method = UInt16(u16(p + 10))
            let crc = UInt32(truncatingIfNeeded: u32(p + 16))
            let compressed = u32(p + 20), size = u32(p + 24)
            let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32)
            let offset = u32(p + 42)
            guard nameLen > 0, p + 46 + nameLen <= b.count else { throw fail("an entry with no name") }
            guard let name = String(bytes: b[(p + 46)..<(p + 46 + nameLen)], encoding: .utf8) else { throw fail("a name that isn't UTF-8") }
            let segments = name.split(separator: "/", omittingEmptySubsequences: false)
            if name.hasPrefix("/") || name.contains("\\") || name.contains(":") || name.contains("\0") || segments.contains("..") {
                throw fail("an unsafe entry name '\(name)'")
            }
            guard names.insert(name).inserted else { throw fail("the entry '\(name)' twice") }
            if flags & 1 != 0 { throw fail("an encrypted entry") }
            guard method == 0 || method == 8 else { throw fail("an unsupported compression method") }
            guard compressed != 0xFFFF_FFFF, size != 0xFFFF_FFFF, offset != 0xFFFF_FFFF else { throw fail("ZIP64 isn't supported") }
            let limit = name == "project.json" ? maxProjectBytes : ArtworkLimits.maxFileBytes
            guard size <= limit else { throw fail("'\(name)' is too large") }
            total += size
            guard total <= maxTotalBytes else { throw fail("more than 1 GB in total") }
            if !name.hasSuffix("/") {
                central.append(Central(name: name, flags: flags, method: method, crc: crc, compressed: compressed, size: size, offset: offset))
            }
            p += 46 + nameLen + extraLen + commentLen
        }

        var out: [String: Data] = [:]
        for e in central {
            guard u32(e.offset) == 0x0403_4B50 else { throw fail("a damaged entry") }
            // The local header must agree with the central directory: no encryption, same method.
            guard u16(e.offset + 6) & 1 == 0, UInt16(u16(e.offset + 8)) == e.method else { throw fail("'\(e.name)' has a local header that disagrees") }
            let start = e.offset + 30 + u16(e.offset + 26) + u16(e.offset + 28)
            guard start >= 0, start + e.compressed <= b.count else { throw fail("an entry past the end") }
            let raw = Data(b[start..<(start + e.compressed)])
            let bytes: Data
            if e.method == 0 {
                guard e.compressed == e.size else { throw fail("'\(e.name)' has the wrong size") }
                bytes = raw
            } else {
                guard let inflated = inflate(raw, expected: e.size) else { throw fail("'\(e.name)' doesn't inflate to its stated size") }
                bytes = inflated
            }
            guard CRC32.of(bytes) == e.crc else { throw fail("'\(e.name)' is damaged (CRC)") }
            out[e.name] = bytes
        }
        return out
    }

    /// Raw deflate to exactly `expected` bytes; nil when it inflates to more or fewer.
    private static func inflate(_ raw: Data, expected: Int) -> Data? {
        if expected == 0 { return raw.isEmpty || raw == Data([0x03, 0x00]) ? Data() : nil }
        let capacity = expected + 1
        var out = Data(count: capacity)
        let n = out.withUnsafeMutableBytes { dst in
            raw.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          src.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n == expected else { return nil }
        return out.prefix(n)
    }

    // MARK: Writing

    /// A package: project.json first, then each entry stored as is (§4 step 1).
    static func write(project: Project, entries: [(name: String, data: Data)]) -> Data {
        var files: [(String, Data)] = [("project.json", CLI.json(project))]
        files += entries.map { ($0.name, $0.data) }
        var out = Data()
        var directory = Data()
        func le16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(truncatingIfNeeded: v).littleEndian) { Data($0) } }
        func le32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(truncatingIfNeeded: v).littleEndian) { Data($0) } }
        let flags = 0x0800 // UTF-8 names
        let time = 0, date = (2026 - 1980) << 9 | 1 << 5 | 1
        for (name, data) in files {
            let nameBytes = Data(name.utf8)
            let crc = Int(CRC32.of(data))
            let offset = out.count
            out += le32(0x0403_4B50) + le16(20) + le16(flags) + le16(0) + le16(time) + le16(date)
            out += le32(crc) + le32(data.count) + le32(data.count) + le16(nameBytes.count) + le16(0) + nameBytes + data
            directory += le32(0x0201_4B50) + le16(20) + le16(20) + le16(flags) + le16(0) + le16(time) + le16(date)
            directory += le32(crc) + le32(data.count) + le32(data.count) + le16(nameBytes.count) + le16(0) + le16(0)
            directory += le16(0) + le16(0) + le32(0) + le32(offset) + nameBytes
        }
        let dirOffset = out.count
        out += directory
        out += le32(0x0605_4B50) + le16(0) + le16(0) + le16(files.count) + le16(files.count)
        out += le32(directory.count) + le32(dirOffset) + le16(0)
        return out
    }

    /// The project with every artwork that has bytes stored as an `artwork/` entry, and those entries.
    static func embed(_ project: Project, bytes: (Project.Artwork) -> Data?, isLinked: (Project.Artwork) -> Bool) -> (Project, [(name: String, data: Data)]) {
        var p = project
        var entries: [(name: String, data: Data)] = []
        var used = Set<String>()
        for i in p.artwork.indices {
            let art = p.artwork[i]
            if isLinked(art) { continue }
            guard let data = bytes(art) else { continue }
            let ext = Project.Artwork.mimeType(of: data).map(fileExtension) ?? "bin"
            // Entry names the reader accepts: letters, digits, space and . _ - ( ) only.
            var base = String(String.UnicodeScalarView(art.name.unicodeScalars.map { c in
                CharacterSet.alphanumerics.contains(c) || " ._-()".unicodeScalars.contains(c) ? c : "-"
            }).prefix(120))
            if base.isEmpty || base.hasPrefix(".") { base = art.id }
            if !base.lowercased().hasSuffix(".\(ext)") { base += ".\(ext)" }
            var name = "artwork/\(base)"
            var n = 2
            while used.contains(name) { name = "artwork/\(n)-\(base)"; n += 1 }
            used.insert(name)
            entries.append((name, data))
            p.artwork[i].source = .init(path: name, page: art.source.page, data: nil, type: nil)
        }
        return (p, entries)
    }

    private static func fileExtension(_ mime: String) -> String {
        switch mime {
        case "image/jpeg": return "jpg"
        case "image/png": return "png"
        case "application/pdf": return "pdf"
        case "image/svg+xml": return "svg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/bmp": return "bmp"
        default: return "bin"
        }
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func of(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { buf in
            for byte in buf { c = table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFF_FFFF
    }
}
