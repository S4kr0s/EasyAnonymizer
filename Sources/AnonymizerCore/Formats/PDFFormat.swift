import CoreGraphics
import CoreText
import Foundation
import PDFKit

/// PDFs. Pages with something to hide become pictures with solid boxes and a searchable layer of the remaining text.
/// Just drawing boxes over a PDF would leave the text underneath.
final class PDFFile: OpenFile, @unchecked Sendable {
    let document: PDFDocument
    private enum Source { case text(page: Int, start: Int), seen(page: Int, line: SeenLine), field(page: Int, quad: Quad) }
    private var sources: [Source] = [], attributes: [Int: String] = [:], mustDraw: Set<Int> = [], readings = Readings(), id = ""

    init(_ data: Data, name: String) throws {
        guard let d = PDFDocument(data: data), d.pageCount > 0 || d.isLocked else { throw AnonymizerError.unreadable(name) }
        if d.isLocked, !d.unlock(withPassword: "") { throw AnonymizerError.locked(name) }
        document = d; super.init()
        for (k, t) in [(PDFDocumentAttribute.authorAttribute, L("Author", "Autor")), (.titleAttribute, L("Title", "Titel")), (.subjectAttribute, L("Subject", "Thema")), (.keywordsAttribute, L("Keywords", "Stichwörter")), (.creatorAttribute, L("Made with", "Erstellt mit")), (.producerAttribute, L("PDF software", "PDF-Software")), (.creationDateAttribute, L("Created", "Erstellt")), (.modificationDateAttribute, L("Changed", "Geändert"))] {
            guard let v = d.documentAttributes?[k] else { continue }; let s = (v as? [String])?.joined(separator: ", ") ?? "\(v)"; if !s.isEmpty { attributes[metadata.count] = k.rawValue as? String ?? "\(k.rawValue)"; metadata.append(MetadataItem(t, s)) }
        }
        var comments: [String] = [], files = 0
        for i in 0..<d.pageCount { for a in d.page(at: i)?.annotations ?? [] where a.type != "Link" && a.type != "Widget" && a.type != "Popup" { let c = [a.userName, a.contents].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ": "); if !c.isEmpty { comments.append(c) }; if a.type == "FileAttachment" { files += 1 } } }
        if !comments.isEmpty { metadata.append(MetadataItem(L("Comments", "Kommentare"), comments.joined(separator: " · "))) }
        if let c = d.documentRef?.catalog { var n: CGPDFDictionaryRef?, e: CGPDFDictionaryRef?; if CGPDFDictionaryGetDictionary(c, "Names", &n), let n, CGPDFDictionaryGetDictionary(n, "EmbeddedFiles", &e) { files += 1 } }
        if files > 0 { metadata.append(MetadataItem(L("Attached files", "Angehängte Dateien"), L("not copied", "werden nicht übernommen"))) }
        if d.outlineRoot?.numberOfChildren ?? 0 > 0 { metadata.append(MetadataItem(L("Bookmarks", "Lesezeichen"), (0..<d.outlineRoot!.numberOfChildren).compactMap { d.outlineRoot!.child(at: $0)?.label }.joined(separator: " · "))) }
        notes.append(L("Links and form fields become plain content.", "Links und Formularfelder werden zu normalem Inhalt."))
    }

    func size(_ i: Int) -> CGSize { guard let p = document.page(at: i) else { return .zero }; let b = p.bounds(for: .cropBox); return p.rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width) }

    func image(_ i: Int, pixels: CGFloat) -> CGImage? { let s = size(i); return image(i, scale: pixels / max(s.width, s.height, 1)) }
    private func image(_ i: Int, scale: CGFloat, covers: [(quad: Quad, label: String?)] = [], part: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> CGImage? {
        guard let page = document.page(at: i) else { return nil }; let s = size(i), w = max(1, Int(s.width * scale * part.width)), h = max(1, Int(s.height * scale * part.height))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.saveGState(); c.scaleBy(x: CGFloat(w) / s.width / part.width, y: CGFloat(h) / s.height / part.height); c.translateBy(x: -part.minX * s.width, y: -(1 - part.maxY) * s.height); page.draw(with: .cropBox, to: c); c.restoreGState()
        Cover.draw(covers, in: c, size: CGSize(width: w, height: h)); return c.makeImage()
    }
    /// From the page's own space to 0...1 with origin top left, turned like on screen.
    private func quad(_ r: CGRect, _ page: PDFPage, _ s: CGSize) -> Quad { let t = r.applying(page.transform(for: .cropBox)); return Quad(CGRect(x: t.minX / s.width, y: 1 - t.maxY / s.height, width: t.width / s.width, height: t.height / s.height)) }

    override func analyze(_ context: ReadContext) async throws {
        let n = document.pageCount; readings = context.readings; id = context.id
        // Two pages ahead, because reading a picture takes longer than drawing it.
        var ahead: [Int: Task<PictureContent, any Error>] = [:]; defer { ahead.values.forEach { $0.cancel() } }
        func look(_ i: Int) {
            let key = readings.page(i, of: id); if context.textOnly, let known = readings.lines(key) { ahead[i] = Task { PictureContent(lines: known) }; return }
            // Pictures are looked at as sharp as they are: a scan like the original scan, a small photo enlarged.
            let s = size(i), side = max(s.width, s.height, 1), photos = document.page(at: i).flatMap { p in p.pageRef.map { PDFPhotos.find($0).map { (place: self.quad($0.place, p, s).bounds.intersection(CGRect(x: 0, y: 0, width: 1, height: 1)), scale: $0.pixels.width * $0.pixels.height / max($0.place.width * $0.place.height, 0.01)) } } } ?? []
            var scale = 2400 / side; if let scan = photos.first(where: { !$0.place.isNull && $0.place.width * $0.place.height > 0.6 }) { let own = scan.scale.squareRoot(); if own * side > 1100, own * side < 5000 { scale = own } }
            guard let image = image(i, scale: scale) else { ahead[i] = Task { throw Recognition.Failed() }; return }
            let parts = context.textOnly ? [] : photos.filter { !$0.place.isNull && $0.place.width > 0.02 && $0.place.height > 0.02 && $0.scale.squareRoot() > scale * 1.25 }.prefix(40).compactMap { p -> (CGRect, CGImage)? in
                let best = min(p.scale.squareRoot(), 4000 / max(p.place.width * s.width, p.place.height * s.height)); return self.image(i, scale: best, part: p.place).map { (p.place, $0) }
            }
            // A page that brings its text along isn't a scan lying on its side.
            let turns = (document.page(at: i)?.string?.count ?? 0) < 200
            ahead[i] = Task { [readings] in
                var c = try await PictureReader.read(image, objects: !context.textOnly, turns: turns)
                for (place, photo) in parts { c.add(try await PictureReader.read(photo, turns: false), at: place, aspect: s.width / max(s.height, 1)) }
                readings.store(key, c.lines); return c
            }
        }
        for i in 0..<n {
            try Task.checkCancellation(); for k in i..<min(i + 3, n) where ahead[k] == nil { look(k) }
            guard let page = document.page(at: i) else { coverage = .partial; notes.append(L("Page \(i + 1) can’t be read and was not checked.", "Seite \(i + 1) ist nicht lesbar und wurde nicht geprüft.")); continue }
            let s = size(i), text = page.string ?? "", ns = text as NSString; var boxes: [(CGRect, String)] = [], at = 0
            for line in text.components(separatedBy: "\n") {
                let length = (line as NSString).length
                if length > 0 { units.append(TextUnit(line, role: .prose, flow: i * 1000)); sources.append(.text(page: i, start: at)); directions[[i, at]] = direction(page, at, length, s); if let sel = page.selection(for: NSRange(location: at, length: min(length, ns.length - at))) { boxes.append((quad(sel.bounds(for: page), page, s).bounds, line)) } }
                at += length + 1
            }
            for a in page.annotations where a.type == "Widget" { if let v = a.widgetStringValue, !v.isEmpty { units.append(TextUnit(v, role: .value, key: a.fieldName, flow: -1)); sources.append(.field(page: i, quad: quad(a.bounds, page, s))); boxes.append((quad(a.bounds, page, s).bounds, v)) } }
            // The page is also looked at: scans, pictures, and text that is only drawn.
            if let seen = try await ahead[i]?.value {
                ahead[i] = nil; var fresh: [SeenLine] = []
                for l in seen.lines {
                    let b = l.quad.bounds, under = boxes.filter { PictureReader.overlap($0.0, b) > 0.5 }
                    if !under.isEmpty, Self.similar(under.map(\.1).joined(separator: " "), l.text) { continue }
                    fresh.append(l)
                }
                for l in PageLayout.read(fresh, aspect: s.width / max(s.height, 1)) { units.append(TextUnit(l.line.text, role: l.isLabel ? .header : l.key != nil ? .value : .prose, key: l.key, flow: l.key != nil || l.isLabel ? -1 : i * 1000 + 1 + l.group, column: l.column.map { i * 1000 + $0 })); sources.append(.seen(page: i, line: l.line)) }
                objects += seen.objects.map { var o = $0; o.region.page = i; return o }
            }
            if Self.hasPhotoDetails(page) { mustDraw.insert(i) }
            context.progress(Double(i + 1) / Double(n))
        }
        if !mustDraw.isEmpty { metadata.append(MetadataItem(L("Photo details", "Fotodetails"), L("hidden data in embedded photos", "versteckte Daten in eingebetteten Fotos"))) }
    }
    /// Is this text already covered by the text layer?
    static func similar(_ a: String, _ b: String) -> Bool {
        func words(_ s: String) -> Set<String> { Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)) }
        let x = words(a), y = words(b); guard !y.isEmpty else { return true }
        if y.isSubset(of: x) { return true }
        let l = a.lowercased().filter { $0.isLetter || $0.isNumber }, r = b.lowercased().filter { $0.isLetter || $0.isNumber }; if l.contains(r) { return true }
        // Read with a wrong letter or two: "hafore echeduling" is "before scheduling".
        func pairs(_ s: String) -> [String: Int] { let c = Array(s); var out: [String: Int] = [:]; for i in c.indices.dropLast() { out[String(c[i...(i + 1)]), default: 0] += 1 }; return out }
        guard r.count > 5 else { return false }; let p = pairs(l), q = pairs(r); return q.reduce(0) { $0 + min($1.value, p[$1.key] ?? 0) } * 10 > (r.count - 1) * 7
    }
    /// Which way a line of text runs on screen: 0 to the right, 1 down, 2 to the left, 3 up.
    private var directions: [[Int]: Int] = [:]    // [page, start of the line]
    private func direction(_ page: PDFPage, _ start: Int, _ length: Int, _ s: CGSize) -> Int {
        guard length > 2 else { return (page.rotation / 90 + 4) % 4 }
        let a = quad(page.characterBounds(at: start), page, s).bounds, b = quad(page.characterBounds(at: start + min(length, 12) - 1), page, s).bounds, dx = (b.midX - a.midX) * s.width, dy = (b.midY - a.midY) * s.height
        return abs(dx) >= abs(dy) ? dx < 0 ? 2 : 0 : dy > 0 ? 1 : 3
    }
    /// The same box, with its corners named by the text: `a` is where the first letter begins.
    private static func turned(_ q: Quad, _ direction: Int) -> Quad { let p = q.points; return Quad(p[direction], p[(direction + 1) % 4], p[(direction + 2) % 4], p[(direction + 3) % 4]) }

    /// Photos in a PDF keep their camera data, even the position. Then the page has to be drawn anew.
    private static func hasPhotoDetails(_ page: PDFPage) -> Bool {
        guard let d = page.pageRef?.dictionary else { return false }; var found = false
        func look(_ resources: CGPDFDictionaryRef, _ depth: Int) {
            var x: CGPDFDictionaryRef?; guard depth < 4, CGPDFDictionaryGetDictionary(resources, "XObject", &x), let x else { return }
            CGPDFDictionaryApplyBlock(x, { _, object, _ in
                var s: CGPDFStreamRef?; guard !found, CGPDFObjectGetValue(object, .stream, &s), let s, let sd = CGPDFStreamGetDictionary(s) else { return true }
                var kind: UnsafePointer<CChar>?; CGPDFDictionaryGetName(sd, "Subtype", &kind)
                if kind.map({ String(cString: $0) }) == "Form" { var r: CGPDFDictionaryRef?; if CGPDFDictionaryGetDictionary(sd, "Resources", &r), let r { look(r, depth + 1) } }
                else { var m: CGPDFStreamRef?; if CGPDFDictionaryGetStream(sd, "Metadata", &m) { found = true }; var f = CGPDFDataFormat.raw; if let data = CGPDFStreamCopyData(s, &f) as Data?, f == .jpegEncoded, data.prefix(200_000).range(of: Data("Exif\0".utf8)) != nil || data.prefix(200_000).range(of: Data("http://ns.adobe.com/xap".utf8)) != nil { found = true } }
                return true
            }, nil)
        }
        var r: CGPDFDictionaryRef?; var node: CGPDFDictionaryRef? = d
        while let n = node { if CGPDFDictionaryGetDictionary(n, "Resources", &r), let r { look(r, 0); break }; var p: CGPDFDictionaryRef?; node = CGPDFDictionaryGetDictionary(n, "Parent", &p) ? p : nil }
        return found
    }

    override func regions(unit: Int, range: NSRange) -> [Region] {
        guard unit < sources.count else { return [] }
        switch sources[unit] {
        case .text(let i, let start): guard let page = document.page(at: i), let s = page.selection(for: NSRange(location: start + range.location, length: range.length)) else { return [] }
            let way = directions[[i, start]] ?? 0; return s.selectionsByLine().map { Region(page: i, quad: Self.turned(quad($0.bounds(for: page), page, size(i)), way)) }.filter { $0.quad.bounds.width > 0 }
        case .seen(let i, let line): return [Region(page: i, quad: line.quad(range).grown(0.1))]
        case .field(let i, let q): return [Region(page: i, quad: q)]
        }
    }
    private func page(ofUnit unit: Int) -> Int? { guard unit < sources.count else { return nil }; return switch sources[unit] { case .text(let i, _): i; case .seen(let i, _): i; case .field(let i, _): i } }
    override func location(unit: Int) -> String? { guard let p = page(ofUnit: unit) else { return nil }; return document.pageCount > 1 ? L("Page \(p + 1)", "Seite \(p + 1)") : nil }

    private func covers(_ edits: Edits, page: Int) -> [(quad: Quad, label: String?)] {
        var out: [(quad: Quad, label: String?)] = []
        for (unit, list) in edits.texts where self.page(ofUnit: unit) == page { for e in list { for r in regions(unit: unit, range: e.range) { out.append((r.quad.grown(0.06).straight, edits.drawsLabels ? e.label ?? e.replacement : nil)) } } }
        for r in edits.extra where r.page == page { out.append((r.quad.grown(0.1), nil)) }
        for i in edits.objects where objects[i].region.page == page { if let q = Cover.quad(for: objects[i], edits.faceCover) { out.append((q, nil)) } }
        return out
    }
    var pageCount: Int { document.pageCount }
    func render(_ edits: Edits, page: Int, pixels: CGFloat) -> CGImage? { let s = size(page); return image(page, scale: pixels / max(s.width, s.height, 1), covers: covers(edits, page: page)) }

    override func write(_ edits: Edits) async throws -> FileOutput {
        let out = NSMutableData(); var info: [CFString: Any] = [:]
        for (i, k) in attributes where !edits.metadata.contains(i) { let v = metadata[i].value; switch k { case "Author": info[kCGPDFContextAuthor] = v; case "Title": info[kCGPDFContextTitle] = v; case "Subject": info[kCGPDFContextSubject] = v; case "Creator": info[kCGPDFContextCreator] = v; case "Keywords": info[kCGPDFContextKeywords] = v; default: break } }
        guard let consumer = CGDataConsumer(data: out), let c = CGContext(consumer: consumer, mediaBox: nil, info as CFDictionary) else { throw AnonymizerError.unreadable("PDF") }
        var touched: Set<Int> = Set(edits.objects.map { objects[$0].region.page }); for unit in edits.texts.keys { switch sources[unit] { case .text(let i, _): touched.insert(i); case .seen(let i, _): touched.insert(i); case .field(let i, _): touched.insert(i) } }; for r in edits.extra { touched.insert(r.page) }
        for i in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: i) else { continue }; let s = size(i); var box = CGRect(origin: .zero, size: s)
            c.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
            if touched.contains(i) || mustDraw.contains(i) {
                let scale = min(240 / 72, 7000 / max(s.width, s.height)); let image = image(i, scale: scale, covers: covers(edits, page: i))
                if let image { c.draw(Self.packed(image), in: box) }
                textLayer(edits, page: i, in: c, size: s)
            } else { page.draw(with: .cropBox, to: c) }
            c.endPDFPage()
        }
        c.closePDF(); Self.clean(out)
        // Pages without a new cover look like before, so nobody has to read them again.
        if !id.isEmpty { readings.name(Readings.fingerprint(out as Data), pages: (0..<document.pageCount).map { i in let k = covers(edits, page: i).map { "\($0.quad)\($0.label ?? "")" }.sorted(); return "\(id)|\(i)" + (k.isEmpty ? "" : "|" + Readings.fingerprint(Data(k.joined().utf8))) }) }
        return FileOutput(out as Data)
    }
    /// macOS writes its version and today's date into every PDF.
    private static func clean(_ d: NSMutableData) {
        let all = NSRange(location: 0, length: d.length)
        for (name, text) in [("/Producer", "EasyAnonymizer"), ("/CreationDate", "D:20000101000000Z00'00'"), ("/ModDate", "D:20000101000000Z00'00'")] {
            var from = 0
            while true { let r = d.range(of: Data(name.utf8), options: [], in: NSRange(location: from, length: all.length - from)); guard r.location != NSNotFound else { break }; from = NSMaxRange(r)
                let p = d.bytes.assumingMemoryBound(to: UInt8.self); while from < d.length, [0x20, 0x0A, 0x0D, 0x09].contains(p[from]) { from += 1 }; guard from < d.length, p[from] == 0x28 else { continue }; from += 1; var e = from, deep = 0; while e < d.length, !(p[e] == 0x29 && deep == 0) { if p[e] == 0x5C { e += 2; continue }; if p[e] == 0x28 { deep += 1 } else if p[e] == 0x29 { deep -= 1 }; e += 1 }
                guard e - from < 300 else { continue }; var new = Array(text.utf8.prefix(e - from)); new += [UInt8](repeating: 0x20, count: e - from - new.count); d.replaceBytes(in: NSRange(location: from, length: e - from), withBytes: new)
            }
        }
    }
    /// Text pages are smaller and sharper without JPEG, photos the other way round. Takes what is smaller.
    private static func packed(_ image: CGImage) -> CGImage {
        let w = image.width, h = image.height, d = NSMutableData(); var photo: CGImage?
        if let dest = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil) { CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary); if CGImageDestinationFinalize(dest), let p = CGDataProvider(data: d) { photo = CGImage(jpegDataProviderSource: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent) } }
        guard let raw = image.dataProvider?.data as Data?, image.bitsPerPixel == 32, raw.count >= image.bytesPerRow * h else { return photo ?? image }
        var gray = Data(count: w * h), color = Data(count: w * h * 3), colored = 0
        raw.withUnsafeBytes { (p: UnsafeRawBufferPointer) in gray.withUnsafeMutableBytes { (g: UnsafeMutableRawBufferPointer) in color.withUnsafeMutableBytes { (o: UnsafeMutableRawBufferPointer) in
            // 16 steps of gray and 32 of every color are plenty for text, and they compress well.
            for y in 0..<h { var i = y * image.bytesPerRow, k = y * w; for _ in 0..<w {
                let r = Int(p[i]), v = Int(p[i + 1]), b = Int(p[i + 2]); if max(r, v, b) - min(r, v, b) > 14 { colored += 1 }
                g[k] = UInt8(((r * 3 + v * 6 + b) / 10 * 15 + 127) / 255 * 17); o[k * 3] = UInt8((r * 31 + 127) / 255 * 255 / 31); o[k * 3 + 1] = UInt8((v * 31 + 127) / 255 * 255 / 31); o[k * 3 + 2] = UInt8((b * 31 + 127) / 255 * 255 / 31)
                i += 4; k += 1
            } }
        } } }
        let isGray = colored * 2000 < w * h, plain = isGray ? gray : color; guard let size = ZipArchive.deflate(plain)?.count, size < d.length || photo == nil, let provider = CGDataProvider(data: plain as CFData) else { return photo ?? image }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: isGray ? 8 : 24, bytesPerRow: isGray ? w : w * 3, space: isGray ? CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)! : CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) ?? photo ?? image
    }
    /// Invisible words at their old places, so the page can still be searched, copied and read by software.
    private func textLayer(_ edits: Edits, page: Int, in c: CGContext, size s: CGSize) {
        c.saveGState(); c.setTextDrawingMode(.invisible); let font = CTFontCreateWithName("Helvetica" as CFString, 10, nil)
        let hidden = edits.extra.filter { $0.page == page }.map { $0.quad.grown(0.1).bounds }
        func put(_ word: String, _ q: Quad) {
            guard !word.isEmpty, !hidden.contains(where: { PictureReader.overlap(q.bounds, $0) > 0.3 }) else { return }; let l = CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), w = CTLineGetTypographicBounds(l, nil, nil, nil)
            // Along the text, also on a turned page.
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * s.width, y: (1 - p.y) * s.height) }; let o = at(q.d), e = at(q.c), t = at(q.a), length = hypot(e.x - o.x, e.y - o.y), height = hypot(t.x - o.x, t.y - o.y); guard w > 0, length > 0, height > 0 else { return }
            c.saveGState(); c.translateBy(x: o.x + (t.x - o.x) * 0.22, y: o.y + (t.y - o.y) * 0.22); c.rotate(by: atan2(e.y - o.y, e.x - o.x)); c.scaleBy(x: length / w, y: height / 12); c.textMatrix = .identity; c.textPosition = .zero; CTLineDraw(l, c); c.restoreGState()
        }
        for (u, source) in sources.enumerated() {
            switch source { case .text(let i, _) where i == page: break; case .seen(let i, _) where i == page: break; case .field(let i, _) where i == page: break; default: continue }
            let ns = units[u].text as NSString, list = (edits.texts[u] ?? []).sorted { $0.range.location < $1.range.location }
            for e in list { if let r = regions(unit: u, range: e.range).first { put(e.replacement.replacingOccurrences(of: "\n", with: " "), r.quad) } }
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byWords, .substringNotRequired]) { _, r, whole, _ in
                guard !list.contains(where: { NSIntersectionRange($0.range, r).length > 0 }) else { return }
                // Punctuation that sticks to the word comes along.
                var a = r.location, z = r.location + r.length; while a > whole.location, ns.character(at: a - 1) > 32 { a -= 1 }; while z < whole.location + whole.length, ns.character(at: z) > 32 { z += 1 }
                let full = NSRange(location: a, length: z - a), use = list.contains { NSIntersectionRange($0.range, full).length > 0 } ? r : full
                if let q = self.regions(unit: u, range: use).first?.quad { put(ns.substring(with: use) + " ", q) }
            }
        }
        c.restoreGState()
    }
}
