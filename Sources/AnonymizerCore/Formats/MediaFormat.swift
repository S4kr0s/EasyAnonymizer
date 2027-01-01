import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import os
import VideoToolbox
import Vision

/// Films and sound. Faces, number plates and text are followed from picture to picture and covered in every single one.
final class MediaFile: OpenFile, @unchecked Sendable {
    private enum Kind { case film, sound, bytes, unknown }
    private let url: URL, name: String, ext: String, work: URL
    private var kind = Kind.film
    private var asset: AVURLAsset
    private(set) var duration = 0.0
    private var hasAudio = false, audioObject: Int?
    private var frameRate = 30.0
    private(set) var size = CGSize(width: 16, height: 9)
    /// A line of text and where it is over time.
    private struct TextTrack { var unit: Int; var keys: [(time: Double, line: SeenLine)]; var last: Double }
    private var textTracks: [TextTrack] = []

    init(data: Data?, url: URL?, name: String, context: ReadContext) async throws {
        self.name = name; ext = (name as NSString).pathExtension.lowercased(); work = context.workFolder
        if let url { self.url = url } else { self.url = work.appendingPathComponent("\(UUID().uuidString).\(ext.isEmpty ? "mp4" : ext)"); try data?.write(to: self.url) }
        asset = AVURLAsset(url: self.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]); super.init()
        let readable = (try? await asset.load(.isReadable)) ?? false
        if ((try? await asset.load(.hasProtectedContent)) ?? false) { throw AnonymizerError.locked(name) }
        let video = readable ? (try? await asset.loadTracks(withMediaType: .video)) ?? [] : [], audio = readable ? (try? await asset.loadTracks(withMediaType: .audio)) ?? [] : []
        duration = readable ? ((try? await asset.load(.duration)) ?? .zero).seconds : 0; if !duration.isFinite { duration = 0 }
        hasAudio = !audio.isEmpty
        if let v = video.first {
            let (natural, turn, rate) = try await v.load(.naturalSize, .preferredTransform, .nominalFrameRate); let r = CGRect(origin: .zero, size: natural).applying(turn)
            size = CGSize(width: abs(r.width), height: abs(r.height)); frameRate = rate > 1 ? Double(rate) : 30
        } else if ["mp3", "wav", "flac", "aif", "aiff", "aifc", "avi", "aac"].contains(ext) { kind = .bytes }
        else { kind = audio.isEmpty ? .unknown : .sound }
        if kind == .unknown || ext == "avi" && video.isEmpty { kind = .unknown; coverage = .none; notes.append(L("This film or sound format can’t be read. Convert it to MP4 first.", "Dieses Film- oder Tonformat lässt sich nicht lesen. Wandle es zuerst in MP4 um.")); return }
        await readDetails()
    }

    private func readDetails() async {
        let titles: [String: String] = ["location": L("Location", "Aufnahmeort"), "creationDate": L("Date taken", "Aufnahmedatum"), "make": L("Camera", "Kamera"), "model": L("Camera model", "Kameramodell"), "software": "Software", "title": L("Title", "Titel"), "artist": L("Artist", "Interpret"), "author": L("Author", "Urheber"), "albumName": "Album", "description": L("Description", "Beschreibung"), "copyrights": "Copyright", "artwork": L("Cover picture", "Titelbild"), "creator": L("Author", "Urheber"), "publisher": L("Publisher", "Herausgeber")]
        var items: [AVMetadataItem] = []; for f in (try? await asset.load(.availableMetadataFormats)) ?? [] { items += (try? await asset.loadMetadata(for: f)) ?? [] }
        for t in (try? await asset.load(.tracks)) ?? [] { items += (try? await t.load(.metadata)) ?? [] }
        for i in items {
            let key = i.commonKey?.rawValue ?? i.identifier?.rawValue.components(separatedBy: "/").last ?? "?", s = (try? await i.load(.stringValue)) ?? nil
            if ["TSSE", "%A9too", "com.apple.quicktime.full-frame-rate-playback-intent"].contains(key) { continue }
            let value = s ?? (key == "artwork" ? L("picture", "Bild") : L("data", "Daten")), title = titles[key] ?? L("Hidden detail", "Verstecktes Detail") + " (\(key.removingPercentEncoding ?? key))"
            if !metadata.contains(where: { $0.name == title && $0.value == value }) { metadata.append(MetadataItem(title, value)) }
        }
        if ((try? await asset.loadTracks(withMediaType: .metadata)) ?? []).isEmpty == false { metadata.append(MetadataItem(L("Position and motion", "Position und Bewegung"), L("recorded along with the film", "während des Films mitgeschrieben"))) }
        if kind == .bytes, metadata.isEmpty, let d = try? Data(contentsOf: url, options: .mappedIfSafe), Self.stripped(d, ext) != d { metadata.append(MetadataItem(L("Hidden details", "Versteckte Details"), L("in the sound file", "in der Tondatei"))) }
        if let d = (try? await asset.load(.creationDate)) ?? nil, let v = (try? await d.load(.stringValue)) ?? nil, !metadata.contains(where: { $0.value == v }) { metadata.append(MetadataItem(L("Date taken", "Aufnahmedatum"), v)) }
    }

    // MARK: Looking at the film

    override func analyze(_ context: ReadContext) async throws {
        if kind == .film { try await look(context) }
        if hasAudio, kind == .film {
            audioObject = objects.count
            objects.append(VisualObject(category: .voice, title: L("Sound (mute the film)", "Ton (Film stummschalten)"), region: Region(quad: Quad(.zero))))
        }
        if hasAudio { notes.append(L("Sound is not checked: voices and spoken names stay audible.", "Der Ton wird nicht geprüft: Stimmen und gesprochene Namen bleiben hörbar.")); coverage = .partial }
    }

    private struct Seen { var time: Double; var objects: [VisualObject]; var lines: [SeenLine]?; var image: CGImage }
    private func look(_ context: ReadContext) async throws {
        let video = try await asset.loadTracks(withMediaType: .video), composition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        // Large films are looked at in 1920 pixels.
        let scale = min(1, 1920 / max(composition.renderSize.width, composition.renderSize.height))
        let asset = asset; func film(from: Double = 0) throws -> FrameReader { try FrameReader(from: from) { from in
            let reader = try AVAssetReader(asset: asset), output = AVAssetReaderVideoCompositionOutput(videoTracks: video, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); output.videoComposition = composition; output.alwaysCopiesSampleData = false
            if from > 0 { reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 60_000), duration: .positiveInfinity) }; reader.add(output); reader.startReading(); return (reader, output)
        } }
        func picture(_ sample: CMSampleBuffer, turn: Int) throws -> CGImage {
            var image: CGImage?; if let b = CMSampleBufferGetImageBuffer(sample) { VTCreateCGImageFromCVPixelBuffer(b, options: nil, imageOut: &image) }; guard let image else { throw AnonymizerError.unreadable(name) }; return Self.scaled(image, scale, turn: turn)
        }
        // Filmed with the phone the wrong way round: everything is looked for in the upright picture, and the places are turned back at the end.
        var samples: [CGImage] = []; for n in 0..<8 { if let (_, s) = try await film(from: duration * (Double(n) + 0.5) / 8).next(name) { samples.append(try picture(s, turn: 0)) } }
        let way = try await Self.way(samples, textOnly: context.textOnly), frames = try film()
        // Short films are checked more densely.
        let textStep = duration < 120 ? 0.25 : duration < 900 ? 0.5 : 1, step = context.textOnly ? textStep : 1 / (duration < 120 ? 15.0 : duration < 900 ? 10.0 : 6.0)
        var recent: [(time: Double, image: CGImage)] = []     // the last moments, to follow a new find backwards
        var due = 0.0, textDue = 0.0, open: [Following] = [], done: [Following] = [], batch: [(Double, CGImage, Bool, Bool)] = [], turnDue = 0.0, lastLook: (time: Double, look: [Float])?
        func work() async throws {
            let seen = try await withThrowingTaskGroup(of: Seen.self) { group in
                for (t, image, reads, turns) in batch { let textOnly = context.textOnly; group.addTask { try await Recognition.run { Seen(time: t, objects: textOnly ? [] : try PictureReader.faces(in: image, inFilm: true, turns: turns) + PlateModel.weak(in: image) + PictureReader.codes(in: image), lines: reads ? try PictureReader.lines(in: image, fast: false, turns: false, thorough: false) : nil, image: image) } } }
                var out: [Seen] = []; for try await s in group { out.append(s) }; return out.sorted { $0.time < $1.time }
            }
            for s in seen {
                // Another scene: nothing goes on from here, and no cover reaches over the cut.
                let look = Self.look(of: s.image); if let l = lastLook, Self.isCut(l.look, look) { cuts.append((l.time, s.time)); done += open; open = []; recent = [] }; lastLook = (s.time, look)
                Self.follow(s.objects, at: s.time, step: step, image: s.image, recent: recent, open: &open, done: &done); recent.append((s.time, s.image)); if recent.count > 10 { recent.removeFirst() }; if let l = s.lines { followText(l, at: s.time, step: textStep) } }
            batch = []
        }
        while let (t, sample) = try await frames.next(name) {
            guard t >= due - 0.001, CMSampleBufferGetImageBuffer(sample) != nil else { continue }; due = max(due + step, t)
            let reads = t >= textDue - 0.001; if reads { textDue = t + textStep }; let turns = t >= turnDue - 0.001; if turns { turnDue = t + 0.5 }
            batch.append((t, try picture(sample, turn: way), reads, turns)); if batch.count >= 6 { try await work(); context.progress(min(1, t / max(duration, 0.1))) }
        }
        try await work()
        done += open
        if way > 0 {
            let back: @Sendable (CGPoint) -> CGPoint = { p in way == 1 ? CGPoint(x: 1 - p.y, y: p.x) : way == 2 ? CGPoint(x: 1 - p.x, y: 1 - p.y) : CGPoint(x: p.y, y: 1 - p.x) }
            for i in done.indices { done[i].keys = done[i].keys.map { k in var k = k; k.quad = k.quad.mapped(back); k.eyes = k.eyes?.mapped(back); k.person = k.person?.mapped(back); return k } }
            for i in textTracks.indices { textTracks[i].keys = textTracks[i].keys.map { ($0.time, $0.line.mapped(back)) } }
        }
        for f in done.sorted(by: { $0.keys[0].time < $1.keys[0].time }) {
            // Seen once and only vaguely is noise.
            let sure = f.keys.filter { !$0.isGuess }.count; if f.category == .plate || f.category == .face, f.margin < (sure < 2 ? 0.2 : 0.05) { continue }
            var o = VisualObject(category: f.category, title: f.title, region: Region(quad: f.keys[f.keys.count / 2].quad), eyes: f.keys.compactMap(\.eyes).first, person: f.keys.compactMap(\.person).first, thumbnail: f.thumbnail)
            o.track = Track(keys: f.keys, start: start(f.keys[0].time, 0.45), end: end(f.keys.last!.time, 0.45)); objects.append(o)
        }
    }
    /// Hard cuts: the last picture before one and the first after it.
    private var cuts: [(before: Double, after: Double)] = []
    private func start(_ t: Double, _ margin: Double) -> Double { max(0, t - margin, cuts.last { $0.after <= t + 0.001 }?.before ?? 0) }
    private func end(_ t: Double, _ margin: Double) -> Double { min(t + margin, cuts.first { $0.before >= t - 0.001 }?.after ?? .infinity) }
    /// A tiny picture (32 × 18) and its colours, to tell scenes apart.
    private static func look(of i: CGImage) -> [Float] {
        let w = 32, h = 18; var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { p in if let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) { c.interpolationQuality = .medium; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)) } }
        var out = [Float](repeating: 0, count: 64 + w * h)
        for k in 0..<(w * h) { let r = Int(px[k * 4]), g = Int(px[k * 4 + 1]), b = Int(px[k * 4 + 2]); out[(r >> 6) << 4 | (g >> 6) << 2 | b >> 6] += 1 / Float(w * h); out[64 + k] = Float(r * 3 + g * 6 + b) / 2550 }
        return out
    }
    /// Both the colours and the places changed. A fast swing of the camera changes only the places.
    private static func isCut(_ a: [Float], _ b: [Float]) -> Bool {
        var colours: Float = 0, places: Float = 0; for k in 0..<64 { colours += abs(a[k] - b[k]) / 2 }; for k in 64..<a.count { places += abs(a[k] - b[k]) }
        return colours > 0.35 && places / Float(a.count - 64) > 0.1
    }
    /// How many quarter turns to the left make the film upright: as most of the faces in some of its pictures say, or the writing if there are none.
    static func way(_ samples: [CGImage], textOnly: Bool) async throws -> Int {
        func votes(_ work: @escaping @Sendable (CGImage) throws -> [Double]) async throws -> [Double] {
            try await withThrowingTaskGroup(of: [Double].self) { g in
                for i in samples { nonisolated(unsafe) let i = i; g.addTask { try await Recognition.run { try work(i) } } }
                var sum = [0.0, 0, 0, 0]; for try await v in g { for k in 0..<4 { sum[k] += v[k] } }; return sum
            }
        }
        func winner(_ v: [Double], _ least: Double) -> Int { let k = v.indices.max { v[$0] < v[$1] }!; return v[k] > v[0] * 1.5 + least ? k : 0 }
        if !textOnly {
            let faces = try await votes { i in try (0..<4).map { t in try PictureReader.tiles(i, size: 640, limit: 24).enumerated().reduce(0) { sum, x in guard let part = x.offset == 0 ? i : i.cropping(to: x.element) else { return sum }; return try FaceModel.detect(part, threshold: 0.6, turn: t).reduce(sum) { $0 + Double($1.score) - 0.55 } } } }
            if faces.max()! > 0.5 { return winner(faces, 0.5) }
        }
        return winner(try await votes { i in
            try PictureReader.lines(in: i, thorough: false).reduce(into: [0.0, 0, 0, 0]) { v, l in
                guard l.confidence >= 0.5 else { return }; let x = (l.quad.b.x - l.quad.a.x) * CGFloat(i.width), y = (l.quad.b.y - l.quad.a.y) * CGFloat(i.height); v[abs(x) > abs(y) ? (x > 0 ? 0 : 2) : y > 0 ? 1 : 3] += Double(l.text.count)
            }
        }, 20)
    }
    private static func scaled(_ i: CGImage, _ s: CGFloat, turn: Int = 0) -> CGImage {
        // Also detaches the picture from the reader's buffer.
        let w = Int(CGFloat(i.width) * s), h = Int(CGFloat(i.height) * s)
        guard let c = CGContext(data: nil, width: turn % 2 == 0 ? w : h, height: turn % 2 == 0 ? h : w, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return i }
        c.interpolationQuality = .medium; c.translateBy(x: CGFloat(c.width) / 2, y: CGFloat(c.height) / 2); c.rotate(by: CGFloat(turn) * .pi / 2); c.draw(i, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h))); return c.makeImage() ?? i
    }

    /// How sure a find has to be. A large face or plate is easy to recognise: if the detector hesitates there, it is a wall, a sign or a blur, and its cover would hide half the film.
    private static func need(_ c: Category, _ b: CGRect, _ size: CGSize) -> Float {
        let w = Float(b.width * size.width), h = Float(b.height * size.height)
        switch c {
        case .face: return PictureReader.faceNeeds(width: b.width * size.width)
        case .plate: return h > w * 1.4 || w > h * 9 ? 2 : 0.4 + 0.35 * min(1, max(0, (w - 120) / 150))
        default: return 0
        }
    }
    private struct Following {
        var category: Category, title: String, keys: [Track.Key], best: Float, thumbnail: CGImage?, area: CGFloat
        /// When the detector itself saw it last; in between, a tracker follows the picture content.
        var seen: Double, tracker: Tracker?
        /// By how much it was surer than it had to be, at best.
        var margin: Float
        /// How the head is turned, see `VisualObject.turn`.
        var turn = 0
        /// Where it should be now, if it keeps moving.
        func predicted(_ t: Double) -> CGRect { let b = keys.last!.quad.bounds; guard keys.count > 1 else { return b }; let a = keys[keys.count - 2], dt = keys.last!.time - a.time, k = CGFloat(min(t - keys.last!.time, 0.5) / max(dt, 0.001)); return b.offsetBy(dx: (b.midX - a.quad.bounds.midX) * k, dy: (b.midY - a.quad.bounds.midY) * k) }
    }
    /// The same boxes, carried along to a new place and size.
    private static func moved(_ k: Track.Key, to b: CGRect, at t: Double) -> Track.Key {
        let a = k.quad.bounds, sx = b.width / max(a.width, 1e-6), sy = b.height / max(a.height, 1e-6)
        func q(_ q: Quad) -> Quad { func p(_ p: CGPoint) -> CGPoint { CGPoint(x: b.minX + (p.x - a.minX) * sx, y: b.minY + (p.y - a.minY) * sy) }; return Quad(p(q.a), p(q.b), p(q.c), p(q.d)) }
        return Track.Key(time: t, quad: q(k.quad), eyes: k.eyes.map(q), person: k.person.map(q), isGuess: true)
    }
    private final class Tracker: @unchecked Sendable {
        private let handler = VNSequenceRequestHandler(); private var last: VNDetectedObjectObservation; private let start: CGRect
        /// The part of the picture that is looked at, in pixels. In the whole picture something small would be lost.
        private let window: CGRect, size: CGSize
        init?(_ b: CGRect, in image: CGImage) {
            // Only the part inside the picture can be followed.
            let r = b.intersection(CGRect(x: 0, y: 0, width: 1, height: 1)); guard !r.isNull, r.width > 0.004, r.height > 0.003 else { return nil }
            size = CGSize(width: image.width, height: image.height); let w = min(size.width, max(r.width * size.width * 10, 320)), h = min(size.height, max(r.height * size.height * 10, 240))
            window = CGRect(x: min(max(r.midX * size.width - w / 2, 0), size.width - w), y: min(max(r.midY * size.height - h / 2, 0), size.height - h), width: w, height: h).integral.intersection(CGRect(origin: .zero, size: size))
            let inside = CGRect(x: (r.minX * size.width - window.minX) / window.width, y: 1 - (r.maxY * size.height - window.minY) / window.height, width: r.width * size.width / window.width, height: r.height * size.height / window.height)
            last = VNDetectedObjectObservation(boundingBox: inside); start = CGRect(x: b.minX - r.minX, y: b.minY - r.minY, width: b.width / r.width, height: b.height / r.height); guard step(image) else { return nil }
        }
        private func step(_ image: CGImage) -> Bool {
            guard image.width == Int(size.width), image.height == Int(size.height), let part = window.size == size ? image : image.cropping(to: window) else { return false }
            let r = VNTrackObjectRequest(detectedObjectObservation: last); r.trackingLevel = .accurate; guard (try? handler.perform([r], on: part)) != nil || (try? handler.perform([r], on: part)) != nil, let o = r.results?.first as? VNDetectedObjectObservation, o.confidence > 0.3 else { return false }
            last = o; return true
        }
        func next(_ image: CGImage) -> CGRect? {
            guard step(image) else { return nil }; let r = last.boundingBox
            let found = CGRect(x: (window.minX + r.minX * window.width) / size.width, y: (window.minY + (1 - r.maxY) * window.height) / size.height, width: r.width * window.width / size.width, height: r.height * window.height / size.height)
            return CGRect(x: found.minX + start.minX, y: found.minY + start.minY, width: found.width * start.width, height: found.height * start.height)
        }
    }
    private static func follow(_ objects: [VisualObject], at t: Double, step: Double, image: CGImage, recent: [(time: Double, image: CGImage)], open: inout [Following], done: inout [Following]) {
        for i in open.indices.reversed() where t - open[i].seen > (open[i].best > 0.75 ? 1.2 : 0.5) { done.append(open.remove(at: i)) }
        var objects = objects
        // A turned head is looked for with the picture turned the same way: upright, the network would take the mouth for the eyes.
        for i in open.indices where open[i].turn > 0 {
            let place = open[i].predicted(t), here = objects.indices.filter { objects[$0].eyes != nil && PictureReader.overlap(objects[$0].region.quad.bounds, place) > 0.4 }
            if here.contains(where: { (objects[$0].turn ?? 0) > 0 }) { continue }
            let found = try? PictureReader.face(near: place, turn: open[i].turn, in: image), upright = (try? PictureReader.face(near: place, turn: 0, in: image))?.confidence ?? 0
            if let found, found.confidence >= 0.5, found.confidence > upright - 0.1 { for k in here.reversed() { objects.remove(at: k) }; objects.append(found) }
            else if upright >= 0.7 { open[i].turn = 0 }
            else { for k in here { objects[k].eyes = objects[k].region.quad; objects[k].turn = nil } }
        }
        var pairs: [(score: CGFloat, object: Int, track: Int)] = []
        let size = CGSize(width: image.width, height: image.height)
        for (n, o) in objects.enumerated() where o.confidence >= need(o.category, o.region.quad.bounds, size) - 0.25 { for (k, f) in open.enumerated() where f.category == o.category && (f.keys.last!.eyes == nil) == (o.eyes == nil) {
            let a = f.predicted(t), b = o.region.quad.bounds, d = hypot(a.midX - b.midX, a.midY - b.midY) / max(hypot(a.width, a.height), hypot(b.width, b.height)), ratio = max(a.width / max(b.width, 1e-6), b.width / max(a.width, 1e-6))
            if d < 0.9, ratio < 2.2 { pairs.append((d + ratio * 0.1, n, k)) }
            // A small plate on a car driving past, or a face in a fast swing, jumps by more than its own size. Only after everything that fits better.
            else if o.eyes != nil || o.category == .plate, o.confidence > 0.3, d < 3, ratio < 1.7, t - f.seen < 0.4 { pairs.append((10 + d + ratio, n, k)) }
        } }
        var used: Set<Int> = [], fed: Set<Int> = []
        func key(_ o: VisualObject) -> Track.Key { Track.Key(time: t, quad: o.region.quad, eyes: o.eyes, person: o.person) }
        for p in pairs.sorted(by: { $0.score < $1.score }) where !used.contains(p.object) && !fed.contains(p.track) {
            used.insert(p.object); fed.insert(p.track); if let n = objects[p.object].turn { if n != 0 || open[p.track].turn < 0 { open[p.track].turn = n } } else if open[p.track].turn < 0 { objects[p.object].eyes = objects[p.object].region.quad }
            let o = objects[p.object], b = o.region.quad.bounds; open[p.track].keys.append(key(o)); open[p.track].seen = t; open[p.track].tracker = nil; open[p.track].best = max(open[p.track].best, o.confidence); open[p.track].margin = max(open[p.track].margin, o.confidence - need(o.category, b, size))
            if b.width * b.height > open[p.track].area { open[p.track].area = b.width * b.height; open[p.track].thumbnail = o.thumbnail ?? PictureReader.crop(image, b.insetBy(dx: -b.width * 0.15, dy: -b.height * 0.2)) }
        }
        // Lost by the detector (blur, edge of the picture, turned away): follow what is there.
        if let before = recent.last {
            let lost = open.indices.filter { !fed.contains($0) && abs(open[$0].keys.last!.time - before.time) < 0.001 }
            let steps = atOnce(lost.map { (open[$0].tracker, open[$0].keys.last!.quad.bounds) }) { tracker, last -> (Tracker?, CGRect?) in let t = tracker ?? Tracker(last, in: before.image); return (t, t?.next(image)) }
            for (k, (tracker, b)) in Swift.zip(lost, steps) {
                let last = open[k].keys.last!; open[k].tracker = tracker
                // A car that left the picture: the tracker then holds on to something else and grows with it.
                let known = open[k].keys.last { !$0.isGuess }?.quad.bounds ?? last.quad.bounds
                if let b, b.width < known.width * 2.2, b.height < known.height * 2.2 { open[k].keys.append(moved(last, to: b, at: t)) }
            }
        }
        // Weak hits only extend something already known.
        let new = objects.indices.filter { !used.contains($0) && objects[$0].confidence >= need(objects[$0].category, objects[$0].region.quad.bounds, size) }
        let ways = atOnce(new.map { objects[$0] }) { o in o.eyes != nil && o.turn == nil ? (try? PictureReader.checked(o, in: image)) ?? o : o }; for (n, o) in Swift.zip(new, ways) { objects[n] = o }
        // It was there before it was recognised: go back in time.
        let pasts = atOnce(new.map { objects[$0].region.quad.bounds }) { b -> [(Double, CGRect)] in
            var out: [(Double, CGRect)] = []; guard let tracker = Tracker(b, in: image) else { return [] }
            for r in recent.reversed() where (out.last?.0 ?? t) - r.time < step * 2.5 { guard let q = tracker.next(r.image) else { break }; out.append((r.time, q)) }; return out
        }
        for (n, past) in Swift.zip(new, pasts) { let o = objects[n], b = o.region.quad.bounds; var keys = [key(o)]
            for (time, q) in past { keys.insert(moved(keys[0], to: q, at: time), at: 0) }
            open.append(Following(category: o.category, title: o.title, keys: keys, best: o.confidence, thumbnail: o.thumbnail ?? PictureReader.crop(image, b.insetBy(dx: -b.width * 0.15, dy: -b.height * 0.2)), area: b.width * b.height, seen: t, tracker: nil, margin: o.confidence - need(o.category, b, size), turn: o.turn ?? 0)) }
    }
    /// In a crowd there are dozens of faces to follow.
    private static func atOnce<A, B>(_ items: [A], _ work: (A) -> B) -> [B] {
        guard items.count > 1 else { return items.map(work) }; var out = [B?](repeating: nil, count: items.count)
        out.withUnsafeMutableBufferPointer { p in nonisolated(unsafe) let p = p, items = items, work = work; DispatchQueue.concurrentPerform(iterations: items.count) { p[$0] = work(items[$0]) } }
        return out.map { $0! }
    }

    private func followText(_ lines: [SeenLine], at t: Double, step: Double) {
        var used: Set<Int> = []
        for l in lines {
            let b = l.quad.bounds
            let match = textTracks.indices.filter { !used.contains($0) && t - textTracks[$0].last < max(1.5, step * 2.5) }.first { i in
                let a = textTracks[i].keys.last!.line; let near = hypot(a.quad.bounds.midX - b.midX, a.quad.bounds.midY - b.midY) < max(0.12, 0.4 * b.width); return near && Self.alike(a.text, l.text)
            }
            if let m = match { used.insert(m); textTracks[m].keys.append((t, l)); textTracks[m].last = t; if l.confidence > 0.4, l.text.count > units[textTracks[m].unit].text.count { units[textTracks[m].unit].text = l.text } }
            else { used.insert(textTracks.count); textTracks.append(TextTrack(unit: units.count, keys: [(t, l)], last: t)); units.append(TextUnit(l.text, role: .prose, flow: -1)) }
        }
    }
    private static func alike(_ a: String, _ b: String) -> Bool {
        let x = Set(a.lowercased().unicodeScalars.filter { $0.properties.isAlphabetic || $0.value < 58 && $0.value > 47 }), y = Set(b.lowercased().unicodeScalars.filter { $0.properties.isAlphabetic || $0.value < 58 && $0.value > 47 })
        guard !x.isEmpty, !y.isEmpty else { return a == b }; return a.lowercased() == b.lowercased() || Double(x.intersection(y).count) / Double(x.union(y).count) > 0.6 && abs(a.count - b.count) <= max(3, a.count / 3)
    }
    override func location(unit: Int) -> String? { textTracks.first { $0.unit == unit }.map { Self.clock($0.keys[0].time) } }
    static func clock(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }

    // MARK: Covers at a moment

    static func mix(_ a: Quad, _ b: Quad, _ k: CGFloat) -> Quad {
        // If the two don't agree which way up it is, the corners would cross over and leave nothing covered in between.
        let p = a.points, q = b.points; func way(_ r: Int) -> CGFloat { (0..<4).reduce(0) { $0 + hypot(p[$1].x - q[($1 + r) % 4].x, p[$1].y - q[($1 + r) % 4].y) } }
        if (1...3).contains(where: { way($0) < way(0) }) { return Quad(a.bounds.union(b.bounds)) }
        func m(_ p: CGPoint, _ q: CGPoint) -> CGPoint { CGPoint(x: p.x + (q.x - p.x) * k, y: p.y + (q.y - p.y) * k) }; return Quad(m(a.a, b.a), m(a.b, b.b), m(a.c, b.c), m(a.d, b.d))
    }
    /// The box at time `t`: between two sightings on the straight line, before and after them moving on.
    static func quad(_ keys: [(time: Double, quad: Quad)], at t: Double) -> Quad? {
        guard let first = keys.first, let last = keys.last else { return nil }
        func beyond(_ a: (time: Double, quad: Quad), _ b: (time: Double, quad: Quad)) -> Quad {
            // Speed over a longer stretch, so a jittery box doesn't fly away. The box grows while it is a guess.
            let dt = a.time - b.time; guard abs(dt) > 0.01 else { return a.quad.grown(0.1) }; let k = CGFloat((t - a.time) / dt), v = CGPoint(x: (a.quad.bounds.midX - b.quad.bounds.midX) * k, y: (a.quad.bounds.midY - b.quad.bounds.midY) * k)
            func s(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + v.x, y: p.y + v.y) }; let q = Quad(s(a.quad.a), s(a.quad.b), s(a.quad.c), s(a.quad.d)); return q.grown(min(0.35, CGFloat(abs(t - a.time)) * 0.8))
        }
        if t <= first.time { return beyond(first, keys.first { $0.time - first.time > 0.15 } ?? first) }
        if t >= last.time { return beyond(last, keys.last { last.time - $0.time > 0.15 } ?? last) }
        var lo = 0, hi = keys.count - 1; while hi - lo > 1 { let m = (lo + hi) / 2; if keys[m].time <= t { lo = m } else { hi = m } }
        return mix(keys[lo].quad, keys[hi].quad, CGFloat((t - keys[lo].time) / max(keys[hi].time - keys[lo].time, 0.0001)))
    }
    private static func isAtEdge(_ b: CGRect) -> Bool { let x = b.width * 0.2, y = b.height * 0.2; return b.minX < x || b.minY < y || b.maxX > 1 - x || b.maxY > 1 - y }
    private struct Path { var keys: [(time: Double, quad: Quad)]; var start: Double, end: Double; var grow: CGFloat }
    private func paths(_ edits: Edits) -> [Path] {
        var out: [Path] = []
        for i in edits.objects where i < objects.count && i != audioObject {
            let o = objects[i]
            if let t = o.track {
                // Eyes: with the head seen from behind or not found, the face box is used. Followed places are less exact, so their cover is larger.
                // Not seen by the detector for a while, for example half out of the picture: then nobody knows where the eyes are, and the whole face is covered.
                // At the edge the followed box holds on to the rest of the face, and the eyes are lower or higher than it says.
                var sure = -Double.infinity
                let keys = t.keys.compactMap { k in if !k.isGuess { sure = k.time }; let eyes = k.isGuess && (k.time - sure > 0.35 && sure > 0 || Self.isAtEdge(k.quad.bounds)) ? nil : k.eyes; return Cover.quad(face: k.quad, eyes: eyes, person: k.person ?? o.person.map { _ in k.quad.grown(2.5) }, category: o.category, edits.faceCover).map { (k.time, k.isGuess ? $0.grown(0.3) : $0) } }
                out.append(Path(keys: keys, start: t.start, end: t.end, grow: o.category == .face ? (edits.faceCover == .eyes ? 0.12 : 0.05) : 0.1))
            } else { out.append(Path(keys: [(0, o.region.quad)], start: 0, end: .infinity, grow: 0)) }
        }
        for (unit, list) in edits.texts { for tr in textTracks where tr.unit == unit { for e in list {
            let n = (units[unit].text as NSString).length, keys = tr.keys.map { k -> (time: Double, quad: Quad) in
                if k.line.text == units[unit].text { return (k.time, k.line.quad(e.range)) }
                // Read a little differently this time: find the same words, or cover the whole line.
                let word = (units[unit].text as NSString).substring(with: e.range), r = (k.line.text as NSString).range(of: word, options: [.caseInsensitive, .diacriticInsensitive]); if r.location != NSNotFound { return (k.time, k.line.quad(r)) }
                return (k.time, e.range.length * 10 > n * 6 || true ? k.line.quad : k.line.quad)
            }
            out.append(Path(keys: keys, start: start(keys[0].time, duration < 120 ? 0.35 : 1.1), end: end(tr.last, duration < 120 ? 0.35 : 1.1), grow: 0.25))
        } } }
        return out
    }
    private static func covers(_ paths: [Path], at t: Double) -> [Quad] { paths.compactMap { p in t >= p.start && t <= p.end ? quad(p.keys, at: t)?.grown(p.grow) : nil } }

    var isFilm: Bool { kind == .film }
    func covers(_ edits: Edits, at t: Double) -> [Quad] { Self.covers(paths(edits), at: t) }
    func moment(unit: Int) -> Double? { textTracks.first { $0.unit == unit }?.keys.first?.time }

    /// One picture of the film with its covers, for the preview on screen.
    func frame(at t: Double, _ edits: Edits?) async -> CGImage? {
        guard kind == .film else { return nil }; let g = AVAssetImageGenerator(asset: asset); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 1600, height: 1600); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        guard let r = try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { return nil }; guard let edits else { return r.image }
        return ImageFile.redraw(r.image, covers: Self.covers(paths(edits), at: r.actualTime.seconds).map { ($0, nil) })
    }
    override func regions(unit: Int, range: NSRange) -> [Region] { textTracks.filter { $0.unit == unit }.map { t in Region(page: Int(t.keys[0].time * 10), quad: t.keys[0].line.quad) } }

    // MARK: Writing

    override func write(_ edits: Edits) async throws -> FileOutput {
        if kind == .unknown { return FileOutput(file: url) }
        if kind == .bytes { return FileOutput(edits.metadata.isEmpty ? try Data(contentsOf: url) : Self.stripped(try Data(contentsOf: url), ext)) }
        // A new film from picture and sound only: position tracks, chapters and details stay behind.
        let film = AVMutableComposition(), all = CMTimeRange(start: .zero, duration: try await asset.load(.duration)), mute = audioObject.map(edits.objects.contains) ?? false
        for type in [AVMediaType.video, .audio] where !(type == .audio && mute) { for t in try await asset.loadTracks(withMediaType: type) {
            guard let c = film.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            try c.insertTimeRange(all, of: t, at: .zero); c.preferredTransform = try await t.load(.preferredTransform)
        } }
        let paths = paths(edits), draws = !paths.isEmpty
        let type: AVFileType = switch ext { case "mov", "qt": .mov; case "m4v": .m4v; case "m4a", "m4b", "aac", "caf": .m4a; default: kind == .sound ? .m4a : .mp4 }
        let newExtension: String? = ["mov": "mov", "qt": "qt", "m4v": "m4v", "mp4": "mp4", "m4a": "m4a", "m4b": "m4b"][ext] == nil ? (kind == .sound ? "m4a" : "mp4") : nil
        let isHEVC = try await asset.loadTracks(withMediaType: .video).first?.load(.formatDescriptions).first.map { CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_HEVC } ?? false
        var preset = draws ? (isHEVC ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality) : AVAssetExportPresetPassthrough
        if !draws, kind == .sound, !(await AVAssetExportSession.compatibility(ofExportPreset: preset, with: film, outputFileType: type)) { preset = AVAssetExportPresetAppleM4A }
        var composition: AVVideoComposition?
        if draws {
            composition = try await AVMutableVideoComposition.videoComposition(with: film) { request in
                let e = request.sourceImage.extent, black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64)); var image = request.sourceImage.clampedToExtent()
                for q in Self.covers(paths, at: request.compositionTime.seconds) {
                    func p(_ c: CGPoint) -> CGPoint { CGPoint(x: e.minX + c.x * e.width, y: e.minY + (1 - c.y) * e.height) }
                    let f = CIFilter.perspectiveTransform(); f.inputImage = black; f.topLeft = p(q.a); f.topRight = p(q.b); f.bottomRight = p(q.c); f.bottomLeft = p(q.d); if let o = f.outputImage { image = o.composited(over: image) }
                }
                request.finish(with: image.cropped(to: e), context: nil)
            }
        }
        let out = work.appendingPathComponent("\(UUID().uuidString).\(type == .mov ? "mov" : type == .m4v ? "m4v" : type == .m4a ? "m4a" : "mp4")")
        for attempt in 1...3 {
            guard let export = AVAssetExportSession(asset: film, presetName: preset) else { throw AnonymizerError.unreadable(name) }
            export.videoComposition = composition; export.metadata = []; export.metadataItemFilter = .forSharing(); export.shouldOptimizeForNetworkUse = true
            if try await Self.isWritten(export, to: out, as: type) { break }; try? FileManager.default.removeItem(at: out); if attempt == 3 { throw AnonymizerError.unreadable(name) }
        }
        return FileOutput(file: out, newExtension: newExtension)
    }

    /// False if macOS stopped working on it: nothing moved for a minute.
    private static func isWritten(_ export: AVAssetExportSession, to out: URL, as type: AVFileType) async throws -> Bool {
        nonisolated(unsafe) let export = export; let answer = Recognition.Answer<Bool>(), moved = OSAllocatedUnfairLock(initialState: (share: -1.0, at: DispatchTime.now()))
        let writing = Task.detached { do { try await export.export(to: out, as: type); answer.give(.success(true)) } catch { answer.give(.failure(error)) } }
        let watching = Task.detached { for await s in export.states(updateInterval: 1) { if case .exporting(let p) = s { let f = p.fractionCompleted; moved.withLock { if f != $0.share { $0 = (f, .now()) } } } } }
        let patience = FrameReader.patience * 2, clock = Task.detached { while !answer.isKnown { try await Task.sleep(for: .seconds(1)); let m = moved.withLock { $0 }; if DispatchTime.now() > m.at + patience * (m.share > 0.99 ? 20 : 1) { answer.give(.success(false)) } } }
        defer { watching.cancel(); clock.cancel(); writing.cancel() }     // cancelling the task cancels the export
        return try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { answer.wait($0) } } onCancel: { answer.give(.failure(CancellationError())) }
    }

    /// Removes tags from sound files without touching the sound. Sizes stay, the tag areas become empty.
    static func stripped(_ data: Data, _ ext: String) -> Data {
        var b = [UInt8](data); func be(_ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) }
        func clear(_ r: Range<Int>) { for i in r.clamped(to: 0..<b.count) { b[i] = 0 } }
        if b.starts("RIFF", at: 0) {
            var p = 12; while p + 8 <= b.count { let n = b.u32(p + 4), id = String(decoding: b[p..<(p + 4)], as: UTF8.self), isInfo = id == "LIST" && b.starts("INFO", at: p + 8); if isInfo || ["id3 ", "ID3 ", "bext", "iXML", "_PMX", "cart", "axml", "JUNK", "IDIT", "note", "labl", "adtl"].contains(id) { b.replaceSubrange(p..<(p + 4), with: Array("JUNK".utf8)); clear((p + 8)..<(p + 8 + n)) }; p += 8 + n + n % 2 }
        } else if b.starts("FORM", at: 0) {
            var p = 12; while p + 8 <= b.count { let n = be(p + 4), id = String(decoding: b[p..<(p + 4)], as: UTF8.self); if ["NAME", "AUTH", "(c) ", "ANNO", "COMT", "ID3 ", "APPL"].contains(id) { b.replaceSubrange(p..<(p + 4), with: Array("JUNK".utf8)); clear((p + 8)..<(p + 8 + n)) }; p += 8 + n + n % 2 }
        } else if b.starts("fLaC", at: 0) {
            var p = 4; while p + 4 <= b.count { let last = b[p] & 0x80, t = b[p] & 0x7F, n = Int(b[p + 1]) << 16 | Int(b[p + 2]) << 8 | Int(b[p + 3]); if [2, 4, 5, 6].contains(t) { b[p] = last | 1; clear((p + 4)..<(p + 4 + n)) }; p += 4 + n; if last != 0 { break } }
        } else {
            var start = 0, end = b.count
            while b.starts("ID3", at: start), start + 10 < b.count { start += 10 + (Int(b[start + 6]) << 21 | Int(b[start + 7]) << 14 | Int(b[start + 8]) << 7 | Int(b[start + 9])) + (b[start + 5] & 0x10 != 0 ? 10 : 0) }
            if end - start > 128, b.starts("TAG", at: end - 128) { end -= 128 }
            if end - start > 32, b.starts("APETAGEX", at: end - 32) { let n = b.u32(end - 32 + 12); end = max(start, end - n - (b[end - 32 + 23] & 0x80 != 0 ? 32 : 0)) }
            return Data(b[min(start, end)..<end])
        }
        return Data(b)
    }
}

/// Reads the pictures of a film on a thread of its own. When many programs use it, the decoder of macOS sometimes stops answering for good; then the reading starts again at the same place.
final class FrameReader: @unchecked Sendable {
    private struct Stalled: Error {}
    private struct Sample: @unchecked Sendable { var buffer: CMSampleBuffer }
    /// Seconds to wait for one picture. `stalls`: for tests, how many pictures never come.
    @TaskLocal static var patience = 30.0
    @TaskLocal static var stalls = 0
    private let make: (_ from: Double) throws -> (AVAssetReader, AVAssetReaderOutput)
    private var reader: AVAssetReader, output: AVAssetReaderOutput, thread = DispatchQueue(label: "film", qos: .userInitiated), last = 0.0, restarts = 0, read = 0

    init(from start: Double = 0, _ make: @escaping (_ from: Double) throws -> (AVAssetReader, AVAssetReaderOutput)) throws { self.make = make; last = start; (reader, output) = try make(start) }
    deinit { stop() }
    /// A reader that hangs may also hang when it is told to stop.
    private func stop() { nonisolated(unsafe) let r = reader; DispatchQueue.global().async { r.cancelReading() } }

    func next(_ name: String) async throws -> (time: Double, sample: CMSampleBuffer)? {
        while true {
            try Task.checkCancellation(); let answer = Recognition.Answer<Sample?>(); nonisolated(unsafe) let output = output; read += 1; let comes = restarts >= Self.stalls || read % 5 != 0
            do {
                let sample = try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { c in
                        answer.wait(c); if comes { thread.async { answer.give(.success(output.copyNextSampleBuffer().map(Sample.init))) } }
                        DispatchQueue.global().asyncAfter(deadline: .now() + Self.patience) { [weak answer] in answer?.give(.failure(Stalled())) }
                    }
                } onCancel: { answer.give(.failure(CancellationError())) }
                guard let sample else { if reader.status == .failed { throw AnonymizerError.unreadable(name) }; return nil }
                let t = CMSampleBufferGetPresentationTimeStamp(sample.buffer).seconds; if t.isFinite { last = max(last, t) }; return (t, sample.buffer)
            } catch is Stalled {
                restarts += 1; guard restarts < 4 else { throw AnonymizerError.unreadable(name) }
                stop(); thread = DispatchQueue(label: "film", qos: .userInitiated); (reader, self.output) = try make(last)
            }
        }
    }
}

extension PlateModel {
    /// For films: also returns vague hits, which are used to follow a plate that is already known.
    static func weak(in image: CGImage) throws -> [VisualObject] { try PictureReader.plates(in: image, size: 640, threshold: 0.12).map { var o = $0; o.title = L("License plate", "Kennzeichen"); o.thumbnail = nil; return o } }
}
