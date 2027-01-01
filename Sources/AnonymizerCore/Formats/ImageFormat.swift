import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Photos, scans and screenshots. The copy is drawn anew, so previews, depth maps and hidden data can't survive.
final class ImageFile: OpenFile, @unchecked Sendable {
    private let source: CGImageSource, type: String, original: Data
    private(set) var frames = 1
    var pageCount: Int { frames }
    private var lines: [(page: Int, line: SeenLine)] = []
    /// Which stored properties belong to which detail on screen.
    private var properties: [(dictionary: CFString, keys: [String])] = []
    var maxBytes: Int?
    var keepsFormat = false

    init(_ data: Data, name: String) throws {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil), let t = CGImageSourceGetType(s) as String? else { throw AnonymizerError.unreadable(name) }
        source = s; type = t; original = data; super.init(); frames = [UTType.gif, .png, .tiff, .webP].contains(where: { $0.identifier == t }) ? CGImageSourceGetCount(s) : 1
        guard image(0) != nil else { throw AnonymizerError.unreadable(name) }
        readDetails(data)
    }

    /// The picture as people see it, upright.
    func image(_ i: Int, limit: Int? = nil) -> CGImage? {
        let p = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any], o = p?[kCGImagePropertyOrientation] as? Int ?? 1
        if o == 1, limit == nil { return CGImageSourceCreateImageAtIndex(source, i, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
        let side = max(p?[kCGImagePropertyPixelWidth] as? Int ?? 8000, p?[kCGImagePropertyPixelHeight] as? Int ?? 8000)
        return CGImageSourceCreateThumbnailAtIndex(source, i, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: min(limit ?? side, side)] as CFDictionary)
    }

    override func analyze(_ context: ReadContext) async throws {
        var flow = 0
        for f in 0..<frames {
            try Task.checkCancellation()
            guard let image = image(f) else { coverage = .partial; notes.append(L("Picture \(f + 1) in this file can’t be read and was not checked.", "Bild \(f + 1) in dieser Datei ist nicht lesbar und wurde nicht geprüft.")); continue }
            let key = context.readings.page(f, of: context.id), known = context.textOnly ? context.readings.lines(key) : nil, start = flow
            var seen = PictureContent(lines: known ?? []); if known == nil { seen = try await PictureReader.read(image, objects: !context.textOnly); context.readings.store(key, seen.lines) }
            for l in PageLayout.read(seen.lines, aspect: CGFloat(image.width) / CGFloat(image.height)) { units.append(TextUnit(l.line.text, role: l.isLabel ? .header : l.key != nil ? .value : .prose, key: l.key, flow: l.key != nil || l.isLabel ? -1 : start + l.group, column: l.column.map { f * 1000 + $0 })); lines.append((f, l.line)); flow = max(flow, start + l.group + 1) }
            objects += seen.objects.map { var o = $0; o.region.page = f; return o }
            context.progress(Double(f + 1) / Double(frames))
        }
    }

    // MARK: Hidden details

    private func readDetails(_ data: Data) {
        guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return }
        func dict(_ k: CFString) -> [String: Any] { p[k] as? [String: Any] ?? [:] }
        func put(_ title: String, _ d: CFString, _ keys: [CFString], value: String? = nil) {
            let all = dict(d), present = keys.map { $0 as String }.filter { all[$0] != nil }; guard !present.isEmpty else { return }
            let v = value ?? present.map { Self.describe(all[$0]!) }.filter { !$0.isEmpty }.joined(separator: ", "); guard !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if let i = metadata.firstIndex(where: { $0.name == title && $0.value == v }) { _ = i }
            properties.append((d, present)); metadata.append(MetadataItem(title, v))
        }
        let gps = dict(kCGImagePropertyGPSDictionary)
        if !gps.isEmpty { let la = gps[kCGImagePropertyGPSLatitude as String], lo = gps[kCGImagePropertyGPSLongitude as String]; put(L("Location", "Aufnahmeort"), kCGImagePropertyGPSDictionary, gps.keys.map { $0 as CFString }, value: la != nil && lo != nil ? "\(la!) \(gps[kCGImagePropertyGPSLatitudeRef as String] ?? ""), \(lo!) \(gps[kCGImagePropertyGPSLongitudeRef as String] ?? "")" : L("position data", "Positionsdaten")) }
        put(L("Camera", "Kamera"), kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFHostComputer])
        put(L("Camera owner and serial numbers", "Kamerabesitzer und Seriennummern"), kCGImagePropertyExifDictionary, [kCGImagePropertyExifCameraOwnerName, kCGImagePropertyExifBodySerialNumber, kCGImagePropertyExifLensSerialNumber, kCGImagePropertyExifImageUniqueID])
        put(L("Date taken", "Aufnahmedatum"), kCGImagePropertyExifDictionary, [kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifDateTimeDigitized, kCGImagePropertyExifSubsecTimeOriginal, kCGImagePropertyExifOffsetTime, kCGImagePropertyExifOffsetTimeOriginal])
        put(L("Date changed", "Änderungsdatum"), kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFDateTime])
        put(L("Author", "Urheber"), kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFCopyright])
        put(L("Description", "Beschreibung"), kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFImageDescription, kCGImagePropertyTIFFDocumentName])
        put(L("Comment", "Kommentar"), kCGImagePropertyExifDictionary, [kCGImagePropertyExifUserComment])
        put("Software", kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFSoftware])
        let iptc = dict(kCGImagePropertyIPTCDictionary); put(L("Press details", "Pressedaten"), kCGImagePropertyIPTCDictionary, iptc.keys.sorted().map { $0 as CFString })
        let png = dict(kCGImagePropertyPNGDictionary).keys.filter { !["InterlaceType", "sRGBIntent", "Gamma", "Chromaticities", "XPixelsPerMeter", "YPixelsPerMeter", "DelayTime", "LoopCount", "UnclampedDelayTime", "FrameInfo", "CanvasPixelWidth", "CanvasPixelHeight"].contains($0) }
        put(L("Text in the file", "Text in der Datei"), kCGImagePropertyPNGDictionary, png.sorted().map { $0 as CFString })
        put(L("Lens and exposure", "Objektiv und Belichtung"), kCGImagePropertyExifDictionary, [kCGImagePropertyExifLensModel, kCGImagePropertyExifLensMake, kCGImagePropertyExifExposureTime, kCGImagePropertyExifFNumber, kCGImagePropertyExifISOSpeedRatings, kCGImagePropertyExifFocalLength, kCGImagePropertyExifFlash])
        // Everything that can't be kept anyway.
        if p[kCGImagePropertyMakerAppleDictionary] != nil { other(L("Camera maker’s data", "Daten des Kameraherstellers"), L("shot numbers, focus, motion", "Aufnahmenummern, Fokus, Bewegung")) }
        if let m = CGImageSourceCopyMetadataAtIndex(source, 0, nil), let x = CGImageMetadataCreateXMPData(m, nil) as Data?, let s = String(data: x, encoding: .utf8), s.contains("xmpMM:") || s.contains("dc:") || s.contains("photoshop:") || s.contains("Iptc4xmp") { other("XMP", L("edit history, IDs, names", "Bearbeitungsverlauf, IDs, Namen")) }
        for (k, t) in [(kCGImageAuxiliaryDataTypeDepth, L("Depth map", "Tiefenbild")), (kCGImageAuxiliaryDataTypeDisparity, L("Depth map", "Tiefenbild")), (kCGImageAuxiliaryDataTypePortraitEffectsMatte, L("Cut-out of the person", "Umriss der Person"))] where CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, k) != nil { other(t, L("second, hidden picture", "zweites, verstecktes Bild")) }
        if type == UTType.jpeg.identifier, let e = BinaryFile.jpegEnd([UInt8](data), 0), data.count - e > 200 { other(L("Data after the picture", "Daten hinter dem Bild"), "\((data.count - e) / 1024) kB") }
    }
    private func other(_ t: String, _ v: String) { guard !metadata.contains(where: { $0.name == t }) else { return }; properties.append(("" as CFString, [])); metadata.append(MetadataItem(t, v)) }
    private static func describe(_ v: Any) -> String { if let a = v as? [Any] { return a.map(describe).joined(separator: ", ") }; if let d = v as? [String: Any] { return d.values.map(describe).joined(separator: ", ") }; if let n = v as? NSNumber, !(v is String) { return n.stringValue.count > 8 ? String(format: "%.4f", n.doubleValue) : n.stringValue }; return "\(v)" }

    // MARK: Places

    override func regions(unit: Int, range: NSRange) -> [Region] { guard unit < lines.count else { return [] }; let l = lines[unit]; return [Region(page: l.page, quad: l.line.quad(range).grown(0.1))] }

    private func covers(_ edits: Edits, page: Int) -> [(quad: Quad, label: String?)] {
        var out: [(quad: Quad, label: String?)] = []
        for (unit, list) in edits.texts where unit < lines.count && lines[unit].page == page { for e in list { out.append((lines[unit].line.quad(e.range).grown(0.14).straight, edits.drawsLabels ? e.label ?? e.replacement : nil)) } }
        for r in edits.extra where r.page == page { out.append((r.quad, nil)) }
        for i in edits.objects where i < objects.count && objects[i].region.page == page { if let q = Cover.quad(for: objects[i], edits.faceCover) { out.append((q, nil)) } }
        return out
    }

    /// The covered picture, also for the preview on screen.
    func render(_ edits: Edits, page: Int, scale: CGFloat = 1) -> CGImage? {
        guard let image = image(page) else { return nil }
        return Self.redraw(image, scale: scale, covers: covers(edits, page: page))
    }
    static func redraw(_ image: CGImage, scale: CGFloat = 1, covers: [(quad: Quad, label: String?)]) -> CGImage? {
        let w = max(1, Int(CGFloat(image.width) * scale)), h = max(1, Int(CGFloat(image.height) * scale)), gray = image.colorSpace?.model == .monochrome && covers.allSatisfy { _ in true }, alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let space = gray ? CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)! : image.colorSpace?.isWideGamutRGB == true ? CGColorSpace(name: CGColorSpace.displayP3)! : CGColorSpace(name: CGColorSpace.sRGB)!
        let info = gray && !alpha ? CGImageAlphaInfo.none : alpha ? .premultipliedLast : .noneSkipLast
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: gray && alpha ? CGColorSpace(name: CGColorSpace.sRGB)! : space, bitmapInfo: info.rawValue) else { return nil }
        c.interpolationQuality = .high; c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); Cover.draw(covers, in: c, size: CGSize(width: w, height: h)); return c.makeImage()
    }

    override func write(_ edits: Edits) async throws -> FileOutput {
        // RAW, WebP and other formats macOS can't write become PNG or JPEG.
        let writable = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []), first = image(0)!, isPhoto = first.width * first.height > 3_000_000 && [.none, .noneSkipFirst, .noneSkipLast].contains(first.alphaInfo)
        let canWrite = writable.contains(type) && UTType(type)?.conforms(to: .rawImage) != true, target = canWrite ? type : isPhoto ? UTType.jpeg.identifier : UTType.png.identifier
        let newExtension = canWrite ? nil : isPhoto ? "jpg" : "png"
        var kept: [CFString: [String: Any]] = [:]; let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        for (i, prop) in properties.enumerated() where !edits.metadata.contains(i) && prop.keys.count > 0 { for k in prop.keys { kept[prop.dictionary, default: [:]][k] = (p[prop.dictionary] as? [String: Any])?[k] } }

        func encode(quality: Double, scale: CGFloat) throws -> Data {
            let out = NSMutableData(); guard let d = CGImageDestinationCreateWithData(out, target as CFString, frames, nil) else { throw AnonymizerError.unreadable("image") }
            let whole = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] ?? [:]
            for k in [kCGImagePropertyGIFDictionary, kCGImagePropertyPNGDictionary] { if let g = whole[k] as? [CFString: Any], let loop = g[kCGImagePropertyGIFLoopCount] { CGImageDestinationSetProperties(d, [k: [kCGImagePropertyGIFLoopCount: loop]] as CFDictionary) } }
            for f in 0..<frames {
                guard let image = render(edits, page: f, scale: scale) else { continue }
                var props: [CFString: Any] = kept.reduce(into: [:]) { $0[$1.key] = $1.value }; props[kCGImageDestinationLossyCompressionQuality] = quality; props[kCGImagePropertyOrientation] = 1
                let fp = CGImageSourceCopyPropertiesAtIndex(source, f, nil) as? [CFString: Any] ?? [:]
                for k in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] { props[k] = fp[k] }
                if target == UTType.tiff.identifier { var t = props[kCGImagePropertyTIFFDictionary] as? [String: Any] ?? [:]; t[kCGImagePropertyTIFFCompression as String] = 5; props[kCGImagePropertyTIFFDictionary] = t }
                for k in [kCGImagePropertyGIFDictionary, kCGImagePropertyPNGDictionary] { if let g = fp[k] as? [CFString: Any], let t = g[kCGImagePropertyGIFUnclampedDelayTime] ?? g[kCGImagePropertyGIFDelayTime] { var x = props[k] as? [String: Any] ?? [:]; x[kCGImagePropertyGIFDelayTime as String] = t; props[k] = x } }
                CGImageDestinationAddImage(d, image, props as CFDictionary)
            }
            guard CGImageDestinationFinalize(d) else { throw AnonymizerError.unreadable("image") }; return out as Data
        }
        var quality = 0.92, scale: CGFloat = 1, data = try encode(quality: quality, scale: scale)
        // Pictures inside binary files must not get larger.
        if let maxBytes { while data.count > maxBytes, scale > 0.05 { if quality > 0.5, target == UTType.jpeg.identifier { quality -= 0.12 } else { scale *= 0.85 }; data = try encode(quality: quality, scale: scale) } }
        if let maxBytes, data.count > maxBytes, target == UTType.png.identifier {
            // Tiny drawings: without its notes the old file is small enough; with a cover it is written as plainly as possible.
            if edits.objects.isEmpty, edits.texts.isEmpty, edits.extra.isEmpty { data = Self.withoutNotes(original) }
            var s: CGFloat = 1; while data.count > maxBytes, s > 0.01 { if let i = render(edits, page: 0, scale: s) { data = Self.plainPNG(i) }; s /= 2 }
        }
        return FileOutput(data, newExtension: newExtension)
    }

    private static func chunk(_ kind: String, _ body: Data) -> Data { func be(_ v: UInt32) -> Data { Data([UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }; let k = Data(kind.utf8) + body; return be(UInt32(body.count)) + k + be(ZipArchive.crc32(k)) }
    private static let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    /// A PNG with nothing but what is needed to draw it.
    static func withoutNotes(_ png: Data) -> Data {
        let b = [UInt8](png); var out = signature, at = 8
        while at + 12 <= b.count { let n = Int(b[at]) << 24 | Int(b[at + 1]) << 16 | Int(b[at + 2]) << 8 | Int(b[at + 3]), end = at + 12 + n; guard end <= b.count else { break }; if ["IHDR", "PLTE", "tRNS", "IDAT", "IEND", "sRGB", "gAMA", "pHYs", "acTL", "fcTL", "fdAT"].contains(String(decoding: b[(at + 4)..<(at + 8)], as: UTF8.self)) { out += b[at..<end] }; at = end }
        return out
    }
    /// 8 bit gray, no color profile, no details.
    static func plainPNG(_ image: CGImage) -> Data {
        let w = image.width, h = image.height; var gray = [UInt8](repeating: 0, count: w * h)
        gray.withUnsafeMutableBytes { p in if let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) { c.setFillColor(gray: 1, alpha: 1); let r = CGRect(x: 0, y: 0, width: w, height: h); c.fill(r); c.draw(image, in: r) } }
        var rows = Data(); for y in 0..<h { rows.append(0); rows += gray[(y * w)..<((y + 1) * w)] }
        // Every row starts with a zero. Deflate needs 65 bytes to be worth it; below that a stored block does.
        var body = Data([0x78, 0x01]); if let d = ZipArchive.deflate(rows) { body += d } else { let n = rows.count; for at in stride(from: 0, to: n, by: 65535) { let part = rows[at..<min(at + 65535, n)], c = part.count; body += [at + c == n ? 1 : 0, UInt8(c & 255), UInt8(c >> 8), UInt8(~c & 255), UInt8(~c >> 8 & 255)]; body += part } }
        var a: UInt32 = 1, s: UInt32 = 0; for v in rows { a = (a + UInt32(v)) % 65521; s = (s + a) % 65521 }; let sum = s << 16 | a; body += [UInt8(sum >> 24), UInt8(sum >> 16 & 255), UInt8(sum >> 8 & 255), UInt8(sum & 255)]
        func be(_ v: Int) -> Data { Data([UInt8(v >> 24 & 255), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }
        return signature + chunk("IHDR", be(w) + be(h) + Data([8, 0, 0, 0, 0])) + chunk("IDAT", body) + chunk("IEND", Data())
    }
}
