import CoreGraphics
import Foundation

/// What the review screen shows of a file.
public extension Job {
    enum PreviewKind: Equatable, Sendable { case text, pages(Int), film(seconds: Double), nothing }
    /// A place in a picture that belongs to a finding.
    struct Box: Identifiable, Sendable { public var id: Int; public var finding: Int; public var quad: Quad; public var isOn: Bool }
    /// A piece of text with its findings marked.
    struct TextPart: Sendable {
        public struct Mark: Sendable { public var range: NSRange; public var finding: Int; public var isOn: Bool; public var replacement: String? }
        public var location: String?
        public var text: String
        public var marks: [Mark]
        /// A row of a table: columns only line up without line breaks.
        public var isRow = false
    }

    func previewKind(_ node: Int) -> PreviewKind {
        guard nodes.indices.contains(node) else { return .nothing }
        switch nodes[node].file {
        case let f as ImageFile: return .pages(max(1, f.pageCount))
        case let f as PDFFile: return .pages(max(1, f.pageCount))
        case let f as MediaFile: return f.isFilm ? .film(seconds: f.duration) : .nothing
        case let f: return f.units.contains { !$0.text.isEmpty && $0.role != .technical } ? .text : .nothing
        }
    }

    /// One page or picture; with `covered` the way it will look in the copy.
    func picture(node: Int, page: Int, pixels: CGFloat, covered: Bool) -> CGImage? {
        let e = covered ? edits()[node] : Edits()
        switch nodes[node].file {
        case let f as ImageFile: guard let i = f.render(Edits(), page: page) else { return nil }; let s = min(1, pixels / CGFloat(max(i.width, i.height))); return covered || s < 1 ? f.render(e, page: page, scale: s) : i
        case let f as PDFFile: return f.render(e, page: page, pixels: pixels)
        default: return nil
        }
    }
    func filmPicture(node: Int, at t: Double, covered: Bool) async -> CGImage? {
        guard let f = nodes[node].file as? MediaFile else { return nil }; return await f.frame(at: t, covered ? edits()[node] : nil)
    }

    /// Everything found on a page, also what is switched off.
    func boxes(node: Int, page: Int) -> [Box] {
        let file = nodes[node].file; var out: [Box] = []
        for f in findings { for o in f.occurrences where o.file == node { switch o.place {
            case .object(let i): let v = file.objects[i]; if v.region.page == page, let q = Cover.quad(for: v, options.faceCover) { out.append(Box(id: out.count, finding: f.id, quad: q, isOn: f.isOn)) }
            case .text(let u, let r): for g in file.regions(unit: u, range: r) where g.page == page { out.append(Box(id: out.count, finding: f.id, quad: g.quad, isOn: f.isOn)) }
            case .metadata: break
        } } }
        return out
    }
    func filmBoxes(node: Int, at t: Double) -> [Box] {
        guard let file = nodes[node].file as? MediaFile else { return [] }; var out: [Box] = []
        for f in findings where f.category != .voice {
            var e = Edits(); e.faceCover = options.faceCover
            for o in f.occurrences where o.file == node { switch o.place { case .object(let i): e.objects.insert(i); case .text(let u, let r): e.texts[u, default: []].append(TextEdit(range: r, replacement: "")); case .metadata: break } }
            for q in file.covers(e, at: t) { out.append(Box(id: out.count, finding: f.id, quad: q, isOn: f.isOn)) }
        }
        return out
    }
    /// Where a finding is first seen in a file: the page, or the moment in a film.
    func firstPage(_ finding: Int, node: Int) -> Int? {
        let file = nodes[node].file
        for o in findings[finding].occurrences where o.file == node { switch o.place { case .object(let i): return file.objects[i].region.page; case .text(let u, let r): if let p = file.regions(unit: u, range: r).first?.page { return p }; case .metadata: break } }
        return nil
    }
    func firstMoment(_ finding: Int, node: Int) -> Double? {
        guard let file = nodes[node].file as? MediaFile else { return nil }
        for o in findings[finding].occurrences where o.file == node { switch o.place { case .object(let i): if let k = file.objects[i].track?.keys { return k[k.count / 2].time }; case .text(let u, _): return file.moment(unit: u); case .metadata: break } }
        return nil
    }

    /// The readable text of a file. Stops after `limit` characters, starting with the parts where something was found.
    func textParts(node: Int, limit: Int = 300_000) -> (parts: [TextPart], isComplete: Bool) {
        let file = nodes[node].file, all = edits()[node]; var marks: [Int: [TextPart.Mark]] = [:]
        for f in findings { for o in f.occurrences where o.file == node { if case .text(let u, let r) = o.place { marks[u, default: []].append(.init(range: r, finding: f.id, isOn: f.isOn, replacement: nil)) } } }
        // Code and data look the way they do in any editor.
        if let f = file as? SplicedFile, !(file is PackageFile), f.buffers.count == 1, !["html", "htm", "xhtml", "rtf"].contains((nodes[node].name as NSString).pathExtension.lowercased()) { return source(f, node, all, limit) }
        var parts: [TextPart] = [], used = 0, complete = true, cells: [(sheet: String, row: Int, column: Int, part: TextPart)] = []
        for (u, unit) in file.units.enumerated() where !unit.text.isEmpty && (unit.role != .technical || marks[u] != nil) {
            let kept = Self.shown(marks[u] ?? [], all.texts[u] ?? [])
            // Links between the parts of a package, Word's citation style ("APA") and other inner workings interest nobody unless something was found there.
            if kept.isEmpty, file is PackageFile, unit.role != .prose, let key = unit.key, Self.isInner(unit.text) || key.hasPrefix("Sources.") { continue }
            if used > limit { if kept.isEmpty { complete = false; continue }; if used > limit * 2 { complete = false; break } }
            used += unit.text.utf16.count; var place = file.location(unit: u); if place == "Text" { place = nil }; if file is PackageFile { if place == nil || place == unit.key { place = unit.key.flatMap(Self.inner) } } else if file is MailFile { place = unit.key.flatMap(Self.header) } else if unit.role == .value, let k = unit.key, place == nil || !k.hasSuffix(place!) && !place!.hasSuffix(k) { place = [place, k].compactMap { $0 }.joined(separator: " · ") }
            var text = unit.text, shown = kept.sorted { $0.range.location < $1.range.location }
            if unit.isDaySerial, let d = Double(unit.text) { text = Self.day(d); shown = shown.prefix(1).map { var m = $0; m.range = NSRange(location: 0, length: (text as NSString).length); m.replacement = m.replacement.flatMap(Double.init).map(Self.day) ?? m.replacement; return m } }
            if let c = file.location(unit: u).flatMap(Self.cell) { cells.append((c.sheet, c.row, c.column, TextPart(location: nil, text: text.replacingOccurrences(of: "\n", with: " "), marks: shown))); continue }
            parts.append(TextPart(location: place, text: text, marks: shown))
        }
        return (Self.grid(cells) + parts, complete)
    }
    /// Names from inside an Office file, in words people know.
    /// The lines at the top of a mail, in the user's language.
    private static func header(_ key: String) -> String? {
        switch key.lowercased() { case "display name": L("Name", "Name"); case "email": L("Email", "E-Mail"); case "subject": L("Subject", "Betreff"); case "date": L("Date", "Datum"); case "text", "body": nil; default: key }
    }
    private static func inner(_ key: String) -> String? {
        switch key.split(separator: ".").last.map(String.init) ?? key {
        case "formula1", "formula2": L("Drop-down list", "Auswahlliste")
        case "oddHeader", "evenHeader", "firstHeader": L("Header", "Kopfzeile")
        case "oddFooter", "evenFooter", "firstFooter": L("Footer", "Fußzeile")
        case "definedName": L("Named range", "Benannter Bereich")
        case "itemID": L("Hidden ID", "Versteckte Kennung")
        case "Target": L("Link target", "Linkziel")
        case "descr", "alt": L("Picture description", "Bildbeschreibung")
        default: nil
        }
    }
    private static func day(_ serial: Double) -> String { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none; f.timeZone = TimeZone(identifier: "UTC"); return f.string(from: Date(timeIntervalSince1970: (serial - 25569) * 86400)) }
    /// "Kunden, B12" → sheet, row and column.
    private static func cell(_ place: String) -> (sheet: String, row: Int, column: Int)? {
        guard let r = place.range(of: "[A-Z]{1,3}[0-9]{1,7}$", options: .regularExpression), r.lowerBound == place.startIndex || !place[place.index(before: r.lowerBound)].isLetter else { return nil }
        let letters = place[r].prefix { $0.isLetter }; return (place[..<r.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " ,!·")), Int(place[r].dropFirst(letters.count)) ?? 0, letters.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 })
    }
    /// Cells as rows with even columns.
    private static func grid(_ cells: [(sheet: String, row: Int, column: Int, part: TextPart)]) -> [TextPart] {
        var out: [TextPart] = []; var sheets: [String] = []; for c in cells where !sheets.contains(c.sheet) { sheets.append(c.sheet) }
        for s in sheets {
            let mine = cells.filter { $0.sheet == s }; var width: [Int: Int] = [:]; for c in mine { width[c.column] = min(34, max(width[c.column] ?? 3, (c.part.text as NSString).length)) }
            let columns = width.keys.sorted(); if !s.isEmpty { out.append(TextPart(location: nil, text: "▸ \(s)", marks: [])) }
            for (row, list) in Dictionary(grouping: mine, by: \.row).sorted(by: { $0.key < $1.key }) {
                var text = String(repeating: " ", count: max(0, 4 - "\(row)".count)) + "\(row)", marks: [TextPart.Mark] = []; let byColumn = Dictionary(list.map { ($0.column, $0.part) }) { a, _ in a }
                for c in columns {
                    text += "  "; guard let p = byColumn[c] else { text += String(repeating: " ", count: width[c]!); continue }; let start = (text as NSString).length, n = (p.text as NSString).length
                    marks += p.marks.map { var m = $0; m.range.location += start; return m }; text += p.text + String(repeating: " ", count: max(0, width[c]! - n))
                }
                out.append(TextPart(location: nil, text: text, marks: marks, isRow: true))
            }
        }
        return out
    }
    /// The file's own text with the finds marked in it.
    /// Exactly what the copy will change, so the preview and the file never differ ("BSNR 012345678" keeps its "BSNR"). What is off
    /// shows where nothing else does, the longer find first.
    static func shown(_ marks: [TextPart.Mark], _ edits: [TextEdit]) -> [TextPart.Mark] {
        func shared(_ m: TextPart.Mark, _ r: NSRange) -> Int { NSIntersectionRange(m.range, r).length }
        var out = edits.compactMap { e in marks.filter { $0.isOn && shared($0, e.range) > 0 }.max { (shared($0, e.range), -$0.range.length) < (shared($1, e.range), -$1.range.length) }.map { TextPart.Mark(range: e.range, finding: $0.finding, isOn: true, replacement: e.replacement) } }
        for m in marks.filter({ !$0.isOn }).sorted(by: { $0.range.length > $1.range.length }) where !out.contains(where: { shared($0, m.range) > 0 }) { out.append(m) }
        return out
    }
    private func source(_ file: SplicedFile, _ node: Int, _ all: Edits, _ limit: Int) -> (parts: [TextPart], isComplete: Bool) {
        let bytes = file.buffers[0].bytes; var end = min(bytes.count, limit); while end < bytes.count, end > 0, bytes[end] != 0x0A { end -= 1 }; if end == 0 { end = min(bytes.count, limit) }
        var found: [(range: Range<Int>, finding: Int, isOn: Bool, replacement: String?)] = []
        var units: [Int: [TextPart.Mark]] = [:]
        for f in findings { for o in f.occurrences where o.file == node { guard case .text(let u, let r) = o.place, (file.sources[u].segments.first?.rawOffset(0, in: bytes) ?? 0) <= end else { continue }
            units[u, default: []].append(.init(range: r, finding: f.id, isOn: f.isOn, replacement: nil)) } }
        for (u, list) in units { for m in Self.shown(list, all.texts[u] ?? []) {
            var e = Edits(); e.texts[u] = [TextEdit(range: m.range, replacement: "")]
            for (n, s) in file.splices(e)[0].enumerated() where s.range.upperBound <= end { found.append((s.range, m.finding, m.isOn, m.isOn ? (n == 0 ? m.replacement ?? "" : "") : nil)) }
        } }
        found.sort { ($0.range.lowerBound, $0.isOn ? 0 : 1, -$0.range.count) < ($1.range.lowerBound, $1.isOn ? 0 : 1, -$1.range.count) }
        var text = "", length = 0, at = 0, marks: [TextPart.Mark] = []
        func take(_ to: Int) { let s = String(decoding: bytes[at..<to], as: UTF8.self); text += s; length += s.utf16.count; at = to }
        for f in found where f.range.lowerBound >= at && !f.range.isEmpty { take(f.range.lowerBound); let start = length; take(f.range.upperBound); marks.append(.init(range: NSRange(location: start, length: length - start), finding: f.finding, isOn: f.isOn, replacement: f.replacement)) }
        take(end); return ([TextPart(location: nil, text: text, marks: marks)], end == bytes.count)
    }
    private static func isInner(_ s: String) -> Bool { s.hasPrefix("http://schemas.") || s.hasPrefix("http://purl.") || s.hasPrefix("http://www.w3.org/") || s.hasPrefix("{") && s.hasSuffix("}") || !s.contains(" ") && [".xml", ".rels", ".xsl", ".bin", ".png", ".jpeg", ".jpg", ".emf", ".wmf", ".vml"].contains { s.lowercased().hasSuffix($0) } }
    /// What each finding becomes, for the list: "Jonas Falk → Emil Brandt".
    func replacements() -> [Int: String] {
        let all = edits(); var out: [Int: String] = [:]
        // Pictures and pages get a bar, no new text.
        let drawn = Set(nodes.filter { switch $0.file { case is ImageFile, is PDFFile, is MediaFile: true; default: false } }.map(\.id))
        for f in findings where f.isOn { for o in f.occurrences where !drawn.contains(o.file) { guard case .text(let u, let r) = o.place, o.file < all.count, let e = all[o.file].texts[u]?.first(where: { $0.range == r }) else { continue }; if out[f.id] == nil { out[f.id] = e.replacement }; let old = o.file < nodes.count ? (nodes[o.file].file.units[u].text as NSString).substring(with: r) : ""; if old == f.value { out[f.id] = e.replacement; break } } }
        return out
    }
    /// The new file name, for the header of the review.
    func newName(node: Int) -> String { newPath(node, edits().last ?? Edits()).last ?? nodes[node].name }
}

/// macOS prepares its text recognition once per app, which takes about half a minute. Better before the first file than during it.
public enum TextRecognition {
    public static func prepare() async {
        await Task.detached(priority: .utility) {
            guard let c = CGContext(data: nil, width: 320, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 320, height: 80)); Cover.draw([(Quad(CGRect(x: 0.05, y: 0.2, width: 0.9, height: 0.6)), "Text 123")], in: c, size: CGSize(width: 320, height: 80))
            guard let i = c.makeImage() else { return }; _ = try? await Recognition.run { (try PictureReader.lines(in: i, fast: false, turns: false).count, try PlateModel.weak(in: i).count) }
        }.value
    }
}
