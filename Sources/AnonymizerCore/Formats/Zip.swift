import CArchive
import Compression
import Foundation

/// A small ZIP reader and writer. Office files are ZIPs, and they need their parts in the original order.
struct ZipArchive {
    struct Entry { var name: String; var method: Int; var flags: Int; var crc: UInt32; var packed: Int; var size: Int; var offset: Int; var external: UInt32; var time: UInt32; var isEncrypted: Bool { flags & 1 != 0 }; var isFolder: Bool { name.hasSuffix("/") } }
    let entries: [Entry]
    private let bytes: Data

    init(_ data: Data, name: String) throws {
        bytes = data.startIndex == 0 ? data : Data(data)
        let b = bytes, n = b.count
        func u16(_ i: Int) -> Int { i + 1 < n ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        func u64(_ i: Int) -> Int { u32(i) | (u32(i + 4) & 0x7FFFFFFF) << 32 }
        var end = -1, i = n - 22
        while i >= max(0, n - 66000) { if u32(i) == 0x06054B50 { end = i; break }; i -= 1 }
        guard end >= 0 else { throw AnonymizerError.unreadable(name) }
        var count = u16(end + 10), at = u32(end + 16)
        if end >= 20, u32(end - 20) == 0x07064B50 { let z = u64(end - 12); if z + 56 <= n, u32(z) == 0x06064B50 { count = u64(z + 32); at = u64(z + 48) } }
        var list: [Entry] = []; list.reserveCapacity(min(count, 100_000))
        while at + 46 <= n, u32(at) == 0x02014B50, list.count < count {
            let nameLength = u16(at + 28), extra = u16(at + 30), comment = u16(at + 32), flags = u16(at + 8)
            guard at + 46 + nameLength <= n else { break }
            let raw = b[(at + 46)..<(at + 46 + nameLength)]
            let entryName = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .windowsCP1252) ?? "file"
            var packed = u32(at + 20), size = u32(at + 24), offset = u32(at + 42), e = at + 46 + nameLength; let extraEnd = min(e + extra, n)
            while e + 4 <= extraEnd { let id = u16(e), len = u16(e + 2); if id == 1 { var p = e + 4; if size == 0xFFFFFFFF { size = u64(p); p += 8 }; if packed == 0xFFFFFFFF { packed = u64(p); p += 8 }; if offset == 0xFFFFFFFF { offset = u64(p) } }; e += 4 + len }
            list.append(Entry(name: entryName, method: u16(at + 10), flags: flags, crc: UInt32(u32(at + 16)), packed: packed, size: size, offset: offset, external: UInt32(u32(at + 38)), time: UInt32(u32(at + 12))))
            at += 46 + nameLength + extra + comment
        }
        entries = list
        // A small file that unpacks to gigabytes is an attack, not a document.
        let total = list.reduce(0) { $0 + $1.size }
        guard total < 8_000_000_000, total < 200_000_000 || total / max(n, 1) < 1000 else { throw AnonymizerError.tooLarge(name) }
    }

    func data(of e: Entry) throws -> Data {
        let n = bytes.count
        guard e.offset + 30 <= n else { throw AnonymizerError.unreadable(e.name) }
        let start = e.offset + 30 + Int(bytes[e.offset + 26]) + Int(bytes[e.offset + 27]) << 8 + Int(bytes[e.offset + 28]) + Int(bytes[e.offset + 29]) << 8
        guard start + e.packed <= n else { throw AnonymizerError.unreadable(e.name) }
        let raw = bytes[start..<(start + e.packed)]
        switch e.method {
        case 0: return Data(raw)
        case 8: guard let d = Self.inflate(raw, size: e.size) else { throw AnonymizerError.unreadable(e.name) }; return d
        default: throw AnonymizerError.unreadable(e.name)
        }
    }

    static func inflate(_ data: Data, size: Int) -> Data? {
        guard size > 0 else { return Data() }
        var out = Data(count: size)
        let n = out.withUnsafeMutableBytes { o in data.withUnsafeBytes { i in compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, size, i.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB) } }
        return n == size ? out : openEnded(data, size)
    }
    /// PowerPoint writes streams without an end mark; everything is there all the same.
    private static func openEnded(_ data: Data, _ size: Int) -> Data? {
        var out = Data(count: size)
        let isComplete = out.withUnsafeMutableBytes { o in data.withUnsafeBytes { i in
            let to = o.bindMemory(to: UInt8.self).baseAddress!, from = i.bindMemory(to: UInt8.self).baseAddress!
            var s = compression_stream(dst_ptr: to, dst_size: size, src_ptr: from, src_size: data.count, state: nil)
            guard compression_stream_init(&s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return false }; defer { compression_stream_destroy(&s) }
            s.dst_ptr = to; s.dst_size = size; s.src_ptr = from; s.src_size = data.count
            while s.dst_size > 0 { let left = s.dst_size, unread = s.src_size; guard compression_stream_process(&s, 0) != COMPRESSION_STATUS_ERROR, s.dst_size < left || s.src_size < unread else { break } }
            return s.dst_size == 0
        } }
        return isComplete ? out : nil
    }
    static func deflate(_ data: Data) -> Data? {
        guard data.count > 64 else { return nil }
        var out = Data(count: data.count)
        let n = out.withUnsafeMutableBytes { o in data.withUnsafeBytes { i in compression_encode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, data.count, i.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB) } }
        return n > 0 && n < data.count ? out.prefix(n) : nil
    }

    /// As small as it gets, if it is not longer than `room`. `window`: 15 with zlib's own head and end, -15 without.
    static func tight(_ data: Data, room: Int, window: Int32) -> Data? {
        var out = Data(count: room); let n = out.withUnsafeMutableBytes { o in data.withUnsafeBytes { i in pack_tightly(i.bindMemory(to: UInt8.self).baseAddress, data.count, o.bindMemory(to: UInt8.self).baseAddress, room, window) } }; return n > 0 ? out.prefix(n) : nil
    }
    /// The same archive, exactly `size` bytes long. Excel opens no file in which an attached document has something behind its end, so the gap becomes the comment of the archive.
    /// That holds 65,535 letters; a longer one becomes a part of its own.
    static func filled(_ data: Data, to size: Int) throws -> Data? {
        var d = data; let zip = try ZipArchive(data, name: "")
        func again(tight: Bool, filler: Int?) throws -> Data {
            var w = Writer(); for e in zip.entries where e.name != "docProps/fill.xml" { w.add(e.name, try zip.data(of: e), store: e.method == 0, external: e.external, tight: tight) }
            if let filler { w.add("docProps/fill.xml", Data("<fill/>".utf8) + Data(repeating: 0x20, count: filler), store: true) }; return w.finish()
        }
        let isTight = d.count > size; if isTight { d = try again(tight: true, filler: nil) }
        if size - d.count > 65_535 { d = try again(tight: isTight, filler: 0); guard d.count <= size else { return nil }; d = try again(tight: isTight, filler: size - d.count) }
        let gap = size - d.count; guard gap >= 0, gap <= 65_535, d.suffix(22).starts(with: [0x50, 0x4B, 5, 6]) else { return nil }; return gap == 0 ? d : d.dropLast(2) + Data([UInt8(gap & 255), UInt8(gap >> 8)]) + Data(repeating: 0x20, count: gap)
    }

    private static let crcTable: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 } }
    static func crc32(_ data: Data) -> UInt32 { ~data.withUnsafeBytes { p in crcTable.withUnsafeBufferPointer { t in p.reduce(~UInt32(0)) { t[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) } } } }

    /// Writes a new archive. Dates are neutral, and extra fields (user IDs, access times) are gone.
    struct Writer {
        private var out = Data(), directory = Data(), count = 0
        mutating func add(_ name: String, _ data: Data, store: Bool = false, external: UInt32 = 0, tight: Bool = false) {
            let packed = store ? nil : tight && data.count > 64 ? ZipArchive.tight(data, room: data.count, window: -15) : ZipArchive.deflate(data), body = packed ?? data, raw = Data(name.utf8), offset = out.count
            var h = Data(); func p16(_ d: inout Data, _ v: Int) { d.append(UInt8(v & 255)); d.append(UInt8(v >> 8 & 255)) }; func p32(_ d: inout Data, _ v: Int) { p16(&d, v & 0xFFFF); p16(&d, v >> 16 & 0xFFFF) }
            let flags = raw.allSatisfy { $0 < 128 } ? 0 : 0x0800, crc = Int(ZipArchive.crc32(data)), date = 0x21 // 1 January 1980
            func common(_ d: inout Data) { p16(&d, 20); p16(&d, flags); p16(&d, packed == nil ? 0 : 8); p16(&d, 0); p16(&d, date); p32(&d, crc); p32(&d, body.count); p32(&d, data.count); p16(&d, raw.count); p16(&d, 0) }
            p32(&h, 0x04034B50); common(&h); out += h; out += raw; out += body
            var c = Data(); p32(&c, 0x02014B50); p16(&c, external > 0xFFFF ? 0x0314 : 20); common(&c); p16(&c, 0); p16(&c, 0); p16(&c, 0); p32(&c, Int(external)); p32(&c, offset); directory += c; directory += raw; count += 1
        }
        func finish() -> Data {
            var d = out + directory; func p16(_ v: Int) { d.append(UInt8(v & 255)); d.append(UInt8(v >> 8 & 255)) }; func p32(_ v: Int) { p16(v & 0xFFFF); p16(v >> 16 & 0xFFFF) }
            p32(0x06054B50); p16(0); p16(0); p16(min(count, 0xFFFF)); p16(min(count, 0xFFFF)); p32(directory.count); p32(out.count); p16(0); return d
        }
    }
}
