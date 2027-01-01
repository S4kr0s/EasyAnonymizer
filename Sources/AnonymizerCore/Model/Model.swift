import CoreGraphics
import CryptoKit
import Foundation

// MARK: What a file contains

/// One piece of readable text inside a file: a paragraph, a table cell, a JSON value, a line in a photo.
public struct TextUnit: Sendable {
    public enum Role: Sendable {
        case prose        // sentences: every detector runs
        case value        // a field or cell
        case code         // source code and logs: patterns and known values
        case header       // a column title
        case identifier   // a JSON key, sheet name or file name; replacements must stay simple
        case fileName     // names of files and folders
        case technical    // markup nobody reads; only values already found elsewhere are looked for
    }
    public var text: String
    public var role: Role
    /// The field name that explains the value: a column title, a JSON key, an XML tag.
    public var key: String?
    /// Units with the same flow are read as one text, so an address over three lines is still one address.
    public var flow: Int
    /// Groups the cells of one column, so the column can be judged as a whole.
    public var column: Int?
    /// The value is a bare number in the file and has to stay one.
    public var isNumber = false
    /// The replacement has to have exactly the old length (binary formats).
    public var fixedLength = false
    /// Spreadsheets store dates as day counts.
    public var isDaySerial = false

    /// A field that holds sentences is read like a text.
    static func valueRole(_ s: String) -> Role {
        guard s.utf16.count > 20, s.contains(" ") else { return .value }; if s.utf16.count > 80 { return .prose }
        let words = s.split(separator: " "); return words.count >= 4 && words.filter { $0.first?.isLowercase == true }.count >= 2 ? .prose : .value
    }

    public init(_ text: String, role: Role = .prose, key: String? = nil, flow: Int = 0, column: Int? = nil) {
        self.text = text; self.role = role; self.key = key; self.flow = flow; self.column = column
    }
}

/// Four corners, 0...1, origin top left.
public struct Quad: Sendable, Hashable {
    public var a, b, c, d: CGPoint   // top left, top right, bottom right, bottom left (of the text, not the picture)
    public init(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) { self.a = a; self.b = b; self.c = c; self.d = d }
    public init(_ r: CGRect) {
        self.init(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY))
    }
    public var points: [CGPoint] { [a, b, c, d] }
    func mapped(_ f: (CGPoint) -> CGPoint) -> Quad { Quad(f(a), f(b), f(c), f(d)) }
    public var bounds: CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
    /// Upright when it is almost so anyway: recognized lines lean by a pixel or two, and a bar over straight text that leans looks wrong. Never covers less.
    public var straight: Quad {
        let p = points + [a], area = abs(zip(p, p.dropFirst()).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }) / 2, r = bounds; return r.width * r.height <= area * 1.2 ? Quad(r) : self
    }
    /// Grows the quad along its own axes, by a share of its height.
    public func grown(_ share: CGFloat, aspect: CGFloat = 1) -> Quad {
        // Work in a space where x and y have the same scale.
        func up(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * aspect, y: p.y) }
        func down(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / aspect, y: p.y) }
        let p = points.map(up)
        let h = max(hypot(p[3].x - p[0].x, p[3].y - p[0].y), hypot(p[2].x - p[1].x, p[2].y - p[1].y))
        func unit(_ v: CGPoint) -> CGPoint { let l = max(hypot(v.x, v.y), 1e-9); return CGPoint(x: v.x / l, y: v.y / l) }
        let u = unit(CGPoint(x: p[1].x - p[0].x + p[2].x - p[3].x, y: p[1].y - p[0].y + p[2].y - p[3].y))
        let v = unit(CGPoint(x: p[3].x - p[0].x + p[2].x - p[1].x, y: p[3].y - p[0].y + p[2].y - p[1].y))
        let g = h * share
        func move(_ q: CGPoint, _ su: CGFloat, _ sv: CGFloat) -> CGPoint { down(CGPoint(x: q.x + g * (su * u.x + sv * v.x), y: q.y + g * (su * u.y + sv * v.y))) }
        return Quad(move(p[0], -1, -1), move(p[1], 1, -1), move(p[2], 1, 1), move(p[3], -1, 1))
    }
}

/// A place in a picture, on a page or in a video.
public struct Region: Sendable, Hashable {
    public var page: Int
    public var quad: Quad
    public init(page: Int = 0, quad: Quad) { self.page = page; self.quad = quad }
}

/// Something seen rather than read: a face, a number plate, a QR code, or a box drawn by hand.
public struct VisualObject: @unchecked Sendable {
    public var category: Category
    public var title: String
    public var region: Region
    /// For faces: the strip over the eyes and, if known, the whole person.
    public var eyes: Quad?
    public var person: Quad?
    /// For videos: where it is over time.
    public var track: Track?
    public var thumbnail: CGImage?
    /// How sure the detector is.
    var confidence: Float = 1
    /// Faces: the quarter turns to the left after which the head is upright, -1 if it could be either way, nil if nobody looked.
    var turn: Int?
    public init(category: Category, title: String, region: Region, eyes: Quad? = nil, person: Quad? = nil, track: Track? = nil, thumbnail: CGImage? = nil) {
        self.category = category; self.title = title; self.region = region; self.eyes = eyes; self.person = person; self.track = track; self.thumbnail = thumbnail
    }
}

/// A box that moves through a video.
public struct Track: Sendable {
    public struct Key: Sendable { public var time: Double; public var quad: Quad; public var eyes: Quad?; public var person: Quad?; /** Followed by picture content, not recognised. */ public var isGuess = false }
    public var keys: [Key]
    public var start: Double, end: Double
    public init(keys: [Key], start: Double, end: Double) { self.keys = keys; self.start = start; self.end = end }
}

/// A detail that isn't part of the visible content: author, camera, position, edit history.
public struct MetadataItem: Sendable {
    public var name: String, value: String
    public init(_ name: String, _ value: String) { self.name = name; self.value = value }
}

public struct ChildFile: Sendable {
    public var name: String
    public var data: Data
    /// Largest size the replacement may have (pictures inside binary formats).
    public var maxBytes: Int?
    /// The picture has to stay in its format because the container names it.
    public var keepsFormat = true
    public init(name: String, data: Data, maxBytes: Int? = nil) { self.name = name; self.data = data; self.maxBytes = maxBytes }
}

/// How well the app understands a file. Shown to the user, so it has to be honest.
public enum Coverage: Int, Sendable, Comparable {
    case full          // read completely
    case partial       // read, but parts can't be judged (see notes)
    case textOnly      // unknown format: only plain readable text was found and replaced
    case none          // compressed, encrypted or unreadable
    /// Less was read: the worst of several is their `min`.
    public static func < (a: Coverage, b: Coverage) -> Bool { a.rawValue > b.rawValue }
}

// MARK: What to do with it

public struct TextEdit: Sendable {
    public var range: NSRange, replacement: String
    /// Text drawn on the black box when the style uses labels.
    public var label: String?
    public init(range: NSRange, replacement: String, label: String? = nil) { self.range = range; self.replacement = replacement; self.label = label }
}

public struct FileOutput: Sendable {
    public enum Body: Sendable { case data(Data), file(URL) }
    public var body: Body
    /// Set when the copy has another format than the original (for example .msg becomes .eml).
    public var newExtension: String?
    public init(_ data: Data, newExtension: String? = nil) { body = .data(data); self.newExtension = newExtension }
    public init(file: URL, newExtension: String? = nil) { body = .file(file); self.newExtension = newExtension }
    public func data() throws -> Data { switch body { case .data(let d): d; case .file(let u): try Data(contentsOf: u) } }
    public func write(to url: URL) throws {
        switch body {
        case .data(let d): try d.write(to: url)
        case .file(let u): try FileManager.default.copyItem(at: u, to: url)
        }
    }
}

public struct Edits: Sendable {
    public var texts: [Int: [TextEdit]] = [:]          // by unit
    public var objects: Set<Int> = []                  // visual objects to cover
    public var metadata: Set<Int> = []                 // metadata items to remove
    public var children: [Int: FileOutput] = [:]       // changed embedded files
    public var childNames: [Int: String] = [:]
    /// Places the check after writing found, on top of the user's choices.
    var extra: [Region] = []
    /// Values the check found in places no reader knows. They are overwritten with "xxx", byte by byte.
    var raw: Set<String> = []
    public var faceCover: FaceCover = .eyes
    public var drawsLabels = false
    public init() {}
    public var isEmpty: Bool { texts.isEmpty && objects.isEmpty && metadata.isEmpty && children.isEmpty && childNames.isEmpty && extra.isEmpty && raw.isEmpty }
}

extension Edits {
    /// "1234567" isn't in "12345678".
    static func cutsNumber(_ v: [UInt8], in b: [UInt8], at p: Int, step: Int = 1) -> Bool {
        func digit(_ q: Int) -> Bool { q >= 0 && q < b.count && b[q] >= 0x30 && b[q] <= 0x39 && (step == 1 || q + 1 < b.count && b[q + 1] == 0) }
        func isDigit(_ c: UInt8) -> Bool { c >= 0x30 && c <= 0x39 }
        return isDigit(v[0]) && digit(p - step) || isDigit(v[v.count - step]) && digit(p + v.count)
    }
    /// The same length, without a trace of the value. The start of a web address stays, so it is still one.
    static func filler(_ v: String) -> String {
        let start = v.range(of: "^[a-zA-Z]{3,6}://", options: .regularExpression)?.upperBound ?? v.startIndex
        // A number doesn't start with 0, so it is still one.
        var first = v.allSatisfy(\.isNumber); return v[..<start] + String(v[start...].map { c in if first { first = false; return "1" }; return c.isNumber ? "0" : c.isLetter ? "x" : c })
    }
}

public enum FaceCover: String, Codable, CaseIterable, Sendable { case eyes, face, person }

/// An opened file. Reading fills the lists, `write` returns the changed copy.
open class OpenFile: @unchecked Sendable {
    public internal(set) var units: [TextUnit] = []
    public internal(set) var objects: [VisualObject] = []
    public internal(set) var metadata: [MetadataItem] = []
    public internal(set) var children: [ChildFile] = []
    /// Names of the parts inside a document.
    var parts: [String] = []
    public internal(set) var coverage: Coverage = .full
    public internal(set) var notes: [String] = []
    /// Program code, or a text that belongs to a program.
    var isSource = false, isProgram = false, isLock = false, isStyle = false
    public init() {}
    /// Work that needs time (text recognition, video frames).
    func analyze(_ context: ReadContext) async throws {}
    func write(_ edits: Edits) async throws -> FileOutput { fatalError("write is not implemented") }
    /// Where a piece of text is in a picture; empty for files without pictures.
    public func regions(unit: Int, range: NSRange) -> [Region] { [] }
    /// Where the user finds this text, such as "Sheet 1, B4".
    public func location(unit: Int) -> String? { nil }
}

/// What was read in pictures and on pages, so the check after saving only looks at what changed.
final class Readings: @unchecked Sendable {
    private let lock = NSLock(); private var lines: [String: [SeenLine]] = [:], pages: [String: [String]] = [:]
    func lines(_ key: String) -> [SeenLine]? { lock.withLock { lines[key] } }
    func store(_ key: String, _ l: [SeenLine]) { lock.withLock { lines[key] = l } }
    /// The names of a document's pages; by default its fingerprint and the page number.
    func page(_ i: Int, of id: String) -> String { lock.withLock { pages[id].flatMap { i < $0.count ? $0[i] : nil } } ?? "\(id)|\(i)" }
    func name(_ id: String, pages new: [String]) { lock.withLock { pages[id] = new } }
    static func fingerprint(_ d: Data) -> String { SHA256.hash(data: d).map { String($0, radix: 36) }.joined(separator: ".") }
}

public struct ReadContext: Sendable {
    public var progress: @Sendable (Double) -> Void
    public var workFolder: URL
    /// The fingerprint of the file, for `readings`.
    var id = ""
    var readings = Readings()
    /// The check after saving needs the text, not the faces.
    var textOnly = false
    public init(workFolder: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) { self.workFolder = workFolder; self.progress = progress }
}

public enum AnonymizerError: LocalizedError, Equatable {
    case locked(String), unreadable(String), unsupported(String), tooLarge(String), notSeen(String), cancelled
    /// Trying again can help.
    public var isTemporary: Bool { if case .notSeen = self { true } else { false } }
    public var errorDescription: String? {
        switch self {
        case .locked(let name): L("“\(name)” is protected with a password. Remove the password first, then try again.", "„\(name)“ ist mit einem Passwort geschützt. Entferne zuerst das Passwort und versuche es dann noch einmal.")
        case .unreadable(let name): L("“\(name)” can't be read. The file may be damaged.", "„\(name)“ lässt sich nicht lesen. Die Datei ist vielleicht beschädigt.")
        case .unsupported(let name): L("EasyAnonymizer can’t look inside “\(name)”, so it made no copy. If you can, save it in a common format first.", "EasyAnonymizer kann nicht in „\(name)“ hineinsehen und hat deshalb keine Kopie gemacht. Speichere die Datei möglichst zuerst in einem gängigen Format.")
        case .tooLarge(let name): L("“\(name)” is too large.", "„\(name)“ ist zu groß.")
        case .notSeen(let name): L("The Mac’s text and picture recognition isn’t answering, so “\(name)” was not checked. Your Mac may be very busy. Try again in a moment.", "Die Text- und Bilderkennung des Mac antwortet nicht, deshalb wurde „\(name)“ nicht geprüft. Vielleicht ist dein Mac gerade sehr beschäftigt. Versuche es gleich noch einmal.")
        case .cancelled: L("Cancelled", "Abgebrochen")
        }
    }
}

// MARK: What was found

public struct Occurrence: Sendable, Hashable {
    public enum Place: Sendable, Hashable { case text(unit: Int, range: NSRange), object(Int), metadata(Int) }
    public var file: Int      // index into Job.files
    public var place: Place
    /// Decides which of two overlapping occurrences is replaced.
    public internal(set) var rank = 50
}

/// One thing to hide, wherever it appears. One switch on screen.
public struct Finding: Identifiable, @unchecked Sendable {
    public enum Source: Int, Sendable { case pattern, field, name, model, linked, picture, metadata, you }
    public let id: Int
    public var category: Category
    public var value: String
    public var occurrences: [Occurrence]
    /// How often it appears; `occurrences` also holds places hidden under a larger find.
    public var count = 1
    public var source: Source
    public var isOn: Bool
    /// Possible, not certain. Shown with a hint.
    public var isUnsure = false
    public var thumbnail: CGImage?
}
