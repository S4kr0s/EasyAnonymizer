import CryptoKit
import Foundation

/// The container of old Office files (.doc, .xls, .ppt, .msg): a small file system in one file.
final class CompoundFile: @unchecked Sendable {
    struct Stream { var name: String; var path: String; var data: Data; fileprivate var places: [Range<Int>] }
    private(set) var streams: [Stream] = []
    private(set) var bytes: [UInt8]
    /// Header and allocation tables: everything else that belongs to no stream is unused.
    private var tables: [Range<Int>] = []

    init(_ data: Data, name: String) throws {
        bytes = [UInt8](data); let b = bytes
        guard b.count > 1536 else { throw AnonymizerError.unreadable(name) }
        let sector = 1 << b.u16(30), mini = 1 << b.u16(32), none = 0xFFFFFFFA; guard sector == 512 || sector == 4096, mini == 64 else { throw AnonymizerError.unreadable(name) }
        func at(_ s: Int) -> Int { (s + 1) * sector }
        var fatSectors = (0..<109).map { b.u32(76 + $0 * 4) }.filter { $0 < none }, next = b.u32(68), guardCount = 0
        while next < none, at(next) + sector <= b.count, guardCount < 10000 { let n = sector / 4 - 1; fatSectors += (0..<n).map { b.u32(at(next) + $0 * 4) }.filter { $0 < none }; next = b.u32(at(next) + n * 4); guardCount += 1 }
        var fat: [Int] = []; for s in fatSectors where at(s) + sector <= b.count { for i in 0..<(sector / 4) { fat.append(b.u32(at(s) + i * 4)) } }
        func chain(_ start: Int, _ table: [Int]) -> [Int] { var out: [Int] = [], s = start, seen = 0; while s < none, s < table.count, seen <= table.count { out.append(s); s = table[s]; seen += 1 }; return out }
        let miniFat = chain(b.u32(60), fat).flatMap { s in (0..<(sector / 4)).map { b.u32(at(s) + $0 * 4) } }
        struct Entry { var name: String, type: Int, left: Int, right: Int, child: Int, start: Int, size: Int }
        var entries: [Entry] = []
        for s in chain(b.u32(48), fat) where at(s) + sector <= b.count { for i in 0..<(sector / 128) {
            let p = at(s) + i * 128, length = max(0, min(b.u16(p + 64), 64) - 2)
            entries.append(Entry(name: String(decoding: (0..<(length / 2)).map { UInt16(b.u16(p + $0 * 2)) }, as: UTF16.self), type: Int(b[p + 66]), left: b.u32(p + 68), right: b.u32(p + 72), child: b.u32(p + 76), start: b.u32(p + 116), size: b.u32(p + 120)))
        } }
        guard let root = entries.first else { throw AnonymizerError.unreadable(name) }
        // Small streams live together inside the root stream.
        let rootSectors = chain(root.start, fat)
        func miniPlace(_ m: Int) -> Range<Int>? { let o = m * mini; guard o / sector < rootSectors.count else { return nil }; let p = at(rootSectors[o / sector]) + o % sector; return p + mini <= b.count ? p..<(p + mini) : nil }
        var miniTable = chain(b.u32(60), fat), extra: [Int] = [], d = b.u32(68); while d < none, at(d) + sector <= b.count, extra.count < 10000 { extra.append(d); d = b.u32(at(d) + sector - 4) }
        miniTable += fatSectors + extra + chain(b.u32(48), fat); tables = [0..<sector] + miniTable.filter { at($0) + sector <= b.count }.map { at($0)..<(at($0) + sector) }
        var visited: Set<Int> = []
        func walk(_ i: Int, _ path: String) {
            guard i < entries.count, visited.insert(i).inserted else { return }; let e = entries[i]
            walk(e.left, path)
            if e.type == 2 {
                var places: [Range<Int>] = [], left = e.size
                if e.size < b.u32(56) { for m in chain(e.start, miniFat) { guard left > 0, let r = miniPlace(m) else { break }; let n = min(left, mini); places.append(r.lowerBound..<(r.lowerBound + n)); left -= n } }
                else { for s in chain(e.start, fat) { guard left > 0, at(s) < b.count else { break }; let n = min(left, sector, b.count - at(s)); places.append(at(s)..<(at(s) + n)); left -= n } }
                var d = Data(capacity: e.size); for r in places { d.append(contentsOf: b[r]) }
                streams.append(Stream(name: e.name, path: path + e.name, data: d, places: places))
            } else if e.type == 1 { walk(e.child, path + e.name + "/") }
            walk(e.right, path)
        }
        walk(root.child, "")
    }

    func stream(_ path: String) -> Data? { streams.first { $0.path == path }?.data }

    /// The file with changed streams. Their size has to be the same. Unused space, where old versions of the text survive, is emptied.
    func rebuilt(_ changed: [Int: Data]) -> Data {
        var out = [UInt8](repeating: 0, count: bytes.count); for r in tables + streams.flatMap(\.places) { out.replaceSubrange(r, with: bytes[r]) }
        for (i, d) in changed { var o = 0; let n = [UInt8](d); for r in streams[i].places { guard o + r.count <= n.count else { break }; out.replaceSubrange(r, with: n[o..<(o + r.count)]); o += r.count } }
        return Data(out)
    }
}

/// Formats without readable structure. The app finds the text in them and replaces it with text of the same length,
/// so nothing moves and the file still opens.
final class BinaryFile: OpenFile, @unchecked Sendable {
    enum Kind { case oneNote, unknown, compound(CompoundFile) }
    static let oneNoteMagic: [UInt8] = [0xE4, 0x52, 0x5C, 0x7B, 0x8C, 0xD8, 0xA7, 0x4D, 0xAE, 0xB1, 0x53, 0x78, 0xD0, 0x29, 0x96, 0xD3]
    private struct Source { var buffer: Int; var range: Range<Int>; var wide: Bool }
    private var buffers: [[UInt8]] = [], sources: [Source] = [], places: [Int: String] = [:]
    /// How a file lies in its place. `packed`: compressed, as objects in slides and drawings are. `office`: a .docx, .xlsx or .pptx. `text`: filled up with spaces.
    private enum Kept { case plain, packed, office(String), text }
    private var pictures: [(buffer: Int, ranges: [Range<Int>], kept: Kept)] = []
    private var wiped: [Int: [(Int, Range<Int>, UInt8)]] = [:]
    /// PDF files between other things, by buffer. Read as text they would be full of wrong finds.
    private var hidden: [Int: [Range<Int>]] = [:]
    /// Text turned into spaces: comments and deleted words.
    private var blanked: [Int: [(buffer: Int, range: Range<Int>, wide: Bool)]] = [:]
    private let kind: Kind

    init(_ data: Data, kind: Kind, name: String = "") throws {
        self.kind = kind; super.init(); coverage = .textOnly
        switch kind {
        case .compound(let file):
            coverage = .partial
            if let w = file.stream("WordDocument"), w.count > 12, w[11] & 1 != 0 { throw AnonymizerError.locked(name) }
            var hasMacros = false
            for (i, s) in file.streams.enumerated() {
                buffers.append([UInt8](s.data))
                if s.name.hasSuffix("SummaryInformation") { summary(i); findPictures(i); scanRest(i) }
                else if ["workbook", "book"].contains(s.name.lowercased()) { try workbook(i, name: name); continue }
                else if s.path.contains("VBA") || s.path.hasPrefix("Macros") { hasMacros = true; continue }
                else if let inside = attached(i, s.name) { let whole = buffers[i]; for r in inside { for k in r { buffers[i][k] = 0 } }; scan(i); buffers[i] = whole; continue }
                else { findPictures(i); if s.name == "PowerPoint Document" { slideObjects(i) }; scan(i) }
            }
            if let w = file.streams.firstIndex(where: { $0.name == "WordDocument" }) { oldWord(w, table: { n in file.streams.firstIndex { $0.name == n } }) }
            if hasMacros { notes.append(L("Macros were not checked.", "Makros wurden nicht geprüft.")) }
            // "Save it as .docx" helps nobody with an object that is already in one.
            if name.hasSuffix(".bin") { if units.contains(where: { $0.role != .technical }) { notes.append(L("Object in the document: only readable text was checked.", "Objekt im Dokument: Nur lesbarer Text wurde geprüft.")) }; break }
            notes.append(L("Old Office format: replacements keep the length of the original. Save the file as .docx, .xlsx or .pptx for a complete check.", "Altes Office-Format: Der Ersatz ist so lang wie das Original. Speichere die Datei als .docx, .xlsx oder .pptx, um sie vollständig zu prüfen."))
        case .oneNote: coverage = .partial; buffers = [[UInt8](data)]; findPictures(0); scan(0)
            notes.append(L("OneNote section: text and pictures are checked. Handwriting is not.", "OneNote-Abschnitt: Text und Bilder sind geprüft. Handschrift nicht."))
        case .unknown:
            buffers = [[UInt8](data)]; if Self.isDrawing(buffers[0]) { findPictures(0) }; scan(0)
            // Compressed or encrypted content looks like noise.
            let readable = sources.reduce(0) { $0 + $1.range.count }, noise = Self.entropy(clean(0))
            if noise > 7.2 && readable * 20 < data.count { coverage = .none; notes.append(L("This format is compressed or encrypted. EasyAnonymizer can't look inside.", "Dieses Format ist komprimiert oder verschlüsselt. EasyAnonymizer kann nicht hineinsehen.")) }
            else { notes.append(L("Unknown format: only readable text was checked.", "Unbekanntes Format: Nur lesbarer Text wurde geprüft.")) }
        }
    }

    /// Comments and deleted text in Word 97 to 2003. Where they are is described in Microsoft's [MS-DOC].
    private func oldWord(_ w: Int, table: (String) -> Int?) {
        let b = buffers[w]; guard b.count > 0x400, b.u16(0) == 0xA5EC, b.u16(2) >= 0xC1, let ti = table(b.u16(0x0A) & 0x200 != 0 ? "1Table" : "0Table") else { return }
        let t = buffers[ti]; func part(_ at: Int) -> Range<Int>? { let a = b.u32(at), n = b.u32(at + 4); return n > 0 && a >= 0 && a + n <= t.count ? a..<(a + n) : nil }
        // The text is cut into pieces, each with one or two bytes per character.
        guard let clx = part(0x1A2) else { return }; var p = clx.lowerBound; while p + 3 < clx.upperBound, t[p] == 1 { p += 3 + t.u16(p + 1) }
        guard p + 5 < clx.upperBound, t[p] == 2 else { return }; let count = (min(t.u32(p + 1), clx.upperBound - p - 5) - 4) / 12, plc = p + 5; guard count > 0 else { return }
        var pieces: [(first: Int, last: Int, bytes: Range<Int>, wide: Bool)] = []
        for k in 0..<count {
            let a = t.u32(plc + 4 * k), z = t.u32(plc + 4 * k + 4), fc = t.u32(plc + 4 * (count + 1) + 8 * k + 2), wide = fc & 0x4000_0000 == 0, start = wide ? fc & 0x3FFF_FFFF : (fc & 0x3FFF_FFFF) / 2, n = (z - a) * (wide ? 2 : 1)
            if z > a, start + n <= b.count { pieces.append((a, z, start..<(start + n), wide)) }
        }
        func text(_ r: Range<Int>, _ wide: Bool) -> String { (wide ? String(decoding: stride(from: r.lowerBound, to: r.upperBound - 1, by: 2).map { UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8 }, as: UTF16.self) : String(decoding: b[r].map { Self.cp1252($0) }, as: UTF16.self)).components(separatedBy: .controlCharacters).joined(separator: " ") }
        let from = (0..<4).reduce(0) { $0 + b.u32(0x4C + 4 * $1) }, to = from + b.u32(0x5C); var said: [String] = [], places: [(buffer: Int, range: Range<Int>, wide: Bool)] = []
        for q in pieces where q.first < to && q.last > from { let s = q.wide ? 2 : 1, r = (q.bytes.lowerBound + (max(from, q.first) - q.first) * s)..<(q.bytes.lowerBound + (min(to, q.last) - q.first) * s); places.append((w, r, q.wide)); said.append(text(r, q.wide)) }
        if to > from {
            // Initials of who wrote them.
            if let r = part(0xBA) { let n = (r.count - 4) / 34; for k in 0..<max(n, 0) { let a = r.lowerBound + 4 * (n + 1) + 30 * k; places.append((ti, (a + 2)..<(a + 2 + 2 * min(9, t.u16(a))), true)) } }
            blanked[metadata.count] = places; metadata.append(.comments(said))
        }
        // Letters have their formats on pages of 512 bytes; one of them says "deleted".
        guard let r = part(0xFA) else { return }; let n = (r.count - 4) / 8; var gone: [(buffer: Int, range: Range<Int>, wide: Bool)] = [], changed = false
        for k in 0..<max(n, 0) {
            let page = (t.u32(r.lowerBound + 4 * (n + 1) + 4 * k) & 0x3F_FFFF) * 512; guard page + 512 <= b.count else { continue }; let runs = Int(b[page + 511]); guard runs > 0, runs <= 101 else { continue }
            for j in 0..<runs {
                let o = Int(b[page + 4 * (runs + 1) + j]) * 2, a = b.u32(page + 4 * j), z = b.u32(page + 4 * j + 4); guard o > 0, a < z, z <= b.count else { continue }
                var q = page + o + 1, isGone = false; let end = min(q + Int(b[page + o]), page + 511)
                while q + 2 < end { let op = b.u16(q); q += 2; if op == 0x0800, b[q] & 1 == 1 { isGone = true }; if op == 0x0801, b[q] & 1 == 1 { changed = true }; q += [1, 1, 2, 4, 2, 2, 1 + Int(b[q]), 3][op >> 13] }
                if isGone { for p in pieces where p.bytes.overlaps(a..<z) { gone.append((w, p.bytes.clamped(to: a..<z), p.wide)) } }
            }
        }
        if changed || !gone.isEmpty { blanked[metadata.count] = gone; metadata.append(.changes(deleted: gone.map { text($0.range, $0.wide) })) }
    }

    private static func entropy(_ b: [UInt8]) -> Double {
        guard !b.isEmpty else { return 0 }; var h = [Int](repeating: 0, count: 256); let step = max(1, b.count / 200_000); var n = 0
        for i in stride(from: 0, to: b.count, by: step) { h[Int(b[i])] += 1; n += 1 }
        return h.reduce(0) { $1 == 0 ? $0 : $0 - Double($1) / Double(n) * log2(Double($1) / Double(n)) }
    }

    private func addUnit(_ s: String, _ src: Source, key: String? = nil, role: TextUnit.Role = .prose, flow: Int = 0, place: String? = nil) {
        // Font names aren't people ("Times New Roman").
        let isFont = ["Times New Roman", "Arial", "Calibri", "Cambria", "Courier New", "Helvetica", "Symbol", "Wingdings", "Verdana", "Tahoma", "Georgia", "Aptos", "Segoe UI"].contains { s.hasPrefix($0) && s.count < $0.count + 6 } || s.count < 20 && s.hasSuffix("New Roman")
        var u = TextUnit(s, role: isFont ? .technical : role, key: key, flow: flow); u.fixedLength = true
        if let place { places[units.count] = place }; units.append(u); sources.append(src)
    }

    /// The buffer without pictures and bitmaps. In their bytes there are always a few that look like a name, and changing those breaks the picture.
    private func clean(_ i: Int) -> [UInt8] {
        var b = buffers[i]; func hide(_ r: Range<Int>) { for k in r.clamped(to: 0..<b.count) { b[k] = 0 } }
        for p in pictures where p.buffer == i { p.ranges.forEach(hide) }; for r in hidden[i] ?? [] { hide(r) }
        if b.u32(0) == 1, Self.isDrawing(b) { var p = 0; while p + 8 <= b.count { let type = b.u32(p), n = b.u32(p + 4); guard n >= 8, p + n <= b.count else { break }; if (76...81).contains(type) || [93, 94, 114, 116].contains(type) { hide((p + 8)..<(p + n)) }; p += n } }
        let wmf = b.u32(0) == 0x9AC6CDD7 ? 22 : 0
        if b.u16(wmf) == 1 || b.u16(wmf) == 2, b.u16(wmf + 2) == 9 { var p = wmf + 18; while p + 6 <= b.count { let n = b.u32(p) * 2; guard n >= 6, p + n <= b.count else { break }; if [0x0940, 0x0B41, 0x0D33, 0x0F43, 0x0922, 0x0B23, 0x0142].contains(b.u16(p + 4)) { hide((p + 6)..<(p + n)) }; p += n } }
        return b
    }
    /// EMF and WMF, the drawings of Windows. Photos in them are ordinary JPEG or PNG files.
    private static func isDrawing(_ b: [UInt8]) -> Bool { b.u32(0) == 1 && b.starts(" EMF", at: 40) || b.u32(0) == 0x9AC6CDD7 || b.u16(0) == 1 && b.u16(2) == 9 && b.u16(4) == 0x300 }
    /// A few letters in the middle of compressed data: what stands around them has nearly every value a byte can have.
    private static func isNoise(_ b: [UInt8], _ r: Range<Int>) -> Bool {
        func kinds(_ rs: [Range<Int>]) -> Int { var seen = [Bool](repeating: false, count: 256), n = 0; for r in rs { for k in r where !seen[Int(b[k])] { seen[Int(b[k])] = true; n += 1 } }; return n }
        // "9gZk9gZk9gZk9gZk" is a pattern of dots.
        if r.count > 16, !b[r].contains(0x20), kinds([r]) * 4 < max(r.count, 20), r.contains(where: { b[$0] | 0x20 >= 0x61 && b[$0] | 0x20 <= 0x7A }) { return true }
        let around = [max(0, r.lowerBound - 96)..<r.lowerBound, r.upperBound..<min(b.count, r.upperBound + 96)], n = around[0].count + around[1].count
        return r.count < 24 && n >= 96 && kinds(around) * 100 > n * 58
    }

    /// Finds stretches of letters, in both ways Windows stores them.
    private func scan(_ i: Int) { scan(i, clean(i)) }
    private func scan(_ i: Int, _ b: [UInt8]) {
        let n = b.count; var p = 0, flow = i * 1000, lastEnd = -10
        func wideOK(_ q: Int) -> Bool {
            guard q + 1 < n else { return false }; let lo = b[q], hi = b[q + 1]
            if hi == 0 { return (lo >= 0x20 && lo < 0x7F) || lo >= 0xA0 }
            return hi == 1 || hi == 2 || hi == 4 && lo != 0 || hi == 3 && lo >= 0x70 || hi == 0x20 && (lo >= 0x10 && lo <= 0x3A || lo == 0xAC)
        }
        // Japanese, Chinese, Korean and Arabic, Hebrew. Two Latin letters in a row look like a Chinese sign, so those don't count.
        func eastern(_ q: Int) -> Bool { guard q + 1 < n else { return false }; let hi = b[q + 1]; return hi == 0x30 && b[q] >= 0x41 || (0x4E...0x9F).contains(hi) || (0xAC...0xD7).contains(hi) || hi == 5 && b[q] >= 0xD0 || hi == 6 && b[q] >= 0x20 }
        // Latin text read one byte too early looks Chinese: "00 54 00 6F" is "To", not two signs.
        func shifted(_ q: Int) -> Bool { wideOK(q + 1) && wideOK(q + 3) }
        func latinPair(_ q: Int) -> Bool { (0x20..<0x7F).contains(b[q]) && (0x20..<0x7F).contains(b[q + 1]) && b[q + 1] != 0x30 }
        func narrowOK(_ c: UInt8) -> Bool { (c >= 0x20 && c < 0x7F) || c >= 0xC0 || c == 0x80 || (c >= 0x91 && c <= 0x97) || c == 0xA0 || c == 0xA7 || c == 0xB0 || c == 0x84 || c == 0x85 }
        while p < n {
            if wideOK(p), wideOK(p + 2), wideOK(p + 4) {
                var e = p; while wideOK(e) { e += 2 }
                let s = String(decoding: stride(from: p, to: e, by: 2).map { UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8 }, as: UTF16.self)
                if s.utf16.count >= 3 { if p - lastEnd > 4 { flow += 1 }; addUnit(s, Source(buffer: i, range: p..<e, wide: true), flow: flow); lastEnd = e; p = e; continue }
            }
            if case .unknown = kind {} else if eastern(p), !shifted(p), eastern(p + 2), eastern(p + 4) || wideOK(p + 4) || p + 5 >= n || b[p + 4] == 0 && b[p + 5] == 0 {
                var e = p, latin = 0; while (eastern(e) && !shifted(e)) || wideOK(e) { if latinPair(e) { latin += 1 }; e += 2 }
                if latin * 4 < (e - p) { addUnit(String(decoding: stride(from: p, to: e, by: 2).map { UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8 }, as: UTF16.self), Source(buffer: i, range: p..<e, wide: true), flow: flow + 1); flow += 1; lastEnd = e; p = e; continue }
            }
            if narrowOK(b[p]) {
                var e = p, letters = 0; while e < n, narrowOK(b[e]) { if b[e] | 0x20 >= 0x61 && b[e] | 0x20 <= 0x7A || b[e] >= 0x30 && b[e] <= 0x39 || b[e] == 0x20 { letters += 1 }; e += 1 }
                if e - p >= 5, letters * 10 >= (e - p) * 7, !Self.isNoise(b, p..<e) {
                    let utf8 = String(validating: b[p..<e], as: UTF8.self), s = utf8.flatMap { $0.utf16.count == e - p ? $0 : nil } ?? String(decoding: b[p..<e].map { Self.cp1252($0) }, as: UTF16.self)
                    if p - lastEnd > 2 { flow += 1 }; addUnit(s, Source(buffer: i, range: p..<e, wide: false), flow: flow); lastEnd = e
                }
                p = max(e, p + 1); continue
            }
            p += 1
        }
    }
    private static let cpTable: [UInt16] = (0..<256).map { String(data: Data([UInt8($0)]), encoding: .windowsCP1252)?.utf16.first ?? 0x3F }
    private static func cp1252(_ b: UInt8) -> UInt16 { cpTable[Int(b)] }

    /// Author, company and so on in old Office files.
    private func summary(_ i: Int) {
        let b = buffers[i]; guard b.count > 48 else { return }
        let titles: [Int: String] = [2: L("Title", "Titel"), 3: L("Subject", "Thema"), 4: L("Author", "Autor"), 5: L("Keywords", "Stichwörter"), 6: L("Comments", "Kommentar"), 7: L("Template", "Vorlage"), 8: L("Last changed by", "Zuletzt geändert von"), 14: "Manager", 15: L("Company", "Firma")]
        for s in 0..<min(b.u32(24), 4) {
            let base = b.u32(28 + s * 20 + 16); guard base + 8 < b.count else { continue }
            for k in 0..<min(b.u32(base + 4), 200) {
                let id = b.u32(base + 8 + k * 8), p = base + b.u32(base + 12 + k * 8), type = b.u32(p), size = b.u32(p + 4), length = type == 31 ? size * 2 : size
                if type == 64 { wipe(L("Dates", "Daten"), "\(L("saved or printed", "gespeichert oder gedruckt"))", i, (p + 4)..<(p + 12), 0); continue }
                guard type == 30 || type == 31, length > 1, p + 8 + length <= b.count else { continue }
                let r = (p + 8)..<(p + 8 + length), v = type == 31 ? String(decoding: stride(from: r.lowerBound, to: r.upperBound - 1, by: 2).map { UInt16(b.u16($0)) }, as: UTF16.self) : String(decoding: b[r].map(Self.cp1252), as: UTF16.self)
                let clean = v.trimmingCharacters(in: CharacterSet(charactersIn: "\0 ")); if !clean.isEmpty { wipe(titles[id] ?? L("Document detail", "Dokumentangabe"), clean, i, r, 0) }
            }
        }
    }
    /// Links and own properties stand next to the known details.
    private func scanRest(_ i: Int) {
        let whole = buffers[i]; for list in wiped.values { for (b, r, _) in list where b == i { for k in r { buffers[i][k] = 0 } } }
        scan(i); buffers[i] = whole
    }
    private func wipe(_ title: String, _ value: String, _ buffer: Int, _ r: Range<Int>, _ fill: UInt8) { guard r.upperBound <= buffers[buffer].count else { return }; wiped[metadata.count] = [(buffer, r, fill)]; metadata.append(MetadataItem(title, value)) }

    /// Excel 97–2003: reads the text table with its cells, so column titles explain the values.
    private func workbook(_ i: Int, name: String) throws {
        let b = buffers[i]; var p = 0, strings: [(Range<Int>, Bool)?] = [], cells: [(sheet: Int, row: Int, column: Int, string: Int)] = [], sheet = 0, records: [(Int, Range<Int>)] = []
        while p + 4 <= b.count { let id = b.u16(p), n = b.u16(p + 2); if id == 0 && n == 0 { break }; records.append((id, (p + 4)..<min(p + 4 + n, b.count))); p += 4 + n }
        // A record goes on in the next ones; for the drawing with all pictures that can be hundreds.
        var inPictures: Set<Int> = [], n = 0
        while n < records.count {
            var m = n + 1; while m < records.count, records[m].0 == 0x3C || records[n].0 == 0xEB && records[m].0 == 0xEB { m += 1 }
            let pieces = records[n..<m].map(\.1); if records[n].0 == 0xEB { inPictures.formUnion(n..<m) }
            if pieces[0].count > 64 { findPictures(i, pieces.flatMap { b[$0] }, pieces) }; n = m
        }
        var other: [Range<Int>] = [], k = 0
        while k < records.count {
            let (id, r) = records[k]
            switch id {
            case 0x2F: throw AnonymizerError.locked(name)
            case 0x809: sheet += 1
            case 0xFD: cells.append((sheet, b.u16(r.lowerBound), b.u16(r.lowerBound + 2), b.u32(r.lowerBound + 6)))
            case 0x5C: wipe(L("Last changed by", "Zuletzt geändert von"), String(decoding: b[r].dropFirst(3).map(Self.cp1252), as: UTF16.self).trimmingCharacters(in: CharacterSet(charactersIn: " \0")), i, r.dropFirst(3).lowerBound..<max(r.upperBound, r.lowerBound + 3), 0x20)
            case 0xFC:
                // The table may continue in further records, even in the middle of a text.
                var parts = [r.dropFirst(8)]; while k + 1 < records.count, records[k + 1].0 == 0x3C { k += 1; parts.append(records[k].1[...]) }
                var part = 0, q = parts[0].lowerBound; let total = b.u32(r.lowerBound + 4)
                func room() -> Int { parts[part].upperBound - q }
                func skip(_ n: Int) { var left = n; while left > 0, part < parts.count { let m = min(left, room()); q += m; left -= m; if room() == 0 { guard part + 1 < parts.count else { break }; part += 1; q = parts[part].lowerBound } } }
                for _ in 0..<min(total, 2_000_000) {
                    if room() < 3 { guard part + 1 < parts.count else { break }; part += 1; q = parts[part].lowerBound }
                    let length = b.u16(q); var flags = b[q + 2]; q += 3; var runs = 0, extra = 0; if flags & 8 != 0 { runs = b.u16(q); q += 2 }; if flags & 4 != 0 { extra = b.u32(q); q += 4 }
                    var left = length, first = true
                    while left > 0 {
                        let size = flags & 1 != 0 ? 2 : 1, n = min(left, room() / size), range = q..<(q + n * size)
                        if first { strings.append((range, size == 2)); first = false } else { strings[strings.count - 1] = strings[strings.count - 1].map { $0.0.upperBound == range.lowerBound ? ($0.0.lowerBound..<range.upperBound, $0.1) : $0 }; addText(i, range, size == 2, nil, nil) }
                        q += n * size; left -= n
                        if left > 0 { guard part + 1 < parts.count else { break }; part += 1; q = parts[part].lowerBound; flags = flags & ~1 | b[q] & 1; q += 1 }
                    }
                    if length == 0 { strings.append(nil) }
                    // The reading of Japanese names is stored behind the text.
                    if extra > 0 { let need = runs * 4 + extra, here = min(need, room()); other.append((q + min(runs * 4, here))..<(q + here)); if need > here, part + 1 < parts.count { let n = parts[part + 1]; other.append(n.lowerBound..<min(n.upperBound, n.lowerBound + need - here)) } }
                    skip(runs * 4 + extra)
                }
            case 0x3C where inPictures.contains(k): break
            case 0x204, 0x85, 0x1C, 0x14, 0x15, 0x1B6, 0x18, 0x17, 0x1AE, 0x3C, 0x201, 0x207, 0xEC, 0x1B8, 0x43: other.append(r)
            default: break
            }
            k += 1
        }
        var titles: [Int: [Int: String]] = [:], firstRow: [Int: Int] = [:]
        for c in cells { firstRow[c.sheet] = min(firstRow[c.sheet] ?? .max, c.row) }
        for c in cells where c.row == firstRow[c.sheet]! { if c.string < strings.count, let s = strings[c.string] { titles[c.sheet, default: [:]][c.column] = text(b, s.0, s.1) } }
        var used: [Int: (String?, String)] = [:]; for c in cells where used[c.string] == nil || used[c.string]!.0 == nil { used[c.string] = (c.row == firstRow[c.sheet]! ? nil : titles[c.sheet]?[c.column], "\(OfficeFile.columnName(c.column))\(c.row + 1)") }
        for (n, s) in strings.enumerated() { if let s { addText(i, s.0, s.1, used[n]?.0, used[n]?.1) } }
        let readable = clean(i); for r in other { scanRange(i, r, readable) }
    }
    private func text(_ b: [UInt8], _ r: Range<Int>, _ wide: Bool) -> String { wide ? String(decoding: stride(from: r.lowerBound, to: r.upperBound - 1, by: 2).map { UInt16(b.u16($0)) }, as: UTF16.self) : String(decoding: b[r].map(Self.cp1252), as: UTF16.self) }
    private func addText(_ i: Int, _ r: Range<Int>, _ wide: Bool, _ key: String?, _ place: String?) { guard !r.isEmpty else { return }; let s = text(buffers[i], r, wide); addUnit(s, Source(buffer: i, range: r, wide: wide), key: key, role: TextUnit.valueRole(s), flow: -1, place: place) }
    private func scanRange(_ i: Int, _ r: Range<Int>, _ b: [UInt8]) {
        // Reuses the general scan on a cut-out, then moves the positions.
        let start = units.count; scan(i, Array(b[r]))
        for u in start..<units.count { sources[u].range = (sources[u].range.lowerBound + r.lowerBound)..<(sources[u].range.upperBound + r.lowerBound); units[u].flow = -1 }
    }

    /// A file somebody dragged into the document. Office files, texts and pictures are opened like any other file, and the copy gets the length of the original.
    /// Everything else lies there as one block, often compressed, so nothing in it can be changed in place. The list names it, and it is taken out.
    /// - Returns: what has been read, its name included.
    private func attached(_ i: Int, _ name: String) -> [Range<Int>]? {
        let b = buffers[i]; var r = 0..<b.count, title: String?, names: [(Range<Int>, Bool)] = []
        if name.hasSuffix("Ole10Native") {
            var p = 4
            func word() -> String { let from = min(p, b.count); while p < b.count, b[p] != 0 { p += 1 }; defer { p += 1 }; names.append((from..<max(from, min(p, b.count)), false)); return text(b, names.last!.0, false) }
            if b.u16(4) == 2 {
                p = 6; title = word(); _ = word(); p += 4; let n = b.u32(p); p += 4; if n > 1, p + n <= b.count { names.append((p..<(p + n - (b[p + n - 1] == 0 ? 1 : 0)), false)) }; p += n
                let size = b.u32(p); p += 4; guard p < b.count else { return nil }; r = p..<min(b.count, p + size); p = r.upperBound
                // Behind the file the three names come once more, in Unicode.
                for _ in 0..<3 { let n = b.u32(p); guard n > 0, n < 2000, p + 4 + n * 2 <= b.count else { break }; names.append(((p + 4)..<(p + 4 + n * 2), true)); p += 4 + n * 2 }
            } else { r = min(4, b.count)..<b.count }
        }
        let isOffice = b.starts(with: [0x50, 0x4B, 0x03, 0x04], at: r.lowerBound) || b.starts(with: [0xD0, 0xCF, 0x11, 0xE0], at: r.lowerBound), isPDF = b.starts("%PDF", at: r.lowerBound)
        guard isOffice || isPDF || name.hasSuffix("Ole10Native"), r.count > 3 else { return nil }
        for (at, wide) in names where !at.isEmpty { addUnit(text(b, at, wide), Source(buffer: i, range: at, wide: wide), role: .fileName, flow: -1, place: L("Name of an attached file", "Name einer angehängten Datei")) }
        let read = names.map(\.0) + [r]
        func child(_ kept: Kept, _ ext: String, isNamed: Bool) -> [Range<Int>] { pictures.append((i, [r], kept)); children.append(ChildFile(name: title.flatMap { isNamed && !$0.isEmpty ? $0 : nil } ?? L("Attached file", "Angehängte Datei") + " \(children.count + 1).\(ext)", data: Data(b[r]), maxBytes: r.count)); return read }
        if b.starts(with: [0xFF, 0xD8, 0xFF], at: r.lowerBound) { return child(.plain, "jpg", isNamed: false) }; if b.starts(with: [0x89, 0x50, 0x4E, 0x47], at: r.lowerBound) { return child(.plain, "png", isNamed: false) }
        if !isPDF, !isOffice, TextBuffer(Data(b[r])) != nil { return child(.text, "txt", isNamed: true) }
        if let kind = Self.officeKind(Data(b[r])) { pictures.append((i, [r], .office(kind))); children.append(ChildFile(name: title.flatMap { $0.lowercased().hasSuffix(kind) ? $0 : nil } ?? L("Attached file", "Angehängte Datei") + " \(children.count + 1).\(kind)", data: Data(b[r]))); return read }
        wipe(L("Attached file", "Angehängte Datei"), title.flatMap { $0.isEmpty ? nil : $0 } ?? (isPDF ? "PDF" : isOffice ? L("Office file", "Office-Datei") : L("unknown kind", "unbekannte Art")), i, r, 0); return read
    }
    private static func officeKind(_ d: Data) -> String? {
        guard d.starts(with: [0x50, 0x4B, 3, 4]), let names = (try? ZipArchive(d, name: ""))?.entries.map(\.name) else { return nil }
        return [("word/", "docx"), ("xl/", "xlsx"), ("ppt/", "pptx")].first { k in names.contains { $0.hasPrefix(k.0) } }?.1
    }
    /// The smallest file of its kind. Without a real one in this place Excel says "not enough memory" and opens nothing.
    static func emptyOffice(_ kind: String) -> Data {
        let head = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#, office = "http://schemas.openxmlformats.org/", type = "application/vnd.openxmlformats-officedocument."
        func links(_ target: String, _ what: String) -> String { #"<Relationships xmlns="\#(office)package/2006/relationships"><Relationship Id="rId1" Type="\#(office)officeDocument/2006/relationships/\#(what)" Target="\#(target)"/></Relationships>"# }
        let parts: [(name: String, type: String, xml: String)] = switch kind {
        case "docx": [("word/document.xml", "wordprocessingml.document.main", #"<w:document xmlns:w="\#(office)wordprocessingml/2006/main"><w:body><w:p/></w:body></w:document>"#)]
        case "xlsx": [("xl/workbook.xml", "spreadsheetml.sheet.main", #"<workbook xmlns="\#(office)spreadsheetml/2006/main" xmlns:r="\#(office)officeDocument/2006/relationships"><sheets><sheet name="1" sheetId="1" r:id="rId1"/></sheets></workbook>"#), ("xl/worksheets/sheet1.xml", "spreadsheetml.worksheet", #"<worksheet xmlns="\#(office)spreadsheetml/2006/main"><sheetData/></worksheet>"#)]
        default: [("ppt/presentation.xml", "presentationml.presentation.main", #"<p:presentation xmlns:p="\#(office)presentationml/2006/main"><p:notesSz cx="6858000" cy="9144000"/></p:presentation>"#)]
        }
        var w = ZipArchive.Writer(); func add(_ name: String, _ xml: String) { w.add(name, Data((head + xml).utf8)) }
        add("[Content_Types].xml", #"<Types xmlns="\#(office)package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>"# + parts.map { #"<Override PartName="/\#($0.name)" ContentType="\#(type)\#($0.type)+xml"/>"# }.joined() + "</Types>")
        add("_rels/.rels", links(parts[0].name, "officeDocument")); for p in parts { add(p.name, p.xml) }; if kind == "xlsx" { add("xl/_rels/workbook.xml.rels", links("worksheets/sheet1.xml", "worksheet")) }; return w.finish()
    }
    /// Objects in the slides of an old PowerPoint file, such as tables and attached files.
    private func slideObjects(_ i: Int) {
        let b = buffers[i], office: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0]; var p = 0, n = 0, unread = 0
        while p + 8 <= b.count {
            let isPacked = b.u16(p) >> 4 == 1, type = b.u16(p + 2), end = p + 8 + b.u32(p + 4); guard end <= b.count else { break }; defer { p = end }
            guard type == 0x1011 else { continue }; n += 1; let r = min(p + (isPacked ? 12 : 8), end)..<end, size = b.u32(p + 8), name = L("Object \(n)", "Objekt \(n)") + ".bin"
            if !isPacked, b.starts(with: office, at: r.lowerBound) { pictures.append((i, [r], .plain)); children.append(ChildFile(name: name, data: Data(b[r]), maxBytes: r.count)) }
            else if isPacked, r.count > 6, size < 500_000_000, let d = ZipArchive.inflate(Data(b[(r.lowerBound + 2)..<r.upperBound]), size: size), d.starts(with: office) { pictures.append((i, [r], .packed)); children.append(ChildFile(name: name, data: d)) }
            else { unread += 1 }
        }
        if unread > 0 { notes.append(L("Objects in the slides that can’t be read: \(unread). They were not checked.", "Objekte in den Folien, die nicht lesbar sind: \(unread). Sie wurden nicht geprüft.")) }
    }

    private func findPictures(_ i: Int) { findPictures(i, buffers[i], [0..<buffers[i].count]) }
    /// - Parameter pieces: where `b` lies in the buffer. Excel cuts pictures into records of 8 kB, and the marks between them have to stay.
    private func findPictures(_ i: Int, _ b: [UInt8], _ pieces: [Range<Int>]) {
        func place(_ r: Range<Int>) -> [Range<Int>] {
            var at = 0, ranges: [Range<Int>] = []; for p in pieces { let cut = r.clamped(to: at..<(at + p.count)); if !cut.isEmpty { ranges.append((cut.lowerBound - at + p.lowerBound)..<(cut.upperBound - at + p.lowerBound)) }; at += p.count }; return ranges
        }
        func add(_ r: Range<Int>, _ ext: String, unpacked: Data? = nil) {
            pictures.append((i, place(r), unpacked == nil ? .plain : .packed)); children.append(ChildFile(name: "\(L("Picture", "Bild")) \(children.count + 1).\(ext)", data: unpacked ?? Data(b[r]), maxBytes: unpacked == nil ? r.count : nil))
        }
        func takeOut(_ r: Range<Int>, _ title: String) { let all = place(r); hidden[i, default: []] += all; wiped[metadata.count] = all.map { (i, $0, 0) }; metadata.append(MetadataItem(title, "PDF")) }
        var p = 0, pdfs: [Range<Int>] = []
        // Office for Mac puts the drawing into it a second time, as a PDF. Without that one the drawing itself is shown, and its text can be changed.
        if Self.isDrawing(b), b.u32(0) == 1 { while p + 8 <= b.count {
            let n = b.u32(p + 4); guard n >= 8, p + n <= b.count else { break }; defer { p += n }
            if b.u32(p) == 70, n > 40, b.starts("GDIC", at: p + 12), b.u32(p + 16) == 0x4000_0004 { pdfs.append((p + 12)..<(p + n)); takeOut((p + 12)..<(p + n), L("Second copy of the drawing", "Zweite Kopie der Zeichnung")) }
        } }
        p = 0
        while p + 8 < b.count {
            if let r = pdfs.first(where: { $0.contains(p) }) { p = r.upperBound; continue }
            if b[p] == 0x25, b.starts("%PDF-", at: p), let e = Self.pdfEnd(b, p) { takeOut(p..<e, L("Attached file", "Angehängte Datei")); p = e; continue }
            guard b[p] == 0xFF || b[p] == 0x89 else { p += 1; continue }
            if b.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], at: p) {
                var q = p + 8; while q + 12 <= b.count { let n = Int(b[q]) << 24 | Int(b[q + 1]) << 16 | Int(b[q + 2]) << 8 | Int(b[q + 3]); let end = b.starts("IEND", at: q + 4); q += 12 + n; if end { break } }
                if q <= b.count { add(p..<q, "png"); p = q; continue }
            } else if b.starts(with: [0xFF, 0xD8, 0xFF], at: p), let e = Self.jpegEnd(b, p) { add(p..<e, "jpg"); p = e; continue }
            p += 1
        }
        // Drawings (EMF, WMF, PICT) are compressed. The record in front of them says what it is.
        p = 0
        while p + 58 < b.count {
            guard b[p + 3] == 0xF0, let kind = [0xF01A_3D40: ("emf", 1), 0xF01A_3D50: ("emf", 2), 0xF01B_2160: ("wmf", 1), 0xF01B_2170: ("wmf", 2), 0xF01C_5420: ("pict", 1), 0xF01C_5430: ("pict", 2)][b.u32(p)] else { p += 1; continue }
            let head = p + 8 + 16 * kind.1, from = head + 34, size = b.u32(head), n = b.u32(head + 28); guard head + 34 < b.count, b[head + 32] == 0, n > 6, from + n <= b.count, size > 0, size < 500_000_000, let d = ZipArchive.inflate(Data(b[(from + 2)..<(from + n)]), size: size) else { p += 4; continue }
            add(from..<(from + n), kind.0, unpacked: d); p = from + n
        }
    }
    /// Spaces wherever `new` differs from `old`, also over the few letters in between that happen to be equal.
    private static func blanked(_ new: [UInt8], _ old: [UInt8]) -> [UInt8] {
        guard new.count == old.count else { return [UInt8](repeating: 0, count: new.count) }
        var b = new, last = -10; for k in b.indices where new[k] != old[k] { for j in (k - last <= 8 && (last + 1..<k).allSatisfy { old[$0] == 0 || old[$0] >= 0x20 } ? last + 1 : k)...k where b[j] != 0 { b[j] = 0x20 }; last = k }; return b
    }
    private static func pdfEnd(_ b: [UInt8], _ start: Int) -> Int? {
        var q = start + 5, end: Int?; while q + 5 <= b.count { if b[q] == 0x25 { if b.starts("%%EOF", at: q) { end = q + 5 } else if b.starts("%PDF-", at: q) { break } }; q += 1 }; return end
    }
    static func jpegEnd(_ b: [UInt8], _ start: Int) -> Int? {
        var q = start + 2
        while q + 1 < b.count {
            guard b[q] == 0xFF else { return nil }; let m = b[q + 1]
            if m == 0xFF { q += 1; continue }; if m == 0xD9 { return q + 2 }; guard q + 3 < b.count else { return nil }
            q += 2 + (Int(b[q + 2]) << 8 | Int(b[q + 3]))
            if m == 0xDA { while q + 1 < b.count, !(b[q] == 0xFF && b[q + 1] != 0 && !(b[q + 1] >= 0xD0 && b[q + 1] <= 0xD7)) { q += 1 } }
        }
        return nil
    }
    override func write(_ edits: Edits) async throws -> FileOutput {
        var out = buffers; var touched: [(Int, Range<Int>)] = []
        for (unit, list) in edits.texts { let s = sources[unit]
            for e in list {
                var u = Array(e.replacement.replacingOccurrences(of: "\n", with: " ").utf16); let n = e.range.length
                if u.count > n { u = Array(u[0..<n]) } else { u += [UInt16](repeating: 0x20, count: n - u.count) }
                let a = s.range.lowerBound + e.range.location * (s.wide ? 2 : 1)
                if s.wide { for (k, c) in u.enumerated() { out[s.buffer][a + k * 2] = UInt8(c & 255); out[s.buffer][a + k * 2 + 1] = UInt8(c >> 8) } }
                else { let d = String(decoding: u, as: UTF16.self).data(using: .windowsCP1252, allowLossyConversion: true) ?? Data(); for k in 0..<n { out[s.buffer][a + k] = k < d.count ? d[k] : 0x20 } }
                touched.append((s.buffer, a..<(a + n * (s.wide ? 2 : 1))))
            }
        }
        for m in edits.metadata { for (i, r, fill) in wiped[m] ?? [] { for k in r { out[i][k] = fill }; touched.append((i, r)) }
            // Marks such as the end of a paragraph stay, or Word can't open the file.
            for (i, r, wide) in blanked[m] ?? [] { if wide { for k in stride(from: r.lowerBound, to: r.upperBound - 1, by: 2) where out[i][k + 1] != 0 || out[i][k] >= 0x20 { out[i][k] = 0x20; out[i][k + 1] = 0 } } else { for k in r where out[i][k] >= 0x20 { out[i][k] = 0x20 } } }
        }
        for (c, new) in edits.children where c < pictures.count {
            let p = pictures[c], changed = try new.data(), room = p.ranges.reduce(0) { $0 + $1.count }; var d = [UInt8](changed)
            // Should it not fit any more, its changed words become spaces. If even that is too long, it is taken out: an empty one always fits.
            switch p.kept {
            case .plain: break
            case .text:
                let isWide = d.starts(with: [0xFF, 0xFE], at: 0), isWideBig = d.starts(with: [0xFE, 0xFF], at: 0)
                if d.count > room { d = [] }; while d.count < room { d += isWide ? [0x20, 0] : isWideBig ? [0, 0x20] : [0x20] }; if d.count > room { d = Array(d.prefix(room)) }
            case .packed: d = [UInt8]([d, Self.blanked(d, [UInt8](children[c].data)), [UInt8](repeating: 0, count: d.count)].lazy.compactMap { ZipArchive.tight(Data($0), room: room, window: 15) }.first ?? Data())
            case .office(let kind): d = [UInt8](try ZipArchive.filled(changed, to: room) ?? ZipArchive.filled(Self.emptyOffice(kind), to: room) ?? Data())
            }
            guard d.count <= room else { throw AnonymizerError.tooLarge(children[c].name) }
            d += [UInt8](repeating: 0, count: room - d.count); var at = 0
            for r in p.ranges { out[p.buffer].replaceSubrange(r, with: d[at..<(at + r.count)]); at += r.count; touched.append((p.buffer, r)) }
        }
        for v in edits.raw.sorted(by: { $0.count > $1.count }) { for e in [String.Encoding.utf8, .utf16LittleEndian, .windowsCP1252] {
            guard let old = v.data(using: e).map([UInt8].init), let new = Edits.filler(v).data(using: e).map([UInt8].init), old.count > 2, old.count == new.count else { continue }
            for i in out.indices { var at = 0; while let hit = out[i].firstRange(of: old, from: at) { at = hit + old.count; if Edits.cutsNumber(old, in: out[i], at: hit, step: e == .utf16LittleEndian ? 2 : 1) { continue }; out[i].replaceSubrange(hit..<at, with: new); touched.append((i, hit..<at)) } }
        } }
        switch kind {
        case .compound(let f): return FileOutput(f.rebuilt(Dictionary(uniqueKeysWithValues: out.indices.map { ($0, Data(out[$0])) })))
        case .oneNote: Self.repairOneNote(old: buffers[0], new: &out[0], touched: touched.map(\.1)); return FileOutput(Data(out[0]))
        case .unknown: return FileOutput(Data(out[0]))
        }
    }

    /// OneNote stores a checksum for objects that never change. Changed ones get a new one.
    private static func repairOneNote(old b: [UInt8], new: inout [UInt8], touched: [Range<Int>]) {
        let magic: [UInt8] = [0xC4, 0xF4, 0xF7, 0xF5, 0xB1, 0x7A, 0x56, 0xA4]; var at = 0
        while let f = b.firstRange(of: magic, from: at) {
            at = f + 8; var p = f + 16
            while p + 4 <= b.count {
                let h = b.u32(p), id = h & 0x3FF, size = h >> 10 & 0x1FFF, stp = h >> 23 & 3, cb = h >> 25 & 3
                guard id != 0, id != 0xFF, size >= 4, p + size <= b.count else { break }
                if id == 0xC4 || id == 0xC5 {
                    var q = p + 4; let start: Int, count: Int
                    switch stp { case 0: start = b.u64(q); q += 8; case 1: start = b.u32(q); q += 4; case 2: start = b.u16(q) * 8; q += 2; default: start = b.u32(q) * 8; q += 4 }
                    switch cb { case 0: count = b.u32(q); q += 4; case 1: count = b.u64(q); q += 8; case 2: count = Int(b[q]) * 8; q += 1; default: count = b.u16(q) * 8; q += 2 }
                    let hash = p + size - 16
                    if start >= 0, count > 0, start + count <= b.count, touched.contains(where: { $0.overlaps(start..<(start + count)) }), Array(Insecure.MD5.hash(data: b[start..<(start + count)])) == Array(b[hash..<(hash + 16)]) { new.replaceSubrange(hash..<(hash + 16), with: Array(Insecure.MD5.hash(data: new[start..<(start + count)]))) }
                }
                p += size
            }
        }
    }
    override func location(unit: Int) -> String? { places[unit] }
}

extension Array where Element == UInt8 {
    func starts(with s: [UInt8], at i: Int) -> Bool { i + s.count <= count && (0..<s.count).allSatisfy { self[i + $0] == s[$0] } }
}

extension MailFile {
    /// Outlook messages. The copy is a normal email file, because .msg can't be written safely.
    static func outlook(_ file: CompoundFile, name: String) throws -> MailFile {
        func value(_ base: String, _ id: String) -> String? {
            if let d = file.stream("\(base)__substg1.0_\(id)001F") { return String(data: d, encoding: .utf16LittleEndian)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0")) }
            if let d = file.stream("\(base)__substg1.0_\(id)001E") { return (String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252))?.trimmingCharacters(in: CharacterSet(charactersIn: "\0")) }
            return nil
        }
        func folders(_ prefix: String) -> [String] { Array(Set(file.streams.compactMap { s in s.path.hasPrefix(prefix) ? s.path.components(separatedBy: "/").first.map { $0 + "/" } : nil })).sorted() }
        func person(_ n: String?, _ a: String?) -> String { let n = n ?? "", a = a ?? ""; return a.isEmpty ? n : n.isEmpty || n == a ? a : "\"\(n.replacingOccurrences(of: "\"", with: ""))\" <\(a)>" }
        var to: [String] = [], cc: [String] = []; let ccNames = value("", "0E03") ?? ""
        for r in folders("__recip_version1.0_#") { let n = value(r, "3001"), a = value(r, "39FE") ?? value(r, "3003"); if let n, !n.isEmpty, ccNames.contains(n) { cc.append(person(n, a)) } else { to.append(person(n, a)) } }
        var date = ""
        if let p = file.stream("__properties_version1.0").map([UInt8].init) { for i in stride(from: 32, to: p.count - 15, by: 16) where p.u16(i) == 0x40 && p.u16(i + 2) == 0x39 { let t = Double(UInt64(bitPattern: Int64(p.u64(i + 8)))) / 1e7 - 11_644_473_600; let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"; f.timeZone = TimeZone(identifier: "UTC"); date = f.string(from: Date(timeIntervalSince1970: t)) } }
        let html = file.stream("__substg1.0_10130102").map { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .windowsCP1252) ?? "" } ?? value("", "1013")
        var text = value("", "1000")
        if text == nil, html == nil, let packed = file.stream("__substg1.0_10090102"), let rtf = unpackRTF([UInt8](packed)) { text = RTFFile(Data(rtf)).units.map(\.text).joined(separator: "\n") }
        var attachments: [(String, Data)] = [], skipped = false
        for a in folders("__attach_version1.0_#") { let n = value(a, "3707") ?? value(a, "3704") ?? value(a, "3001") ?? "\(L("Attachment", "Anhang")) \(attachments.count + 1)"; if let d = file.stream("\(a)__substg1.0_37010102") { attachments.append((n, d)) } else { skipped = true } }
        let sender = value("", "5D01") ?? value("", "0C1F")
        let mail = MailFile(headers: [("From", person(value("", "0C1A"), sender?.contains("@") == true ? sender : nil)), ("To", to.joined(separator: ", ")), ("Cc", cc.joined(separator: ", ")), ("Subject", value("", "0037") ?? ""), ("Date", date)], text: text, html: html, attachments: attachments)
        mail.newExtension = "eml"; mail.notes.append(L("The copy is an .eml file, which every mail app opens.", "Die Kopie ist eine .eml-Datei, die jedes Mailprogramm öffnet."))
        if skipped { mail.coverage = .partial; mail.notes.append(L("An attached Outlook message was left out of the copy.", "Eine angehängte Outlook-Nachricht fehlt in der Kopie.")) }
        return mail
    }
    private static func unpackRTF(_ b: [UInt8]) -> [UInt8]? {
        guard b.count > 16 else { return nil }; if b.u32(8) == 0x414C454D { return Array(b[16...]) }; guard b.u32(8) == 0x75465A4C else { return nil }
        var window = [UInt8](repeating: 0, count: 4096), w = 0, out: [UInt8] = []; let start = "{\\rtf1\\ansi\\mac\\deff0\\deftab720{\\fonttbl;}{\\f0\\fnil \\froman \\fswiss \\fmodern \\fscript \\fdecor MS Sans SerifSymbolArialTimes New RomanCourier{\\colortbl\\red0\\green0\\blue0\r\n\\par \\pard\\plain\\f0\\fs20\\b\\i\\u\\tab\\tx"
        for c in start.utf8 { window[w] = c; w += 1 }; var i = 16
        while i < b.count { let control = b[i]; i += 1; for bit in 0..<8 where i < b.count { if control >> bit & 1 == 0 { let c = b[i]; i += 1; out.append(c); window[w] = c; w = (w + 1) & 4095 } else { guard i + 1 < b.count else { return out }; let v = Int(b[i]) << 8 | Int(b[i + 1]); i += 2; let o = v >> 4; if o == w { return out }; for k in 0..<((v & 15) + 2) { let c = window[(o + k) & 4095]; out.append(c); window[w] = c; w = (w + 1) & 4095 } } } }
        return out
    }
}

/// Pages, Numbers and Keynote. The text sits in compressed objects; it is replaced with text of the same size.
final class IWorkFile: OpenFile, @unchecked Sendable {
    private let zip: ZipArchive
    private var archives: [String: [UInt8]] = [:], sources: [(part: String, range: Range<Int>)] = [], childPart: [Int: String] = [:], previews: Set<String> = [], previewItem = -1
    init(_ zip: ZipArchive, name: String) throws {
        self.zip = zip; super.init(); coverage = .partial; var flow = 0
        for e in zip.entries where !e.isFolder {
            let l = e.name.lowercased()
            if l.hasSuffix(".iwa") {
                guard let raw = Self.unpack([UInt8](try zip.data(of: e))) else { throw AnonymizerError.unreadable(name) }
                archives[e.name] = raw; flow += 1; objects(raw, part: e.name, flow: flow)
            } else if l.hasPrefix("preview") || l.contains("quicklook/") { previews.insert(e.name) }
            else if l == "index.zip" { let inner = children.count; childPart[inner] = e.name; children.append(ChildFile(name: e.name, data: try zip.data(of: e))) }
            else if l.hasPrefix("data/") || l.contains("/data/") || l.hasPrefix("metadata/") { childPart[children.count] = e.name; children.append(ChildFile(name: (e.name as NSString).lastPathComponent, data: try zip.data(of: e))) }
        }
        if !previews.isEmpty { previewItem = metadata.count; metadata.append(MetadataItem(L("Preview picture", "Vorschaubild"), L("small picture of the first page", "kleines Bild der ersten Seite"))) }
        notes.append(L("Pages, Numbers or Keynote: replacements keep the length of the original.", "Pages, Numbers oder Keynote: Der Ersatz ist so lang wie das Original."))
    }

    /// Objects, one after the other: header length, header, then the messages the header lists.
    private func objects(_ b: [UInt8], part: String, flow: Int) {
        var p = 0
        while p < b.count, let (n, q) = Self.varint(b, p), q + n <= b.count {
            var total = 0; let header = q..<(q + n); Self.fields(b, header) { f, r, v in if f == 2, let r { Self.fields(b, r) { g, _, w in if g == 3 { total += w } } }; _ = v }
            let body = header.upperBound..<min(header.upperBound + total, b.count); message(b, body, part: part, flow: flow, depth: 0); p = body.upperBound; if n == 0 && total == 0 { break }
        }
    }
    private func message(_ b: [UInt8], _ r: Range<Int>, part: String, flow: Int, depth: Int) {
        Self.fields(b, r) { _, sub, _ in
            guard let sub, sub.count > 1 else { return }
            if let s = String(validating: b[sub], as: UTF8.self), !s.unicodeScalars.contains(where: { $0.value < 32 && $0.value != 9 && $0.value != 10 && $0.value != 13 && $0.value != 5 || $0.value == 0xFFFC && s.count == 1 }), s.unicodeScalars.contains(where: { $0.properties.isAlphabetic || $0.value >= 0x30 && $0.value <= 0x39 }) {
                // Long text is cut into paragraphs.
                var at = sub.lowerBound; for line in s.split(separator: "\n", omittingEmptySubsequences: false) { let n = line.utf8.count; if n > 1 { var u = TextUnit(String(line), role: s.contains("\n") || s.contains(" ") ? .prose : .value, flow: s.contains("\n") ? sources.count : -1); u.fixedLength = true; u.flow = s.contains("\n") ? sub.lowerBound + flow << 32 : -1; units.append(u); sources.append((part, at..<(at + n))) }; at += n + 1 }
            } else if depth < 24, Self.isMessage(b, sub) { message(b, sub, part: part, flow: flow, depth: depth + 1) }
        }
    }
    private static func varint(_ b: [UInt8], _ at: Int) -> (Int, Int)? { var v: UInt64 = 0, s: UInt64 = 0, i = at; while i < b.count, s < 64 { v |= UInt64(b[i] & 127) << s; i += 1; if b[i - 1] < 128 { return v > 1 << 40 ? (Int(truncatingIfNeeded: v), i) : (Int(v), i) }; s += 7 }; return nil }
    @discardableResult private static func fields(_ b: [UInt8], _ r: Range<Int>, _ visit: (Int, Range<Int>?, Int) -> Void) -> Bool {
        var p = r.lowerBound
        while p < r.upperBound {
            guard let (tag, q) = varint(b, p), tag > 7, tag >> 3 < 1 << 29 else { return false }
            switch tag & 7 {
            case 0: guard let (v, e) = varint(b, q), e <= r.upperBound else { return false }; visit(tag >> 3, nil, v); p = e
            case 1: p = q + 8; case 5: p = q + 4
            case 2: guard let (n, e) = varint(b, q), n >= 0, e + n <= r.upperBound else { return false }; visit(tag >> 3, e..<(e + n), n); p = e + n
            default: return false
            }
        }
        return p == r.upperBound
    }
    private static func isMessage(_ b: [UInt8], _ r: Range<Int>) -> Bool { fields(b, r) { _, _, _ in } }

    static func unpack(_ b: [UInt8]) -> [UInt8]? {
        var out: [UInt8] = [], p = 0
        while p + 4 <= b.count {
            let n = Int(b[p + 1]) | Int(b[p + 2]) << 8 | Int(b[p + 3]) << 16; guard b[p] == 0, p + 4 + n <= b.count else { return nil }
            let end = p + 4 + n, base = out.count; guard let (size, start) = varint(b, p + 4) else { return nil }; var i = start; out.reserveCapacity(base + size)
            while i < end {
                let t = Int(b[i]); i += 1; var length: Int, offset: Int
                switch t & 3 {
                case 0: length = t >> 2; if length >= 60 { let k = length - 59; length = 0; guard i + k <= end else { return nil }; for j in 0..<k { length |= Int(b[i + j]) << (8 * j) }; i += k }; length += 1; guard i + length <= end else { return nil }; out += b[i..<(i + length)]; i += length; continue
                case 1: length = (t >> 2 & 7) + 4; guard i < end else { return nil }; offset = (t >> 5) << 8 | Int(b[i]); i += 1
                case 2: length = (t >> 2) + 1; offset = b.u16(i); i += 2
                default: length = (t >> 2) + 1; offset = b.u32(i); i += 4
                }
                guard offset > 0, offset <= out.count - base else { return nil }; for _ in 0..<length { out.append(out[out.count - offset]) }
            }
            guard out.count - base == size else { return nil }; p = end
        }
        return out
    }
    /// Valid Snappy without compression; the ZIP around it doesn't compress either, so files grow a little.
    static func pack(_ b: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [], p = 0
        while p < b.count {
            let n = min(65536, b.count - p); var c: [UInt8] = [], v = n; while v > 127 { c.append(UInt8(v & 127 | 128)); v >>= 7 }; c.append(UInt8(v))
            c += [61 << 2, UInt8((n - 1) & 255), UInt8((n - 1) >> 8)]; c += b[p..<(p + n)]
            out += [0, UInt8(c.count & 255), UInt8(c.count >> 8 & 255), UInt8(c.count >> 16)]; out += c; p += n
        }
        return out
    }

    /// Text of exactly `n` UTF-8 bytes.
    static func fit(_ s: String, _ n: Int) -> [UInt8] { var u = Array(s.replacingOccurrences(of: "\n", with: " ").utf8); if u.count > n { u = Array(u[0..<n]); while !u.isEmpty, String(validating: u, as: UTF8.self) == nil { u.removeLast() } }; return u + [UInt8](repeating: 0x20, count: n - u.count) }

    override func write(_ edits: Edits) async throws -> FileOutput {
        var parts = archives
        for (unit, list) in edits.texts { let (part, r) = sources[unit], text = units[unit].text as NSString
            for e in list { let a = r.lowerBound + text.substring(to: e.range.location).utf8.count, n = text.substring(with: e.range).utf8.count; parts[part]!.replaceSubrange(a..<(a + n), with: Self.fit(e.replacement, n)) } }
        var z = ZipArchive.Writer(); let dropPreviews = edits.metadata.contains(previewItem), back = Dictionary(uniqueKeysWithValues: childPart.map { ($1, $0) })
        for e in zip.entries where !e.isFolder && !(dropPreviews && previews.contains(e.name)) {
            let data: Data = if let a = archives[e.name] { parts[e.name]! == a ? try zip.data(of: e) : Data(Self.pack(parts[e.name]!)) } else if let c = back[e.name], let new = edits.children[c] { try new.data() } else { try zip.data(of: e) }
            z.add(e.name, data, store: true)
        }
        return FileOutput(z.finish())
    }
}
