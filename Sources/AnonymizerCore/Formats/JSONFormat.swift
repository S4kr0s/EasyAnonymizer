import Foundation

/// JSON, JSON Lines, GeoJSON, notebooks. Works on tokens, so comments, order and number formats survive.
final class JSONFile: SplicedFile, @unchecked Sendable {
    private var columns: [String: Int] = [:]
    private var lineStarts: [Int] = [0]

    /// Quick check that the text really is JSON.
    static func looksLikeJSON(_ b: [UInt8]) -> Bool {
        guard let first = b.first(where: { $0 > 0x20 }) else { return false }
        return first == 0x7B || first == 0x5B
    }

    init(_ buffer: TextBuffer) {
        super.init(); buffers = [buffer]
        let b = buffer.bytes; var i = 0
        for (n, c) in b.enumerated() where c == 0x0A { lineStarts.append(n + 1) }
        enum Box { case object(key: String?), array(key: String?) }
        var stack: [Box] = [], path: [String] = []
        func currentKey() -> String? { path.isEmpty ? nil : path.suffix(3).joined(separator: ".") }
        while i < b.count {
            let c = b[i]
            switch c {
            case 0x7B, 0x5B:
                if case .object(let k?)? = stack.last { path.append(k); stack.append(c == 0x7B ? .object(key: nil) : .array(key: k)) }
                else { path.append(""); stack.append(c == 0x7B ? .object(key: nil) : .array(key: nil)) }
                i += 1
            case 0x7D, 0x5D:
                if !stack.isEmpty { stack.removeLast(); path.removeLast() }
                if case .object? = stack.last { stack[stack.count - 1] = .object(key: nil) }
                i += 1
            case 0x2C: if case .object? = stack.last { stack[stack.count - 1] = .object(key: nil) }; i += 1
            case 0x22:
                var j = i + 1; while j < b.count, b[j] != 0x22 { j += b[j] == 0x5C ? 2 : 1 }
                let end = min(j, b.count), raw = (i + 1)..<end
                var k = end + 1; while k < b.count, b[k] <= 0x20 { k += 1 }
                let (text, map) = Self.decode(b, raw)
                if case .object(nil)? = stack.last, k < b.count, b[k] == 0x3A {
                    stack[stack.count - 1] = .object(key: text)
                    add(TextUnit(text, role: .identifier, flow: -1), UnitSource(buffer: 0, segments: [Segment(start: 0, count: text.utf16.count, raw: raw.lowerBound, rawEnd: raw.upperBound, map: map)], escape: .json))
                    i = k + 1; continue
                }
                value(text, raw, map, key: key(stack.last, path), number: false); i = end + 1
            case 0x2D, 0x30...0x39:
                var j = i + 1; while j < b.count, (b[j] >= 0x30 && b[j] <= 0x39) || [0x2B, 0x2D, 0x2E, 0x45, 0x65].contains(b[j]) { j += 1 }
                value(buffer.string(i..<j), i..<j, nil, key: key(stack.last, path), number: true); i = j
            case 0x2F where i + 1 < b.count && b[i + 1] == 0x2F:
                var j = i; while j < b.count, b[j] != 0x0A { j += 1 }
                comment(i..<j); i = j
            case 0x2F where i + 1 < b.count && b[i + 1] == 0x2A:
                let j = b.firstRange(of: [0x2A, 0x2F], from: i + 2) ?? b.count - 2
                comment(i..<min(j + 2, b.count)); i = min(j + 2, b.count)
            default: i += 1
            }
        }
        func key(_ top: Box?, _ path: [String]) -> String? {
            var parts = path.filter { !$0.isEmpty }
            switch top { case .object(let k?)?: parts.append(k); default: break }
            return parts.isEmpty ? nil : parts.suffix(3).joined(separator: ".")
        }
        func value(_ text: String, _ raw: Range<Int>, _ map: [Int32]?, key: String?, number: Bool) {
            guard !raw.isEmpty else { return }
            let last = key.map { $0.split(separator: ".").last.map(String.init) ?? $0 } ?? ""
            if !number, text.hasPrefix("data:image/") { return }        // picked up as an embedded picture
            if !number, last.hasPrefix("image/"), raw.count > 200 { addEmbedded(buffer: 0, range: raw, kind: String(last.dropFirst(6)).components(separatedBy: "+")[0]); return }
            let col = key.map { k -> Int in if let c = columns[k] { return c }; columns[k] = columns.count; return columns.count - 1 }
            var u = TextUnit(text, role: number ? .value : text.contains("\n") ? .prose : TextUnit.valueRole(text), key: key, flow: -1, column: col)
            u.isNumber = number
            add(u, UnitSource(buffer: 0, segments: [Segment(start: 0, count: text.utf16.count, raw: raw.lowerBound, rawEnd: raw.upperBound, map: map)], escape: .json))
        }
        func comment(_ r: Range<Int>) {
            let s = buffer.string(r); add(TextUnit(s, role: .prose, flow: -1), UnitSource(buffer: 0, segments: [Segment(start: 0, count: s.utf16.count, raw: r.lowerBound, rawEnd: r.upperBound)], escape: .none))
        }
        findEmbeddedImages(buffer: 0)
    }

    static func decode(_ b: [UInt8], _ r: Range<Int>) -> (String, [Int32]?) {
        guard b[r].contains(0x5C) else { return (b.withUnsafeBufferPointer { String(decoding: UnsafeBufferPointer(rebasing: $0[r]), as: UTF8.self) }, nil) }
        var out: [UInt16] = [], map: [Int32] = [], i = r.lowerBound
        func put(_ u: UInt16, _ at: Int) { out.append(u); map.append(Int32(at - r.lowerBound)) }
        while i < r.upperBound {
            let c = b[i]
            if c == 0x5C, i + 1 < r.upperBound {
                switch b[i + 1] {
                case 0x6E: put(10, i); case 0x74: put(9, i); case 0x72: put(13, i); case 0x62: put(8, i); case 0x66: put(12, i)
                case 0x75 where i + 5 < r.upperBound:
                    put(UInt16(String(decoding: b[(i + 2)..<(i + 6)], as: UTF8.self), radix: 16) ?? 0xFFFD, i); i += 6; continue
                default: put(UInt16(b[i + 1]), i)
                }
                i += 2
            } else {
                let n = c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4
                for u in String(decoding: b[i..<min(i + n, r.upperBound)], as: UTF8.self).utf16 { put(u, i) }
                i += n
            }
        }
        map.append(Int32(r.count)); return (String(decoding: out, as: UTF16.self), map)
    }

    override func location(unit: Int) -> String? {
        let raw = sources[unit].segments[0].raw; var lo = 0, hi = lineStarts.count
        while lo + 1 < hi { let m = (lo + hi) / 2; if lineStarts[m] <= raw { lo = m } else { hi = m } }
        let line = L("Line \(lo + 1)", "Zeile \(lo + 1)"); return units[unit].key.map { "\(line), \($0)" } ?? line
    }
}
