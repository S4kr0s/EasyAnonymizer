import Foundation

/// Text, Markdown, logs, source code: one unit per line.
final class PlainTextFile: SplicedFile, @unchecked Sendable {
    init(_ buffer: TextBuffer, isCode: Bool) {
        super.init(); buffers = [buffer]
        var start = 0; let b = buffer.bytes
        func line(_ r: Range<Int>) {
            let s = buffer.string(r)
            add(TextUnit(s, role: isCode ? .code : .prose), UnitSource(buffer: 0, segments: [Segment(start: 0, count: s.utf16.count, raw: r.lowerBound, rawEnd: r.upperBound)], escape: .none))
        }
        for i in 0..<b.count where b[i] == 0x0A { line(start..<(i > start && b[i - 1] == 0x0D ? i - 1 : i)); start = i + 1 }
        if start < b.count { line(start..<b.count) }
        findEmbeddedImages(buffer: 0)
    }
    override func location(unit: Int) -> String? { L("Line \(unit + 1)", "Zeile \(unit + 1)") }
}

/// YAML, INI, .env, TOML, .properties: `name: value` or `name = value`, everything else as plain lines.
final class KeyValueFile: SplicedFile, @unchecked Sendable {
    private var lines: [Int] = []

    init(_ buffer: TextBuffer) {
        super.init(); buffers = [buffer]
        let b = buffer.bytes; var start = 0, number = 0, next = 0
        var parents: [(indent: Int, key: String)] = [], section = ""
        func line(_ r: Range<Int>) {
            number += 1; guard r.lowerBound >= next else { return }
            var i = r.lowerBound
            while i < r.upperBound, b[i] == 0x20 || b[i] == 0x09 { i += 1 }
            var indent = i - r.lowerBound
            guard i < r.upperBound else { return }
            if b[i] == 0x23 || b[i] == 0x3B || (b[i] == 0x2F && i + 1 < r.upperBound && b[i + 1] == 0x2F) { plain(r, .prose); return }
            if b[i] == 0x5B, let close = b[i..<r.upperBound].firstIndex(of: 0x5D), b[(close + 1)..<r.upperBound].allSatisfy({ $0 == 0x20 || $0 == 0x5D }) { section = buffer.string((i + 1)..<close).trimmingCharacters(in: CharacterSet(charactersIn: "[]\" ")); parents = []; plain(r, .identifier); return }
            while i + 1 < r.upperBound, b[i] == 0x2D, b[i + 1] == 0x20 { i += 2; indent += 2; while i < r.upperBound, b[i] == 0x20 { i += 1; indent += 1 } }
            if buffer.string(i..<min(i + 7, r.upperBound)) == "export " { i += 7 }
            // The key.
            let keyStart = i; var keyEnd = i
            if i < r.upperBound, b[i] == 0x22 || b[i] == 0x27 {
                let q = b[i]; var j = i + 1; while j < r.upperBound, b[j] != q { j += 1 }; keyEnd = min(j + 1, r.upperBound)
            } else { while keyEnd < r.upperBound, isKey(b[keyEnd]) { keyEnd += 1 } }
            var sep = keyEnd; while sep < r.upperBound, b[sep] == 0x20 || b[sep] == 0x09 { sep += 1 }
            let isColon = sep < r.upperBound && b[sep] == 0x3A && (sep + 1 == r.upperBound || b[sep + 1] == 0x20 || b[sep + 1] == 0x09)
            let isEquals = sep < r.upperBound && b[sep] == 0x3D
            guard keyEnd > keyStart, isColon || isEquals else {
                while let last = parents.last, last.indent >= max(indent, 1) { parents.removeLast() }
                value(from: i, to: r.upperBound, key: ([section] + parents.map(\.key)).filter { !$0.isEmpty }.joined(separator: ".")); return
            }
            let key = buffer.string(keyStart..<keyEnd).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            while let last = parents.last, last.indent >= indent { parents.removeLast() }
            let path = ([section] + parents.map(\.key) + [key]).filter { !$0.isEmpty }.joined(separator: ".")
            let ks = buffer.string(keyStart..<keyEnd)
            add(TextUnit(ks, role: .identifier, flow: -1), UnitSource(buffer: 0, segments: [Segment(start: 0, count: ks.utf16.count, raw: keyStart, rawEnd: keyEnd)], escape: .iniLine)); lines.append(number)
            var v = sep + 1; while v < r.upperBound, b[v] == 0x20 || b[v] == 0x09 { v += 1 }
            // YAML: "&name" and "*name" let one value stand in two places, "!!str" says what it is.
            if isColon {
                if v < r.upperBound, b[v] == 0x2A { return }
                while v < r.upperBound, b[v] == 0x26 || b[v] == 0x21 { while v < r.upperBound, b[v] != 0x20 { v += 1 }; while v < r.upperBound, b[v] == 0x20 { v += 1 } }
            }
            guard v < r.upperBound else { parents.append((indent, key)); return }
            if FieldNames.category(for: path) != nil, long(from: v, lineEnd: r.upperBound, indent: r.lowerBound..<(r.lowerBound + indent), key: path) { return }
            value(from: v, to: r.upperBound, key: path)
        }
        func plain(_ r: Range<Int>, _ role: TextUnit.Role) {
            let s = buffer.string(r)
            add(TextUnit(s, role: role), UnitSource(buffer: 0, segments: [Segment(start: 0, count: s.utf16.count, raw: r.lowerBound, rawEnd: r.upperBound)], escape: .iniLine)); lines.append(number)
        }
        func lineEnd(_ i: Int) -> Int { b[i...].firstIndex(of: 0x0A) ?? b.count }
        /// A password over several lines is one value: a block after "|", three quotes, or a quote that closes further down.
        func long(from: Int, lineEnd end: Int, indent: Range<Int>, key: String) -> Bool {
            var segments: [Segment] = [], text = ""
            func piece(_ r: Range<Int>) { let s = buffer.string(r); if !text.isEmpty { text += "\n" }; segments.append(Segment(start: text.utf16.count, count: s.utf16.count, raw: r.lowerBound, rawEnd: r.upperBound)); text += s }
            var quote: UInt8 = 0
            if b[from] == 0x7C || b[from] == 0x3E, buffer.string(from..<end).range(of: #"^[|>][-+0-9]*\s*(#.*)?$"#, options: .regularExpression) != nil {
                var p = lineEnd(end) + 1
                while p < b.count {
                    let e = lineEnd(p); var i = p; while i < e, b[i] == 0x20 || b[i] == 0x09 { i += 1 }; let last = e > i && b[e - 1] == 0x0D ? e - 1 : e
                    if i < last { guard i - p > indent.count else { break }; piece(i..<last) }
                    p = e + 1
                }
                next = min(p, b.count)
            } else if b[from] == 0x22 || b[from] == 0x27 {
                quote = b[from]; let three = from + 3 <= b.count && b[from + 1] == quote && b[from + 2] == quote, a = from + (three ? 3 : 1)
                var j = a; while j < b.count, j - a < 20_000, b[j] != quote || (quote == 0x22 && b[j - 1] == 0x5C) || (three && !(j + 2 < b.count && b[j + 1] == quote && b[j + 2] == quote)) { j += 1 }
                guard j > end, j < b.count, b[j] == quote else { return false }
                var p = a; while p < j { let e = min(lineEnd(p), j); var i = p; while i < e, b[i] == 0x20 || b[i] == 0x09 { i += 1 }; let last = e > i && b[e - 1] == 0x0D ? e - 1 : e; if i < last { piece(i..<last) }; p = e + 1 }
                next = lineEnd(j) + 1; let rest = min(j + (three ? 3 : 1), b.count); if rest < next - 1 { remark(rest..<(next - 1)) }
            } else { return false }
            guard !segments.isEmpty else { return true }
            add(TextUnit(text, role: .value, key: key, flow: -1), UnitSource(buffer: 0, segments: segments, escape: .yaml(quote: quote))); lines.append(number); return true
        }
        /// What stands behind a value, such as "# old: …".
        func remark(_ r: Range<Int>) {
            let c = buffer.string(r); guard c.contains(where: { $0.isLetter || $0.isNumber }) else { return }
            add(TextUnit(c, role: .prose), UnitSource(buffer: 0, segments: [Segment(start: 0, count: c.utf16.count, raw: r.lowerBound, rawEnd: r.upperBound)], escape: .iniLine)); lines.append(number)
        }
        func value(from: Int, to: Int, key: String) {
            var a = from, e = to, quote: UInt8 = 0
            while e > a, b[e - 1] == 0x20 || b[e - 1] == 0x2C || b[e - 1] == 0x3B { e -= 1 }
            if e - a >= 2, b[a] == 0x22 || b[a] == 0x27 {
                quote = b[a]; var j = a + 1; while j < to { if b[j] == quote { if quote == 0x27, j + 1 < to, b[j + 1] == quote { j += 2; continue }; if quote == 0x27 || b[j - 1] != 0x5C { break } }; j += 1 }
                a += 1; e = min(j, to); if e + 1 < to { remark((e + 1)..<to) }
            } else if let hash = stride(from: a + 1, to: e, by: 1).first(where: { b[$0] == 0x23 && b[$0 - 1] == 0x20 }) {
                remark(hash..<to)
                e = hash; while e > a, b[e - 1] == 0x20 { e -= 1 }
            }
            guard e > a else { return }
            var s = buffer.string(a..<e), map: [Int32]?
            if quote == 0x27, s.contains("''") { let (t, m) = DelimitedFile.undoubled(s, "'"); s = t; map = m }
            var u = TextUnit(s, role: TextUnit.valueRole(s), key: key, flow: -1)
            u.isNumber = quote == 0 && Double(s) != nil
            add(u, UnitSource(buffer: 0, segments: [Segment(start: 0, count: s.utf16.count, raw: a, rawEnd: e, map: map)], escape: .yaml(quote: quote))); lines.append(number)
        }
        for i in 0..<b.count where b[i] == 0x0A { line(start..<(i > start && b[i - 1] == 0x0D ? i - 1 : i)); start = i + 1 }
        if start < b.count { line(start..<b.count) }
        findEmbeddedImages(buffer: 0)
    }
    private func isKey(_ c: UInt8) -> Bool { c >= 0x80 || (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c == 0x2D || c == 0x2E || c == 0x40 || c == 0x2F || c == 0x24 }
    override func location(unit: Int) -> String? { L("Line \(lines[unit])", "Zeile \(lines[unit])") }
}

/// CSV and other tables with a separator.
final class DelimitedFile: SplicedFile, @unchecked Sendable {
    private var cells: [(row: Int, column: Int)] = []

    static func delimiter(for buffer: TextBuffer, ext: String) -> UInt8? {
        if ext == "tsv" || ext == "tab" { return 0x09 }
        // The separator that gives the same number of columns on the most lines.
        let lines = buffer.string(0..<min(buffer.bytes.count, 20000)).split(whereSeparator: \.isNewline).prefix(20).map(String.init)
        guard !lines.isEmpty else { return nil }
        var best: (UInt8, Int)?
        for d: Character in [";", ",", "\t", "|"] {
            let counts = lines.map { line -> Int in var q = false, n = 0; for c in line { if c == "\"" { q.toggle() } else if c == d, !q { n += 1 } }; return n }
            guard let first = counts.first, first > 0 else { continue }
            let same = counts.filter { $0 == first }.count
            if same * 10 >= counts.count * 7, best == nil || first * same > best!.1 { best = (d.asciiValue!, first * same) }
        }
        return best?.0 ?? (ext == "csv" ? 0x2C : nil)
    }

    /// "a""b" stands for a"b.
    static func undoubled(_ s: String, _ quote: Unicode.Scalar) -> (String, [Int32]) {
        var map: [Int32] = [], out = "", at: Int32 = 0; var it = s.unicodeScalars.makeIterator(), pending: Unicode.Scalar?
        while let c = pending ?? it.next() {
            pending = nil
            for _ in 0..<(c.value > 0xFFFF ? 2 : 1) { map.append(at) }
            out.unicodeScalars.append(c); at += Int32(String(c).utf8.count)
            if c == quote { if let n = it.next() { if n == quote { at += 1 } else { pending = n } } }
        }
        map.append(at); return (out, map)
    }

    init(_ buffer: TextBuffer, delimiter: UInt8) {
        super.init(); buffers = [buffer]
        let b = buffer.bytes; var rows: [[(Range<Int>, Bool)]] = [], row: [(Range<Int>, Bool)] = [], i = 0
        while i <= b.count {
            // One field.
            var start = i; while start < b.count, b[start] == 0x20 { start += 1 }
            if start < b.count, b[start] == 0x22 {
                var j = start + 1
                while j < b.count { if b[j] == 0x22 { if j + 1 < b.count, b[j + 1] == 0x22 { j += 2; continue }; break }; j += 1 }
                row.append(((start + 1)..<min(j, b.count), true)); i = min(j + 1, b.count)
                while i < b.count, b[i] != delimiter, b[i] != 0x0A, b[i] != 0x0D { i += 1 }
            } else {
                var j = i; while j < b.count, b[j] != delimiter, b[j] != 0x0A, b[j] != 0x0D { j += 1 }
                row.append((i..<j, false)); i = j
            }
            if i >= b.count { break }
            if b[i] == delimiter { i += 1; if i == b.count { row.append((i..<i, false)); break }; continue }
            if b[i] == 0x0D, i + 1 < b.count, b[i + 1] == 0x0A { i += 1 }
            i += 1; rows.append(row); row = []
            if i >= b.count { break }
        }
        if !row.isEmpty { rows.append(row) }
        func text(_ f: (Range<Int>, Bool)) -> (String, [Int32]?) {
            let s = buffer.string(f.0)
            guard f.1, s.contains("\"\"") else { return (s, nil) }
            let (t, map) = Self.undoubled(s, "\""); return (t, map)
        }
        let headerRow = Self.headerIndex(rows.prefix(12).map { $0.map { text($0).0 } })
        let headers = headerRow.map { rows[$0].map { text($0).0 } } ?? []
        for (r, fields) in rows.enumerated() {
            for (c, f) in fields.enumerated() where !f.0.isEmpty {
                let (s, map) = text(f)
                var u = TextUnit(s, role: r == headerRow ? .header : TextUnit.valueRole(s), key: r == headerRow ? nil : (c < headers.count ? headers[c] : nil), flow: -1, column: r == headerRow ? nil : c)
                u.isNumber = false
                add(u, UnitSource(buffer: 0, segments: [Segment(start: 0, count: s.utf16.count, raw: f.0.lowerBound, rawEnd: f.0.upperBound, map: map)], escape: .csv(delimiter: delimiter, quoted: f.1)))
                cells.append((r, c))
            }
        }
    }

    /// The first row in which every cell looks like a title. Exports often have a few lines above it.
    static func headerIndex(_ rows: [[String]]) -> Int? {
        let width = rows.map(\.count).max() ?? 0
        for (i, row) in rows.enumerated() where row.count == width && i + 1 < rows.count {
            let filled = row.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard filled.count * 2 >= width, Set(filled).count == filled.count else { continue }
            let title = filled.allSatisfy { c in c.count <= 48 && !c.contains("@") && Double(c.replacingOccurrences(of: ",", with: ".")) == nil && c.filter(\.isNumber).count * 2 < max(c.count, 1) }
            if title { return width == 1 || filled.contains(where: { FieldNames.category(for: $0) != nil || FieldNames.isKnown($0) }) || i == 0 && looksDifferent(row, rows[i + 1]) ? i : nil }
        }
        return nil
    }
    private static func looksDifferent(_ a: [String], _ b: [String]) -> Bool {
        for (x, y) in zip(a, b) where !y.isEmpty { if y.contains(where: \.isNumber) != x.contains(where: \.isNumber) || y.contains("@") || y.count > x.count * 3 { return true } }
        // snake_case or lower case titles over capitalised values
        return a.allSatisfy { $0 == $0.lowercased() } && b.contains { $0 != $0.lowercased() }
    }

    override func splices(_ edits: Edits, isShort: Bool = false) -> [[Splice]] {
        if isShort { var e = edits; e.texts = e.texts.mapValues { $0.map { var t = $0; t.replacement = String(t.replacement.map { ",;|\t\n\"".contains($0) ? " " : $0 }); return t } }; return super.splices(e, isShort: true) }
        // A replacement with a separator inside needs quotes around the whole field.
        var out = super.splices(edits)
        for (unit, list) in edits.texts {
            guard case .csv(let d, false) = sources[unit].escape, case let sep = Character(UnicodeScalar(d)),
                  list.contains(where: { $0.replacement.contains(sep) || $0.replacement.contains("\"") || $0.replacement.contains("\n") }) else { continue }
            let seg = sources[unit].segments[0]
            let new = (units[unit].text as NSString).mutableCopy() as! NSMutableString
            for e in list.sorted(by: { $0.range.location > $1.range.location }) { new.replaceCharacters(in: e.range, with: e.replacement) }
            out[0].removeAll { $0.range.lowerBound >= seg.raw && $0.range.upperBound <= seg.rawEnd }
            out[0].append(Splice(range: seg.raw..<seg.rawEnd, bytes: Array("\"\((new as String).replacingOccurrences(of: "\"", with: "\"\""))\"".utf8)))
        }
        return out
    }
    override func location(unit: Int) -> String? {
        let c = cells[unit]; let name = units[unit].key ?? L("column \(c.column + 1)", "Spalte \(c.column + 1)")
        return L("Row \(c.row + 1), \(name)", "Zeile \(c.row + 1), \(name)")
    }
    var grid: [(row: Int, column: Int)] { cells }
}
