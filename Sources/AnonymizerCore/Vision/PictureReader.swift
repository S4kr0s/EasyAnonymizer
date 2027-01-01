import CoreGraphics
import CoreImage
import CoreML
import CoreText
import Foundation
import Vision

/// One line of text in a picture. Knows where every word is.
struct SeenLine: @unchecked Sendable {
    var text: String
    var quad: Quad
    var confidence: Float
    fileprivate var source: VNRecognizedText?
    fileprivate var map: @Sendable (CGPoint) -> CGPoint = { $0 }

    func mapped(_ f: @escaping @Sendable (CGPoint) -> CGPoint) -> SeenLine { var l = self; let map = map; l.map = { f(map($0)) }; l.quad = quad.mapped(f); return l }
    /// The place of a part of the line.
    func quad(_ range: NSRange) -> Quad {
        if range.location == 0, range.length >= (text as NSString).length { return quad }
        if let source, let r = Range(range, in: source.string), let box = try? source.boundingBox(for: r) { return Quad(map(box.topLeft), map(box.topRight), map(box.bottomRight), map(box.bottomLeft)) }
        // Without word positions: by share of the length.
        let n = CGFloat(max((text as NSString).length, 1)), a = CGFloat(range.location) / n, b = CGFloat(range.location + range.length) / n
        func mix(_ p: CGPoint, _ q: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t) }
        return Quad(mix(quad.a, quad.b, a), mix(quad.a, quad.b, b), mix(quad.d, quad.c, b), mix(quad.d, quad.c, a))
    }
}

struct PictureContent: Sendable {
    var lines: [SeenLine] = [], objects: [VisualObject] = []

    /// What was seen in an enlarged part of the picture. Things seen before count once.
    mutating func add(_ part: PictureContent, at place: CGRect, aspect: CGFloat) {
        @Sendable func out(_ p: CGPoint) -> CGPoint { CGPoint(x: place.minX + p.x * place.width, y: place.minY + p.y * place.height) }
        func quad(_ q: Quad) -> Quad { Quad(out(q.a), out(q.b), out(q.c), out(q.d)) }
        for var o in part.objects {
            o.region.quad = quad(o.region.quad); o.eyes = o.eyes.map(quad); o.person = o.person.map(quad)
            if let i = objects.firstIndex(where: { $0.category == o.category && PictureReader.overlap($0.region.quad.bounds, o.region.quad.bounds) > 0.4 }) { if objects[i].eyes == nil { objects[i] = o } } else { objects.append(o) }
        }
        for var l in part.lines { let map = l.map; l.map = { out(map($0)) }; l.quad = quad(l.quad); if let i = lines.firstIndex(where: { PictureReader.sameLine($0.quad, l.quad, aspect) }) { if l.confidence >= lines[i].confidence, l.text.count >= lines[i].text.count { lines[i] = l } } else { lines.append(l) } }
    }
}

/// Apple's recognition can fail: on a very busy Mac its models aren't ready in time, mostly the first time an app needs them.
/// "Couldn't look" must never pass for "nothing there", so it is asked again for about a minute, every other time on the processor alone. After that it's an error.
enum Recognition {
    struct Failed: Error {}
    private static let threads: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 8; q.qualityOfService = .userInitiated; return q }()

    /// Runs `work` on threads of its own. Vision waits for things that Swift's shared threads have to do; called from all of those at once it waits for itself, forever.
    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let answer = Answer<T>(), fault = fault
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                answer.wait(c); threads.addOperation { if !answer.isKnown { answer.give($fault.withValue(fault) { $isStopped.withValue({ answer.isKnown }) { Result { try work() } } }) } }
            }
        } onCancel: { answer.give(.failure(CancellationError())) }
    }
    /// The first answer counts, so stopping doesn't have to wait for Vision.
    final class Answer<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock(); private var result: Result<T, any Error>?, waiting: CheckedContinuation<T, any Error>?
        var isKnown: Bool { lock.withLock { result != nil } }
        func wait(_ c: CheckedContinuation<T, any Error>) { if let r = lock.withLock({ if result == nil { waiting = c }; return result }) { c.resume(with: r) } }
        func give(_ r: Result<T, any Error>) { let c: CheckedContinuation<T, any Error>? = lock.withLock { guard result == nil else { return nil }; result = r; defer { waiting = nil }; return waiting }; c?.resume(with: r) }
    }

    /// For tests: decides which attempts fail.
    @TaskLocal static var fault: (@Sendable (_ attempt: Int) -> Bool)?

    @TaskLocal private static var isStopped: @Sendable () -> Bool = { false }

    static let pauses: [Double] = [0, 1, 2, 4, 8, 15, 20]
    static func attempt<T>(_ work: (_ onProcessor: Bool) throws -> T) throws -> T {
        for (n, pause) in pauses.enumerated() {
            if let fault { if fault(n) { continue } } else if pause > 0 { Thread.sleep(forTimeInterval: pause) }
            if isStopped() { throw CancellationError() }
            if let out = try? work(n % 2 == 1) { return out }
        }
        throw Failed()
    }
    static func perform(_ requests: [VNRequest], on image: CGImage, _ turn: CGImagePropertyOrientation = .up) throws {
        var isMoved = false
        try attempt { onProcessor in
            if onProcessor || isMoved {
                for r in requests { for (stage, devices) in try r.supportedComputeStageDevices { let cpu = devices.first { if case .cpu = $0 { true } else { false } }; if !onProcessor || cpu != nil { r.setComputeDevice(onProcessor ? cpu : nil, for: stage) } } }
                isMoved = onProcessor
            }
            try VNImageRequestHandler(cgImage: image, orientation: turn).perform(requests)
        }
    }
}

/// Looks at a picture: text, faces, people, number plates and codes. Everything runs on this Mac.
enum PictureReader {
    static func read(_ image: CGImage, text: Bool = true, objects: Bool = true, turns: Bool = true) async throws -> PictureContent {
        try await withThrowingTaskGroup(of: PictureContent.self) { group in
            if text { group.addTask { PictureContent(lines: try await Recognition.run { try lines(in: image, turns: turns) }) } }
            if objects {
                group.addTask { PictureContent(objects: try await Recognition.run { try faces(in: image) }) }
                group.addTask { PictureContent(objects: try await Recognition.run { try plates(in: image) }) }
                group.addTask { PictureContent(objects: try await Recognition.run { try codes(in: image) }) }
            }
            var out = PictureContent(); for try await part in group { out.lines += part.lines; out.objects += part.objects }
            return out
        }
    }

    /// The whole picture, plus overlapping parts of a large one so that small things aren't missed.
    static func tiles(_ image: CGImage, size: Int, limit: Int = 12) -> [CGRect] {
        let w = image.width, h = image.height; var out = [CGRect(x: 0, y: 0, width: w, height: h)]
        guard max(w, h) > size * 3 / 2 else { return out }
        var step = size; func count(_ n: Int) -> Int { max(1, Int((Double(n) / (Double(step) * 0.85)).rounded(.up))) }
        while count(w) * count(h) > limit { step = step * 5 / 4 }
        let nx = count(w), ny = count(h), tw = min(step, w), th = min(step, h); guard nx * ny > 1 else { return out }
        for y in 0..<ny { for x in 0..<nx { out.append(CGRect(x: nx == 1 ? 0 : (w - tw) * x / (nx - 1), y: ny == 1 ? 0 : (h - th) * y / (ny - 1), width: tw, height: th)) } }
        return out
    }
    /// From Vision's space (0...1 of the tile, origin bottom left) to ours.
    private static func mapping(_ tile: CGRect, _ image: CGImage) -> @Sendable (CGPoint) -> CGPoint {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return { CGPoint(x: (tile.minX + $0.x * tile.width) / w, y: (tile.minY + (1 - $0.y) * tile.height) / h) }
    }

    // MARK: Text

    static func lines(in image: CGImage, fast: Bool = false, turns: Bool = true, thorough: Bool = true) throws -> [SeenLine] {
        guard image.width > 12, image.height > 12 else { return [] }
        var found: [SeenLine] = []; let aspect = CGFloat(image.width) / CGFloat(image.height)
        for (n, tile) in (fast ? [CGRect(x: 0, y: 0, width: image.width, height: image.height)] : tiles(image, size: 2400, limit: 9)).enumerated() {
            let part = n == 0 ? image : image.cropping(to: tile) ?? image
            for l in try recognize(part, .up, fast: fast, map: mapping(tile, image)) {
                // A text seen in the whole picture and in a part counts once; the surer reading wins.
                if let i = found.firstIndex(where: { sameLine($0.quad, l.quad, aspect) }) {
                    let old = found[i]; if l.text.count > old.text.count + 1 || (l.text.count >= old.text.count - 1 && l.confidence > old.confidence) { found[i] = l }
                } else { found.append(l) }
            }
        }
        // Photographed sideways or upside down? Such text is sometimes read as it is, but with lines left out.
        let sure = found.filter { $0.confidence >= 0.5 }.reduce(0) { $0 + $1.text.count }, all = found.reduce(0) { $0 + $1.text.count }, isTurned = !found.isEmpty && abs(PageLayout.angle(found, aspect: aspect)) > 0.9
        if turns, sure < 30 || sure * 2 < all || isTurned {
            for turn in [CGImagePropertyOrientation.right, .left, .down] {
                let quick = try recognize(image, turn, fast: false) { $0 }, good = quick.filter { $0.confidence >= 0.5 }.reduce(0) { $0 + $1.text.count }
                let ratio = turn == .down ? aspect : 1 / aspect, isUpright = !quick.isEmpty && abs(PageLayout.angle(quick.map { l in var l = l; l.quad = Quad(CGPoint(x: l.quad.a.x, y: 1 - l.quad.a.y), CGPoint(x: l.quad.b.x, y: 1 - l.quad.b.y), l.quad.c, l.quad.d); return l }, aspect: ratio)) < 0.8
                guard isTurned ? isUpright && good * 10 > sure * 9 : good > max(sure * 2, 12) else { continue }
                // Read again like an upright picture, with all its parts.
                let whole = CIImage(cgImage: image).oriented(turn); guard let upright = CIContext().createCGImage(whole, from: whole.extent) else { continue }
                @Sendable func back(_ p: CGPoint) -> CGPoint { let q = unturn(CGPoint(x: p.x, y: 1 - p.y), turn); return CGPoint(x: q.x, y: 1 - q.y) }
                let again = try lines(in: upright, turns: false, thorough: thorough).map { l in var l = l; let map = l.map; l.map = { back(map($0)) }; l.quad = Quad(back(l.quad.a), back(l.quad.b), back(l.quad.c), back(l.quad.d)); return l }
                // A page can hold both: a header the right way up and a card upside down.
                return again + found.filter { f in f.confidence >= 0.5 && !again.contains { sameLine($0.quad, f.quad, aspect) || overlap($0.quad.bounds, f.quad.bounds) > 0.5 } }
            }
        }
        if thorough, !fast { found += try missed(in: image, found, aspect) }
        return found
    }
    /// The reader sometimes skips a whole line that anybody can see. A second detector only looks for where text is; what has no reading yet is read again, enlarged.
    private static func missed(in image: CGImage, _ found: [SeenLine], _ aspect: CGFloat) throws -> [SeenLine] {
        let r = VNDetectTextRectanglesRequest(); try Recognition.perform([r], on: image)
        let map = mapping(CGRect(x: 0, y: 0, width: image.width, height: image.height), image), known = found.map(\.quad.bounds); var out: [SeenLine] = [], spots: [CGRect] = []
        for o in r.results ?? [] {
            let b = Quad(map(o.topLeft), map(o.topRight), map(o.bottomRight), map(o.bottomLeft)).bounds
            let covered = known.reduce(CGFloat(0)) { let i = $1.intersection(b); return $0 + (i.isNull ? 0 : i.width * i.height) }; if covered < b.width * b.height * 0.35 { spots.append(b) }
        }
        // Neighbours on one line belong together.
        var joined: [CGRect] = []; for s in spots.sorted(by: { $0.minX < $1.minX }) { if let i = joined.firstIndex(where: { abs($0.midY - s.midY) < min($0.height, s.height) * 0.6 && s.minX - $0.maxX < s.height * 3 / max(aspect, 0.1) }) { joined[i] = joined[i].union(s) } else { joined.append(s) } }
        for s in joined.prefix(60) {
            let area = CGRect(x: (s.minX - s.height) * CGFloat(image.width), y: (s.minY - s.height * 0.6) * CGFloat(image.height), width: (s.width + s.height * 2) * CGFloat(image.width), height: s.height * 2.2 * CGFloat(image.height)).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard area.width > 8, area.height > 8, let part = image.cropping(to: area) else { continue }; let k = max(1, min(4, 90 / area.height))
            guard let c = CGContext(data: nil, width: Int(area.width * k), height: Int(area.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
            c.interpolationQuality = .high; c.draw(part, in: CGRect(x: 0, y: 0, width: c.width, height: c.height)); guard let large = c.makeImage() else { continue }
            for l in try recognize(large, .up, fast: false, map: mapping(area, image)) where l.text.count > 1 && !(found + out).contains(where: { sameLine($0.quad, l.quad, aspect) }) { out.append(l) }
        }
        return out
    }
    /// A point in the turned picture, back in the stored one (both with origin bottom left).
    private static func unturn(_ p: CGPoint, _ o: CGImagePropertyOrientation) -> CGPoint {
        switch o { case .right: CGPoint(x: 1 - p.y, y: p.x); case .left: CGPoint(x: p.y, y: 1 - p.x); case .down: CGPoint(x: 1 - p.x, y: 1 - p.y); default: p }
    }
    private static let languages: [String] = {
        let wanted = ["de-DE", "en-US", "fr-FR", "es-ES", "it-IT", "pt-BR", "nl-NL", "pl-PL", "tr-TR", "sv-SE", "da-DK", "no-NO", "cs-CZ", "ro-RO", "uk-UA", "ru-RU", "zh-Hans", "ja-JP", "ko-KR", "ar-SA"]
        let r = VNRecognizeTextRequest(); let known = Set((try? r.supportedRecognitionLanguages()) ?? [])
        let first = Locale.preferredLanguages.compactMap { l in wanted.first { $0.prefix(2) == l.prefix(2) } }
        return (first + wanted).reduce(into: [String]()) { if known.isEmpty || known.contains($1), !$0.contains($1) { $0.append($1) } }
    }()
    private static func recognize(_ image: CGImage, _ turn: CGImagePropertyOrientation, fast: Bool, map: @escaping @Sendable (CGPoint) -> CGPoint) throws -> [SeenLine] {
        let r = VNRecognizeTextRequest(); r.recognitionLevel = fast ? .fast : .accurate; r.usesLanguageCorrection = !fast
        r.recognitionLanguages = Array(languages.prefix(8)); if !fast { r.automaticallyDetectsLanguage = true }
        try Recognition.perform([r], on: image, turn)
        return (r.results ?? []).compactMap { o in o.topCandidates(1).first.map { SeenLine(text: $0.string, quad: Quad(map(o.topLeft), map(o.topRight), map(o.bottomRight), map(o.bottomLeft)), confidence: $0.confidence, source: $0, map: map) } }
    }
    /// Two readings of one line? Measured along the line, because in a tilted photo the outer boxes of neighbours overlap.
    static func sameLine(_ a: Quad, _ b: Quad, _ aspect: CGFloat) -> Bool {
        func up(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * aspect, y: p.y) }; let p = a.points.map(up), q = b.points.map(up)
        let l = max(hypot(p[1].x - p[0].x, p[1].y - p[0].y), 1e-6), h = max(hypot(p[3].x - p[0].x, p[3].y - p[0].y), 1e-6), u = CGPoint(x: (p[1].x - p[0].x) / l, y: (p[1].y - p[0].y) / l)
        func along(_ c: CGPoint) -> CGFloat { (c.x - p[0].x) * u.x + (c.y - p[0].y) * u.y }
        let m = CGPoint(x: q.map(\.x).reduce(0, +) / 4, y: q.map(\.y).reduce(0, +) / 4), n = CGPoint(x: p.map(\.x).reduce(0, +) / 4, y: p.map(\.y).reduce(0, +) / 4)
        guard abs((m.x - n.x) * -u.y + (m.y - n.y) * u.x) < h * 0.55 else { return false }
        let x = q.map(along), from = max(0, x.min()!), to = min(l, x.max()!); return to - from > 0.4 * min(l, x.max()! - x.min()!)
    }
    static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat { let i = a.intersection(b); return i.isNull ? 0 : i.width * i.height / max(min(a.width * a.height, b.width * b.height), 1e-12) }

    // MARK: Faces and people

    /// Two detectors: a small network that also sees small, dark and turned faces, and Apple's, which knows very large ones.
    /// - Parameter inFilm: smaller parts, less sure ones too (to follow a known face), and Apple's only on the whole picture.
    /// - Parameter turns: in a film, whether to look for turned heads in this frame. A photo is always looked at in all four directions.
    static func faces(in image: CGImage, inFilm: Bool = false, turns: Bool = false) throws -> [VisualObject] {
        guard image.width > 20, image.height > 20 else { return [] }
        let aspect = CGFloat(image.width) / CGFloat(image.height); var found: [(object: VisualObject, isCut: Bool, isSure: Bool)] = []
        for (n, tile) in tiles(image, size: 640, limit: 24).enumerated() {
            guard let part = n == 0 ? image : image.cropping(to: tile) else { continue }
            // The network only knows upright faces. Of somebody lying down or upside down it takes the mouth for the eyes, but is less sure than with the picture turned.
            for (turn, f) in try (inFilm ? [0] : [0, 1, 2, 3]).flatMap({ t in try FaceModel.detect(part, threshold: inFilm ? 0.35 : 0.55, turn: t).map { (t, $0) } }) {
                // Hands and equipment look like faces more often in turned pictures. In a film the tracker decides, it sees more than one frame.
                let isSure = inFilm || f.score >= (turn == 0 ? faceNeeds(width: f.box.width * tile.width) : 0.8)
                let isCut = n > 0 && isCut(f.box, tile, image), map: (CGPoint) -> CGPoint = { CGPoint(x: (tile.minX + $0.x * tile.width) / CGFloat(image.width), y: (tile.minY + $0.y * tile.height) / CGFloat(image.height)) }
                let (face, eyes) = quads(f, map: map, aspect: aspect, tile: tile)
                var o = VisualObject(category: .face, title: L("Face", "Gesicht"), region: Region(quad: face), eyes: eyes); o.confidence = f.score
                if let i = found.firstIndex(where: { overlap($0.object.region.quad.bounds, face.bounds) > 0.5 }) { let sure = isSure || found[i].isSure; if (isCut ? 0 : 1, f.score) > (found[i].isCut ? 0 : 1, found[i].object.confidence) { found[i] = (o, isCut, sure) } else { found[i].isSure = sure } } else { found.append((o, isCut, isSure)) }
            }
        }
        var out = found.map(\.object), unsure = Set(found.indices.filter { !found[$0].isSure }), people: [Quad] = []
        for (n, tile) in (inFilm ? [CGRect(x: 0, y: 0, width: image.width, height: image.height)] : tiles(image, size: 1600)).enumerated() {
            let part = n == 0 ? image : image.cropping(to: tile) ?? image, map = mapping(tile, image)
            let landmarks = VNDetectFaceLandmarksRequest(), bodies = VNDetectHumanRectanglesRequest(); bodies.upperBodyOnly = false
            try Recognition.perform(n == 0 ? [landmarks, bodies] : [landmarks], on: part)
            for f in landmarks.results ?? [] {
                let face = faceQuad(f, map: map, tile: tile, aspect: aspect)
                if let i = out.firstIndex(where: { overlap($0.region.quad.bounds, face.bounds) > 0.4 }) {
                    // In a film the picture isn't turned: then Apple's knows better where the eyes of a tilted head are.
                    unsure.remove(i)
                    if out[i].confidence < 0.8 { out[i].confidence = 0.8; if inFilm { out[i].eyes = eyeBar(f, map: map, tile: tile, aspect: aspect) } }; continue
                }
                out.append(VisualObject(category: .face, title: L("Face", "Gesicht"), region: Region(quad: face), eyes: eyeBar(f, map: map, tile: tile, aspect: aspect)))
            }
            if n == 0 { people = (bodies.results ?? []).map { let b = $0.boundingBox; return Quad(map(CGPoint(x: b.minX, y: b.maxY)), map(CGPoint(x: b.maxX, y: b.maxY)), map(CGPoint(x: b.maxX, y: b.minY)), map(CGPoint(x: b.minX, y: b.minY))) } }
        }
        out = out.indices.filter { !unsure.contains($0) }.map { out[$0] }
        if inFilm, turns {
            var turned: [FaceModel.Face] = [], places: [VisualObject] = []
            for (n, tile) in tiles(image, size: 640, limit: 24).enumerated() {
                guard let part = n == 0 ? image : image.cropping(to: tile) else { continue }
                for t in 1...3 { for f in try FaceModel.detect(part, threshold: 0.6, turn: t) where n == 0 || !isCut(f.box, tile, image) { turned.append(f); places.append(face(f, tile, image, turn: t)) } }
            }
            for i in out.indices where out[i].eyes != nil {
                let b = out[i].region.quad.bounds; guard turned.indices.contains(where: { overlap(places[$0].region.quad.bounds, b) > 0.4 && turned[$0].score > out[i].confidence - 0.1 }) else { out[i].turn = 0; continue }
                out[i] = try checked(out[i], in: image)
            }
            // Somebody lying down or upside down may not look like a face at all to the upright network.
            for i in turned.indices.sorted(by: { turned[$0].score > turned[$1].score }) where turned[i].score >= 0.85 && !out.contains(where: { $0.eyes != nil && overlap($0.region.quad.bounds, places[i].region.quad.bounds) > 0.3 }) {
                var o = places[i]; if o.confidence < 0.9 { o.turn = -1; o.eyes = o.region.quad }; out.append(o)
            }
        }
        for i in out.indices { let b = out[i].region.quad.bounds; out[i].thumbnail = crop(image, b.insetBy(dx: -b.width * 0.1, dy: -b.height * 0.1)) }
        for q in people {
            // The person whose head is in the upper part of the box.
            let b = q.bounds, heads = out.indices.filter { i in let f = out[i].region.quad.bounds; return out[i].eyes != nil && out[i].person == nil && b.insetBy(dx: -0.01, dy: -0.02).contains(CGPoint(x: f.midX, y: f.midY)) && f.midY < b.minY + b.height * 0.5 }
            if let i = heads.min(by: { abs(out[$0].region.quad.bounds.midY - b.minY) < abs(out[$1].region.quad.bounds.midY - b.minY) }) { out[i].person = q.union(out[i].region.quad) }
            else { out.append(VisualObject(category: .face, title: L("Person without a visible face", "Person ohne sichtbares Gesicht"), region: Region(quad: q), person: q, thumbnail: crop(image, b))) }
        }
        return out
    }
    private static func face(_ f: FaceModel.Face, _ tile: CGRect, _ image: CGImage, turn: Int) -> VisualObject {
        let w = CGFloat(image.width), h = CGFloat(image.height), q = quads(f, map: { CGPoint(x: (tile.minX + $0.x * tile.width) / w, y: (tile.minY + $0.y * tile.height) / h) }, aspect: w / h, tile: tile)
        var o = VisualObject(category: .face, title: L("Face", "Gesicht"), region: Region(quad: q.face), eyes: q.eyes); o.confidence = f.score; o.turn = turn
        // Cut off by the edge of the picture, the network only guesses where the eyes of a turned head are.
        if turn > 0, !CGRect(x: 0, y: 0, width: 1, height: 1).contains(q.face.bounds.insetBy(dx: q.face.bounds.width * 0.12, dy: q.face.bounds.height * 0.12)) { o.eyes = q.face }
        return o
    }
    /// The face at a known place, seen with the picture turned. Much faster than looking at everything in all directions.
    static func face(near place: CGRect, turn: Int, in image: CGImage) throws -> VisualObject? {
        let w = CGFloat(image.width), h = CGFloat(image.height), size = max(place.width * w, place.height * h), side = max(size * 2, 160), middle = CGPoint(x: place.midX * w, y: place.midY * h)
        let tile = CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side).integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard !tile.isNull, tile.width > 20, tile.height > 20, let part = image.cropping(to: tile) else { return nil }
        return try FaceModel.detect(part, threshold: 0.35, turn: turn).map { face($0, tile, image, turn: turn) }.filter { overlap($0.region.quad.bounds, place) > 0.4 }.max { $0.confidence < $1.confidence }
    }
    /// Which way up is this head? The network takes the mouth of a turned one for its eyes, but is surer with the picture turned. If that doesn't decide it, the whole face counts as the eyes.
    static func checked(_ o: VisualObject, in image: CGImage) throws -> VisualObject {
        let b = o.region.quad.bounds, upright = try face(near: b, turn: 0, in: image)?.confidence ?? 0; var out = o; out.turn = 0
        guard let best = try (1...3).compactMap({ try face(near: b, turn: $0, in: image) }).max(by: { $0.confidence < $1.confidence }) else { return out }
        // In films of crowds upright faces reached 0.88 in turned pictures, really turned ones 0.9 and more.
        if best.confidence >= 0.9, best.confidence > upright { out = best; out.confidence = max(o.confidence, best.confidence); out.person = o.person; out.thumbnail = o.thumbnail }
        else if best.confidence >= 0.7, best.confidence > max(upright, o.confidence) { out.turn = -1; out.eyes = o.region.quad }
        return out
    }
    /// How sure the network has to be. A large face is easy to recognise: if it hesitates there, it is a wall, a hand or a blur.
    static func faceNeeds(width: CGFloat) -> Float { 0.55 + 0.27 * min(1, max(0, (Float(width) - 55) / 70)) }
    /// At the edge of a part only half of a thing may be seen. The neighbour part has all of it.
    private static func isCut(_ r: CGRect, _ tile: CGRect, _ image: CGImage) -> Bool {
        r.minX * tile.width < 3 && tile.minX > 0 || r.maxX * tile.width > tile.width - 3 && Int(tile.maxX) < image.width || r.minY * tile.height < 3 && tile.minY > 0 || r.maxY * tile.height > tile.height - 3 && Int(tile.maxY) < image.height
    }
    /// The face and the bar over its eyes, turned like the head.
    private static func quads(_ f: FaceModel.Face, map: (CGPoint) -> CGPoint, aspect: CGFloat, tile: CGRect) -> (face: Quad, eyes: Quad) {
        let a = tile.width / tile.height; func flat(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * a, y: p.y) }
        let right = flat(f.rightEye), left = flat(f.leftEye), mouth = flat(f.mouth), middle = CGPoint(x: (right.x + left.x) / 2, y: (right.y + left.y) / 2), d = hypot(left.x - right.x, left.y - right.y)
        // From eye to eye; seen from the side they are too close together for that, and the mouth says where down is.
        let down = CGPoint(x: mouth.x - middle.x, y: mouth.y - middle.y), l = max(hypot(down.x, down.y), 1e-6)
        let across = abs(down.x) > abs(down.y), w = across ? f.box.height : f.box.width * a, h = across ? f.box.width * a : f.box.height
        let u = d > w * 0.25 ? CGPoint(x: (left.x - right.x) / d, y: (left.y - right.y) / d) : CGPoint(x: down.y / l, y: -down.x / l), v = CGPoint(x: -u.y, y: u.x)
        func box(_ c: CGPoint, _ w: CGFloat, _ h: CGFloat) -> Quad { func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { map(CGPoint(x: (c.x + u.x * w * x + v.x * h * y) / a, y: c.y + u.y * w * x + v.y * h * y)) }; return Quad(p(-1, -1), p(1, -1), p(1, 1), p(-1, 1)) }
        return (box(CGPoint(x: f.box.midX * a - v.x * h * 0.04, y: f.box.midY - v.y * h * 0.04), w * 0.6, h * 0.6), box(CGPoint(x: middle.x - v.x * h * 0.03, y: middle.y - v.y * h * 0.03), max(d * 1.12, w * 0.56), max(d * 0.4, h * 0.15)))
    }
    /// Turned with the head, and large enough for hair and chin.
    private static func faceQuad(_ f: VNFaceObservation, map: (CGPoint) -> CGPoint, tile: CGRect, aspect: CGFloat) -> Quad {
        let b = f.boundingBox, roll = CGFloat(truncating: f.roll ?? 0), a = tile.width / tile.height
        // u runs from the head's right eye to its left one, v from the chin to the forehead, however the head is turned.
        let u = CGPoint(x: cos(roll), y: sin(roll)), v = CGPoint(x: -u.y, y: u.x), up = b.height * 0.06
        let c = CGPoint(x: b.midX * a + v.x * up, y: b.midY + v.y * up), w = b.width * a * 0.56, h = b.height * 0.66
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { map(CGPoint(x: (c.x + u.x * w * x + v.x * h * y) / a, y: c.y + u.y * w * x + v.y * h * y)) }
        return Quad(p(-1, 1), p(1, 1), p(1, -1), p(-1, -1))
    }
    /// The bar over the eyes: from temple to temple, brows included.
    private static func eyeBar(_ f: VNFaceObservation, map: (CGPoint) -> CGPoint, tile: CGRect, aspect: CGFloat) -> Quad {
        let b = f.boundingBox, a = tile.width / tile.height
        func center(_ r: VNFaceLandmarkRegion2D?) -> CGPoint? { guard let p = r?.normalizedPoints, !p.isEmpty else { return nil }; let s = p.reduce(CGPoint.zero) { CGPoint(x: $0.x + CGFloat($1.x), y: $0.y + CGFloat($1.y)) }; return CGPoint(x: (b.minX + s.x / CGFloat(p.count) * b.width) * a, y: b.minY + s.y / CGFloat(p.count) * b.height) }
        let roll = CGFloat(truncating: f.roll ?? 0), fw = b.width * a, fh = b.height
        let turn = CGPoint(x: cos(roll), y: sin(roll))
        var l = center(f.landmarks?.leftEye), r = center(f.landmarks?.rightEye)
        if l == nil || r == nil { let c = CGPoint(x: b.midX * a - turn.y * fh * 0.12, y: b.midY + turn.x * fh * 0.12), d = fw * 0.22; l = CGPoint(x: c.x - turn.x * d, y: c.y - turn.y * d); r = CGPoint(x: c.x + turn.x * d, y: c.y + turn.y * d) }
        // Vision names the eyes by the head, so left to right also says which way is up.
        let left = l!, right = r!, d = max(hypot(right.x - left.x, right.y - left.y), 1e-6)
        // Seen from the side the eyes are close together; then the head's own turn gives the direction.
        let u = d > fw * 0.18 ? CGPoint(x: (right.x - left.x) / d, y: (right.y - left.y) / d) : turn, v = CGPoint(x: -u.y, y: u.x)
        let c = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2), w = max(d * 1.12, fw * 0.5), h = max(d * 0.4, fh * 0.135), up = h * 0.25
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { map(CGPoint(x: (c.x + u.x * w * x + v.x * (h * y + up)) / a, y: c.y + u.y * w * x + v.y * (h * y + up))) }
        return Quad(p(-1, 1), p(1, 1), p(1, -1), p(-1, -1))
    }

    // MARK: Number plates and codes

    /// - Parameter size: the parts looked at, in pixels. In a film a plate is often only 20 pixels wide, and the detector sees 640 pixels at a time.
    static func plates(in image: CGImage, size: Int = 1280, threshold: Float = 0.3) throws -> [VisualObject] {
        var out: [(box: CGRect, score: Float, isCut: Bool)] = []
        for (n, tile) in tiles(image, size: size).enumerated() {
            guard let part = n == 0 ? image : image.cropping(to: tile) else { continue }
            for (r, s) in try PlateModel.detect(part, threshold: threshold) {
                let b = CGRect(x: (tile.minX + r.minX * tile.width) / CGFloat(image.width), y: (tile.minY + r.minY * tile.height) / CGFloat(image.height), width: r.width * tile.width / CGFloat(image.width), height: r.height * tile.height / CGFloat(image.height))
                let isCut = n > 0 && isCut(r, tile, image)
                if let i = out.firstIndex(where: { overlap($0.box, b) > 0.5 }) { if (isCut ? 0 : 1, s) > (out[i].isCut ? 0 : 1, out[i].score) { out[i] = (b, s, isCut) } } else { out.append((b, s, isCut)) }
            }
        }
        return out.map { b, s, _ in var o = VisualObject(category: .plate, title: s >= 0.5 ? L("License plate", "Kennzeichen") : L("Possible license plate", "Mögliches Kennzeichen"), region: Region(quad: Quad(b)), thumbnail: crop(image, b.insetBy(dx: -b.width * 0.15, dy: -b.height * 0.3))); o.confidence = s; return o }
    }

    static func codes(in image: CGImage) throws -> [VisualObject] {
        guard image.width > 2, image.height > 2 else { return [] }
        let r = VNDetectBarcodesRequest(), map = mapping(CGRect(x: 0, y: 0, width: image.width, height: image.height), image)
        try Recognition.perform([r], on: image)
        return (r.results ?? []).map { o in
            let q = Quad(map(o.topLeft), map(o.topRight), map(o.bottomRight), map(o.bottomLeft)), kind = [.qr, .microQR, .aztec, .dataMatrix].contains(o.symbology) ? L("QR code", "QR-Code") : L("Barcode", "Strichcode")
            return VisualObject(category: .code, title: o.payloadStringValue.map { "\(kind): \($0.prefix(80))" } ?? kind, region: Region(quad: q.bounds.height < 0.004 ? Quad(q.bounds.insetBy(dx: 0, dy: -0.02)) : q), thumbnail: crop(image, q.bounds))
        }
    }

    /// A small picture for the list.
    static func crop(_ image: CGImage, _ r: CGRect) -> CGImage? {
        let px = CGRect(x: r.minX * CGFloat(image.width), y: r.minY * CGFloat(image.height), width: r.width * CGFloat(image.width), height: r.height * CGFloat(image.height)).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard px.width > 1, px.height > 1, let part = image.cropping(to: px) else { return nil }
        let s = min(1, 160 / max(px.width, px.height)); guard let c = CGContext(data: nil, width: max(1, Int(px.width * s)), height: max(1, Int(px.height * s)), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .medium; c.draw(part, in: CGRect(x: 0, y: 0, width: c.width, height: c.height)); return c.makeImage()
    }
}

extension Quad {
    func union(_ q: Quad) -> Quad { Quad(bounds.union(q.bounds)) }
}

/// A small network that looks at 640 × 640 pixels.
final class SmallModel: @unchecked Sendable {
    private let name: String, output: String
    private let lock = NSLock(); private var models: [Bool: MLModel] = [:]
    init(_ name: String, output: String) { self.name = name + ".mlmodelc"; self.output = output }

    /// Loaded on first use; without the Neural Engine and the graphics chip if those didn't work.
    private func model(onProcessor: Bool) throws -> MLModel {
        lock.lock(); defer { lock.unlock() }; if let m = models[onProcessor] { return m }
        // In the app, next to the command line tool, or in the project folder somewhere above it (`.build/…`).
        var places = [Bundle.main.resourceURL?.appendingPathComponent(name)], up = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<8 { places += [up?.appendingPathComponent(name), up?.appendingPathComponent("Resources/\(name)")]; up = up?.deletingLastPathComponent() }
        #if DEBUG
        places.append(URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../Resources/\(name)").standardizedFileURL)   // tests run from Xcode's folder
        #endif
        guard let url = places.compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { throw Recognition.Failed() }
        let c = MLModelConfiguration(); c.computeUnits = onProcessor ? .cpuOnly : .all
        let m = try MLModel(contentsOf: url, configuration: c); models[onProcessor] = m; return m
    }

    /// What the network says about a picture: rows of values, one column for each place it looked at. Turning all of it into an ordinary list takes longer than the network itself.
    struct Answer {
        private let values: MLMultiArray, size: CGSize, origin: CGPoint, turn: Int, count: Int, row: Int, column: Int, half: UnsafePointer<Float16>?
        fileprivate init(_ v: MLMultiArray, size: CGSize, origin: CGPoint, turn: Int) {
            values = v; self.size = size; self.origin = origin; self.turn = turn; count = v.shape[2].intValue; row = v.strides[1].intValue; column = v.strides[2].intValue
            half = v.dataType == .float16 ? UnsafePointer(v.dataPointer.assumingMemoryBound(to: Float16.self)) : nil
        }
        /// The columns in which the value of a row is larger than `least`.
        func columns(where row: Int, isOver least: Float) -> [Int] { var out: [Int] = []; for i in 0..<count where self[row, i] > least { out.append(i) }; return out }
        subscript(r: Int, c: Int) -> Float { if let half { return Float(half[r * row + c * column]) }; return values[[0, r, c] as [NSNumber]].floatValue }
        /// From the network's pixels to 0...1 of the picture, origin top left.
        func point(_ row: Int, _ column: Int) -> CGPoint {
            let x = CGFloat(self[row, column]) - 320, y = CGFloat(self[row + 1, column]) - 320, (c, d) = [(1.0, 0.0), (0, 1), (-1, 0), (0, -1)][turn]
            return CGPoint(x: (x * c - y * d + 320 - origin.x) / size.width, y: (x * d + y * c + 320 - origin.y) / size.height)
        }
        func box(_ column: Int) -> CGRect { let c = point(0, column), a = CGFloat(self[2, column]), b = CGFloat(self[3, column]), w = (turn % 2 == 0 ? a : b) / size.width, h = (turn % 2 == 0 ? b : a) / size.height; return CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h) }
    }
    /// - Parameter turn: quarter turns to the left before the network sees the picture.
    func look(at image: CGImage, turn: Int = 0) throws -> Answer {
        let side = 640, w = CGFloat(image.width), h = CGFloat(image.height), s = CGFloat(side) / max(w, h), dw = w * s, dh = h * s, ox = (CGFloat(side) - dw) / 2, oy = (CGFloat(side) - dh) / 2
        var buffer: CVPixelBuffer?; CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { throw Recognition.Failed() }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: side, height: side, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            c.setFillColor(gray: 114 / 255, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: side, height: side)); c.interpolationQuality = .high
            c.translateBy(x: 320, y: 320); c.rotate(by: CGFloat(turn) * .pi / 2); c.translateBy(x: -320, y: -320); c.draw(image, in: CGRect(x: ox, y: oy, width: dw, height: dh))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buffer)])
        let values = try Recognition.attempt { onProcessor in guard let v = try self.model(onProcessor: onProcessor).prediction(from: input).featureValue(for: self.output)?.multiArrayValue, v.shape.count == 3 else { throw Recognition.Failed() }; return v }
        return Answer(values, size: CGSize(width: dw, height: dh), origin: CGPoint(x: ox, y: oy), turn: turn)
    }
    /// Of boxes on top of each other only the surest.
    static func best<T>(_ hits: [(box: CGRect, score: Float, value: T)], overlap: CGFloat) -> [(box: CGRect, score: Float, value: T)] {
        var kept: [(box: CGRect, score: Float, value: T)] = []
        for x in hits.sorted(by: { $0.score > $1.score }) where !kept.contains(where: { let u = $0.box.intersection(x.box); return !u.isNull && u.width * u.height / ($0.box.width * $0.box.height + x.box.width * x.box.height - u.width * u.height) > overlap }) { kept.append(x) }
        return kept
    }
}

/// The license plate detector (YOLOv9 tiny). See THIRD_PARTY_NOTICES.
enum PlateModel {
    private static let model = SmallModel("PlateDetector", output: "boxes")
    /// Boxes in 0...1, origin top left.
    static func detect(_ image: CGImage, threshold: Float = 0.3) throws -> [(CGRect, Float)] {
        let a = try model.look(at: image)
        return SmallModel.best(a.columns(where: 4, isOver: threshold).map { (a.box($0), a[4, $0], ()) }, overlap: 0.45).map { ($0.box, $0.score) }
    }
}

/// The face detector (YuNet). See THIRD_PARTY_NOTICES.
enum FaceModel {
    struct Face { var box: CGRect, score: Float, rightEye: CGPoint, leftEye: CGPoint, mouth: CGPoint }
    private static let model = SmallModel("FaceDetector", output: "faces")
    /// Places in 0...1, origin top left. The right eye is the one on the left in the picture.
    static func detect(_ image: CGImage, threshold: Float, turn: Int = 0) throws -> [Face] {
        let a = try model.look(at: image, turn: turn)
        return SmallModel.best(a.columns(where: 4, isOver: threshold).map { (a.box($0), a[4, $0], $0) }, overlap: 0.3).map { b, s, i in
            let m = (a.point(11, i), a.point(13, i)); return Face(box: b, score: s, rightEye: a.point(5, i), leftEye: a.point(7, i), mouth: CGPoint(x: (m.0.x + m.1.x) / 2, y: (m.0.y + m.1.y) / 2))
        }
    }
}

/// Draws the covers. Always solid: blurred or pixelated text can be reconstructed.
enum Cover {
    /// The context has its origin at the bottom left and covers `size`.
    static func draw(_ covers: [(quad: Quad, label: String?)], in c: CGContext, size: CGSize) {
        c.saveGState(); c.setShouldAntialias(true)
        func corners(_ q: Quad) -> [CGPoint] { q.points.map { CGPoint(x: $0.x * size.width, y: (1 - $0.y) * size.height) } }
        c.setFillColor(gray: 0, alpha: 1); for cover in covers { c.beginPath(); c.addLines(between: corners(cover.quad)); c.closePath(); c.fillPath() }
        // Where covers lie on each other only the largest one gets its label.
        var used: [CGRect] = []; func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
        for cover in covers.sorted(by: { area($0.quad.bounds) > area($1.quad.bounds) }) {
            guard let label = cover.label, !used.contains(where: { area($0.intersection(cover.quad.bounds)) > area(cover.quad.bounds) * 0.5 }) else { continue }
            used.append(cover.quad.bounds); let p = corners(cover.quad)
            let w = hypot(p[1].x - p[0].x, p[1].y - p[0].y), h = hypot(p[3].x - p[0].x, p[3].y - p[0].y), angle = atan2(p[1].y - p[0].y, p[1].x - p[0].x)
            var font = CTFontCreateUIFontForLanguage(.system, h * 0.62, nil)!; func line() -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)])) }
            var l = line(); let width = CTLineGetTypographicBounds(l, nil, nil, nil); if width > w * 0.94 { font = CTFontCreateCopyWithAttributes(font, h * 0.62 * w * 0.94 / width, nil, nil); l = line() }
            let size = CTFontGetSize(font); guard size > 3 else { continue }
            let tw = CTLineGetTypographicBounds(l, nil, nil, nil), m = CGPoint(x: (p[0].x + p[2].x) / 2, y: (p[0].y + p[2].y) / 2)
            c.saveGState(); c.translateBy(x: m.x, y: m.y); c.rotate(by: angle); c.textMatrix = .identity; c.textPosition = CGPoint(x: -tw / 2, y: -size * 0.35); CTLineDraw(l, c); c.restoreGState()
        }
        c.restoreGState()
    }

    static func quad(for o: VisualObject, _ cover: FaceCover) -> Quad? { quad(face: o.region.quad, eyes: o.eyes, person: o.person, category: o.category, cover) }
    static func quad(face: Quad, eyes: Quad?, person: Quad?, category: Category, _ cover: FaceCover) -> Quad? {
        guard category == .face else { return category == .plate || category == .code ? face.grown(0.12) : face }
        return switch cover { case .eyes: eyes ?? person.map { _ in face } ?? face; case .face: face; case .person: person ?? body(below: face) }
    }
    /// Head, shoulders and chest by the size of the face, when only the face was found: in portraits, collages and crowds.
    static func body(below face: Quad) -> Quad {
        let u = CGPoint(x: face.b.x - face.a.x, y: face.b.y - face.a.y), v = CGPoint(x: face.d.x - face.a.x, y: face.d.y - face.a.y)
        func at(_ i: CGFloat, _ j: CGFloat) -> CGPoint { CGPoint(x: min(max(face.a.x + i * u.x + j * v.x, 0), 1), y: min(max(face.a.y + i * u.y + j * v.y, 0), 1)) }
        return Quad(at(-1.1, -0.6), at(2.1, -0.6), at(2.1, 4.4), at(-1.1, 4.4))
    }
}
