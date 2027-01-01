import Foundation

/// The bytes of a text file as UTF-8, plus what is needed to write it back in its own encoding.
struct TextBuffer {
    var bytes: [UInt8]
    var encoding: String.Encoding = .utf8
    var bom: [UInt8] = []

    init(utf8 bytes: [UInt8]) { self.bytes = bytes }

    /// Returns nil when the data isn't text.
    init?(_ data: Data) {
        let raw = [UInt8](data)
        if raw.starts(with: [0xEF, 0xBB, 0xBF]) { let rest = Array(raw[3...]); guard Self.isValidUTF8(rest) else { return nil }; self.init(raw: rest, .utf8, [0xEF, 0xBB, 0xBF]); return }
        if raw.starts(with: [0xFF, 0xFE, 0, 0]) { guard let s = String(data: data.dropFirst(4), encoding: .utf32LittleEndian) else { return nil }; self.init(s, .utf32LittleEndian, [0xFF, 0xFE, 0, 0]); return }
        if raw.starts(with: [0xFF, 0xFE]) { guard let s = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) else { return nil }; self.init(s, .utf16LittleEndian, [0xFF, 0xFE]); return }
        if raw.starts(with: [0xFE, 0xFF]) { guard let s = String(data: data.dropFirst(2), encoding: .utf16BigEndian) else { return nil }; self.init(s, .utf16BigEndian, [0xFE, 0xFF]); return }
        let sample = raw.prefix(65536)
        let zeros = sample.reduce(0) { $0 + ($1 == 0 ? 1 : 0) }
        if zeros > 0 {
            // UTF-16 without a mark has a zero in every second byte of plain text.
            guard raw.count % 2 == 0, zeros > sample.count / 4 else { return nil }
            let odd = stride(from: 1, to: sample.count, by: 2).reduce(0) { $0 + (sample[$1] == 0 ? 1 : 0) }
            let enc: String.Encoding = odd > zeros / 2 ? .utf16LittleEndian : .utf16BigEndian
            guard odd > zeros * 9 / 10 || odd < zeros / 10, let s = String(data: data, encoding: enc), !s.unicodeScalars.prefix(4000).contains(where: { $0.value < 9 }) else { return nil }
            self.init(s, enc, []); return
        }
        let control = sample.reduce(0) { $0 + (($1 < 32 && $1 != 9 && $1 != 10 && $1 != 13 && $1 != 12 && $1 != 27) || $1 == 127 ? 1 : 0) }
        if Self.isValidUTF8(raw) { guard control * 50 <= sample.count else { return nil }; self.init(raw: raw, .utf8, []); return }
        guard control * 200 <= sample.count, let s = String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        // Old Western text is mostly ASCII; compressed data isn't.
        let high = sample.reduce(0) { $0 + ($1 >= 128 ? 1 : 0) }
        guard high * 4 <= sample.count else { return nil }
        self.init(s, .windowsCP1252, [])
    }

    private init(_ s: String, _ encoding: String.Encoding, _ bom: [UInt8]) { self.init(raw: Array(s.utf8), encoding, bom) }
    private init(raw: [UInt8], _ encoding: String.Encoding, _ bom: [UInt8]) { bytes = raw; self.encoding = encoding; self.bom = bom }

    private static func isValidUTF8(_ b: [UInt8]) -> Bool { b.withUnsafeBufferPointer { String(validating: $0, as: UTF8.self) != nil } }

    func data(_ new: [UInt8]) -> Data {
        if encoding == .utf8 { return Data(bom + new) }
        let s = String(decoding: new, as: UTF8.self)
        return Data(bom) + (s.data(using: encoding, allowLossyConversion: true) ?? Data(s.utf8))
    }

    func string(_ r: Range<Int>) -> String { bytes.withUnsafeBufferPointer { String(decoding: UnsafeBufferPointer(rebasing: $0[r]), as: UTF8.self) } }
}

/// How a replacement has to be written so the surrounding syntax stays valid.
enum Escape {
    case none, json, xml, csv(delimiter: UInt8, quoted: Bool), sql, rtf, iniLine, yaml(quote: UInt8), ical

    func encode(_ s: String) -> [UInt8] {
        switch self {
        case .none: return Array(s.utf8)
        case .iniLine: return Array(s.replacingOccurrences(of: "\n", with: " ").utf8)
        case .json:
            var out: [UInt8] = []
            for b in s.utf8 {
                switch b {
                case 0x22: out += [0x5C, 0x22]
                case 0x5C: out += [0x5C, 0x5C]
                case 0x0A: out += Array("\\n".utf8)
                case 0x0D: out += Array("\\r".utf8)
                case 0x09: out += Array("\\t".utf8)
                case 0..<0x20: out += Array(String(format: "\\u%04x", b).utf8)
                default: out.append(b)
                }
            }
            return out
        case .xml:
            return Array(s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;").utf8)
        case .csv(_, let quoted):
            return quoted ? Array(s.replacingOccurrences(of: "\"", with: "\"\"").utf8) : Array(s.utf8)
        case .sql: return Array(s.replacingOccurrences(of: "'", with: "''").utf8)
        case .yaml(let q):
            if q == 0x22 { return Array(s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n").utf8) }
            if q == 0x27 { return Array(s.replacingOccurrences(of: "'", with: "''").replacingOccurrences(of: "\n", with: " ").utf8) }
            return Array(s.replacingOccurrences(of: "\n", with: " ").utf8)
        case .ical:
            return Array(s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\n", with: "\\n").utf8)
        case .rtf:
            var out: [UInt8] = []
            for u in s.utf16 {
                switch u {
                case 0x5C, 0x7B, 0x7D: out += [0x5C, UInt8(u)]
                case 0x0A: out += Array("\\line ".utf8)
                case 0x20..<0x80: out.append(UInt8(u))
                default: out += Array("\\u\(Int16(bitPattern: u))?".utf8)
                }
            }
            return out
        }
    }
}

/// Links a stretch of unit text to the bytes it came from.
struct Segment {
    var start: Int, count: Int          // in the unit's text, UTF-16
    var raw: Int, rawEnd: Int           // in the buffer
    /// Byte position (from `raw`) of every UTF-16 position, plus the end. Only for text with escapes.
    var map: [Int32]?

    func rawOffset(_ offset: Int, in bytes: [UInt8]) -> Int {
        if let map { return raw + Int(map[min(max(offset, 0), map.count - 1)]) }
        if rawEnd - raw == count { return raw + offset }
        var i = raw, seen = 0
        while i < rawEnd, seen < offset {
            let b = bytes[i]
            if b < 0x80 { i += 1; seen += 1 } else if b < 0xE0 { i += 2; seen += 1 } else if b < 0xF0 { i += 3; seen += 1 } else { i += 4; seen += 2 }
        }
        return min(i, rawEnd)
    }
}

struct UnitSource { var buffer: Int; var segments: [Segment]; var escape: Escape }

struct Splice { var range: Range<Int>; var bytes: [UInt8] }

func apply(_ splices: [Splice], to bytes: [UInt8]) -> [UInt8] {
    guard !splices.isEmpty else { return bytes }
    // At the same place an insertion comes first, then what removes the most.
    let sorted = splices.sorted { ($0.range.lowerBound, $0.range.isEmpty ? 0 : 1, -$0.range.upperBound) < ($1.range.lowerBound, $1.range.isEmpty ? 0 : 1, -$1.range.upperBound) }
    var out: [UInt8] = []; out.reserveCapacity(bytes.count + 1024); var at = 0
    for s in sorted {
        guard s.range.lowerBound >= at else { continue }     // overlapping edits: the first one wins
        out += bytes[at..<s.range.lowerBound]; out += s.bytes; at = s.range.upperBound
    }
    out += bytes[at...]
    return out
}

/// Base for every format that can be changed in place: the app touches only the found characters, so
/// formatting, comments, key order and line endings stay exactly as they were.
class SplicedFile: OpenFile, @unchecked Sendable {
    var buffers: [TextBuffer] = []
    var sources: [UnitSource] = []
    /// Pictures written into the text as base64.
    struct EmbeddedSlot { var child: Int; var buffer: Int; var range: Range<Int> }
    var embedded: [EmbeddedSlot] = []
    /// Extra cuts that belong to a metadata item (for example a whole tag).
    var metadataSplices: [Int: [(buffer: Int, splice: Splice)]] = [:]

    func add(_ unit: TextUnit, _ source: UnitSource) { units.append(unit); sources.append(source) }

    /// Inside an old Office file the copy has to fit where the original was.
    var maxBytes: Int?

    /// - Parameter isShort: no replacement gets longer than what it replaces.
    func splices(_ edits: Edits, isShort: Bool = false) -> [[Splice]] {
        var out = [[Splice]](repeating: [], count: buffers.count)
        for (unit, list) in edits.texts where unit < sources.count {
            let source = sources[unit], bytes = buffers[source.buffer].bytes
            for edit in list {
                var replacement: [UInt8]? = source.escape.encode(edit.replacement)
                if units[unit].isNumber, Double(edit.replacement) == nil { replacement = Array("0".utf8) }
                let from = edit.range.location, to = edit.range.location + edit.range.length
                if isShort {
                    let room = source.segments.reduce(0) { n, seg in let a = max(from - seg.start, 0), b = min(to - seg.start, seg.count); return a < b ? n + seg.rawOffset(b, in: bytes) - seg.rawOffset(a, in: bytes) : n }
                    var new = edit.replacement; while let r = replacement, r.count > room, !new.isEmpty { new.removeLast(); replacement = source.escape.encode(new) }
                    if units[unit].isNumber, Double(new) == nil { replacement = Array("0".utf8) }
                }
                for seg in source.segments where seg.start < to && seg.start + seg.count > from {
                    let a = seg.rawOffset(max(from - seg.start, 0), in: bytes), b = seg.rawOffset(min(to - seg.start, seg.count), in: bytes)
                    out[source.buffer].append(Splice(range: a..<max(a, b), bytes: replacement ?? [])); replacement = nil
                }
            }
        }
        for m in edits.metadata { for item in metadataSplices[m] ?? [] { out[item.buffer].append(item.splice) } }
        for slot in embedded {
            guard let new = edits.children[slot.child], let data = try? new.data() else { continue }
            out[slot.buffer].append(Splice(range: slot.range, bytes: [UInt8](data.base64EncodedData())))
        }
        for v in edits.raw.sorted(by: { $0.utf8.count > $1.utf8.count }) {
            let new = Array(Edits.filler(v).utf8), forms = Set([v, v.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? v])
            for (i, b) in buffers.enumerated() { for form in forms { let f = Array(form.utf8); var at = 0
                while let hit = b.bytes.firstRange(of: f, from: at) { at = hit + f.count; let r = hit..<at; if !Edits.cutsNumber(f, in: b.bytes, at: hit), !out[i].contains(where: { $0.range.overlaps(r) }) { out[i].append(Splice(range: r, bytes: new)) } }
            } }
        }
        return out
    }

    func editedBuffers(_ edits: Edits, isShort: Bool = false) -> [Data] { zip(buffers, splices(edits, isShort: isShort)).map { $0.data(apply($1, to: $0.bytes)) } }

    override func write(_ edits: Edits) async throws -> FileOutput { 
        var d = editedBuffers(edits)[0]; if let maxBytes, d.count > maxBytes { d = editedBuffers(edits, isShort: true)[0] }; return FileOutput(d)
    }

    /// Finds `data:image/png;base64,…` anywhere in a buffer.
    func findEmbeddedImages(buffer index: Int) {
        let bytes = buffers[index].bytes, marker = Array("data:image/".utf8), b64 = Array(";base64,".utf8)
        var i = 0
        while let at = bytes.firstRange(of: marker, from: i) {
            i = at + marker.count
            guard let comma = bytes.firstRange(of: b64, from: i, limit: 80) else { continue }
            let kind = String(decoding: bytes[i..<comma], as: UTF8.self).components(separatedBy: CharacterSet(charactersIn: ";+")).first ?? "png"
            let start = comma + b64.count; var end = start
            while end < bytes.count, isBase64(bytes[end]) || bytes[end] == 0x0A || bytes[end] == 0x0D { end += 1 }
            while end > start, bytes[end - 1] == 0x0A || bytes[end - 1] == 0x0D { end -= 1 }
            addEmbedded(buffer: index, range: start..<end, kind: kind); i = max(end, i)
        }
    }

    @discardableResult func addEmbedded(buffer: Int, range: Range<Int>, kind: String) -> Bool {
        guard range.count > 60, let data = Data(base64Encoded: Data(buffers[buffer].bytes[range]), options: .ignoreUnknownCharacters), !data.isEmpty else { return false }
        embedded.append(EmbeddedSlot(child: children.count, buffer: buffer, range: range))
        children.append(ChildFile(name: L("Picture", "Bild") + " \(children.count + 1).\(kind == "jpeg" ? "jpg" : kind == "svg" ? "svg" : kind)", data: data))
        return true
    }
}

@inline(__always) func isBase64(_ b: UInt8) -> Bool { (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x2B || b == 0x2F || b == 0x3D }

extension Array where Element == UInt8 {
    /// Start of the next match at or after `from`; `limit` bounds how far to look.
    func firstRange(of needle: [UInt8], from: Int, limit: Int = .max) -> Int? {
        guard !needle.isEmpty, count - from >= needle.count else { return nil }
        let last = Swift.min(count - needle.count, limit == .max ? .max : from + limit)
        guard from <= last else { return nil }
        return withUnsafeBytes { hay in needle.withUnsafeBytes { n in
            memmem(hay.baseAddress! + from, last + n.count - from, n.baseAddress!, n.count).map { UnsafeRawPointer($0) - hay.baseAddress! }
        } }
    }
    func u16(_ i: Int) -> Int { i + 1 < count ? Int(self[i]) | Int(self[i + 1]) << 8 : 0 }
    func u32(_ i: Int) -> Int { i + 3 < count ? Int(self[i]) | Int(self[i + 1]) << 8 | Int(self[i + 2]) << 16 | Int(self[i + 3]) << 24 : 0 }
    func u64(_ i: Int) -> Int { Int(truncatingIfNeeded: UInt64(u32(i)) | UInt64(u32(i + 4)) << 32) }
}

/// Collects one unit's text from several stretches of a buffer.
struct UnitBuilder {
    private(set) var text = ""
    private(set) var segments: [Segment] = []
    private var length = 0
    var isEmpty: Bool { segments.isEmpty }

    mutating func append(_ s: String, raw: Range<Int>, map: [Int32]? = nil) {
        let n = s.utf16.count
        segments.append(Segment(start: length, count: n, raw: raw.lowerBound, rawEnd: raw.upperBound, map: map)); text += s; length += n
    }
    /// Text that stands for markup, such as a line break. It can't be replaced.
    mutating func appendVirtual(_ s: String) { text += s; length += s.utf16.count }
    mutating func reset() { text = ""; segments = []; length = 0 }
}
