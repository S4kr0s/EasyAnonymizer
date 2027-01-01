import CoreGraphics
import Foundation

/// Names of files and folders, handled like any other text.
final class NamesFile: OpenFile, @unchecked Sendable {
    func add(_ name: String) -> Int { var u = TextUnit(name, role: .fileName, flow: -1); u.column = nil; units.append(u); return units.count - 1 }
    override func location(unit: Int) -> String? { L("File name", "Dateiname") }
}

/// A folder or an app package: a tree of files that belong together.
final class FolderFile: OpenFile, @unchecked Sendable { override func write(_ edits: Edits) async throws -> FileOutput { FileOutput(Data()) } }

/// One run over the files the user dropped: read, find, decide, write, check.
public final class Job: @unchecked Sendable {
    public struct Node: Identifiable, @unchecked Sendable {
        public let id: Int
        public let file: OpenFile
        public let name: String
        /// The file this one is inside of (a picture in a Word file, a file in a ZIP).
        public let parent: Int?
        let child: Int?
        let original: Data?
        let url: URL?
        /// For files in a folder: the path from the dropped folder.
        let path: String?
        var isFolder: Bool { file is FolderFile }
    }
    public let urls: [URL]
    public private(set) var options: Options { didSet { ready = nil } }
    public private(set) var plan = Plan()
    public private(set) var nodes: [Node] = []
    public private(set) var findings: [Finding] = [] { didSet { ready = nil } }
    public private(set) var skipped: [(name: String, reason: String)] = []
    public private(set) var usedModel = false
    public private(set) var modelReadShare = 1.0
    private var modelMissed = 0
    private var roots: [Int] = []
    private let names = NamesFile()
    private var nameUnits: [Int: [(unit: Int, component: Int)]] = [:]     // node → its name parts
    let folder: URL
    private var standIns = StandIns(style: .standIns) { didSet { ready = nil } }
    /// What `edits()` worked out last; anything that changes it clears it.
    private var ready: [Edits]?
    private var owners: [String: String] = [:]
    private let cache = ModelCache()
    private var manual: [Finding] = []
    private let isCheck: Bool
    private let readings: Readings

    public init(urls: [URL], options: Options) { self.urls = urls; self.options = options; isCheck = false; readings = Readings(); folder = WorkFolder.make() }
    private init(check urls: [URL], _ known: Readings) { readings = known; self.urls = urls; var o = Options(); o.usesLanguageModel = false; options = o; isCheck = true; folder = WorkFolder.make() }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Everything a detector looks at: the files, then their names.
    private var allFiles: [OpenFile] { nodes.map(\.file) + [names] }
    public var coverage: Coverage { nodes.map(\.file.coverage).min() ?? .full }
    public var notes: [String] {
        var out: [String] = [], texts: [String] = [], names: [String: [String]] = [:]; let alone = nodes.count == 1 ? 0 : roots.count == 1 ? roots[0] : -1
        for n in nodes { for t in n.file.notes { if n.id == alone { if !out.contains(t) { out.append(t) } } else if names[t] == nil { names[t] = [n.name]; texts.append(t) } else if !names[t]!.contains(n.name) { names[t]!.append(n.name) } } }
        // The same about nine pictures in one document is one line.
        for t in texts { let n = names[t]!; if n.count < 4 { out += n.map { "\($0): \(t)" } } else { out.append(L("\(n[0]) and \(n.count - 1) more: \(t)", "\(n[0]) und \(n.count - 1) weitere: \(t)")) } }
        for s in skipped { out.append("\(s.name): \(s.reason)") }
        if modelMissed > 0 { out.append(L("Apple Intelligence couldn’t read every part of the text. The built-in rules read everything.", "Apple Intelligence konnte nicht jeden Teil des Texts lesen. Die festen Regeln haben alles gelesen.")) }
        if modelReadShare < 1 { out.append(L("Very long text: Apple Intelligence read the first \(Int(modelReadShare * 100)) %. The built-in rules read everything.", "Sehr langer Text: Apple Intelligence hat die ersten \(Int(modelReadShare * 100)) % gelesen. Die festen Regeln haben alles gelesen.")) }
        return out
    }

    // MARK: Reading

    /// - Parameter progress: 0...1 and what is happening.
    public func read(progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }) async throws {
        var failed: AnonymizerError?
        for url in urls {
            try Task.checkCancellation()
            var isDirectory: ObjCBool = false; guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { throw AnonymizerError.unreadable(url.lastPathComponent) }
            let start = nodes.count
            do { if isDirectory.boolValue { try await openFolder(url, progress) } else { try await open(url: url, path: nil, parent: nil, depth: 0, progress) } }
            // One file with a password doesn't stop the others; it is named instead.
            catch let e as AnonymizerError where e != .cancelled && urls.count > 1 { failed = failed ?? e; leaveOut(url.lastPathComponent, e, from: start) }
        }
        guard !nodes.isEmpty else { throw failed ?? AnonymizerError.unreadable(urls.first?.lastPathComponent ?? "") }
    }

    /// Also takes back what was already read of it: a document whose picture couldn't be looked at must not be written.
    private func leaveOut(_ name: String, _ e: AnonymizerError, from start: Int) {
        nodes.removeSubrange(start...); roots.removeAll { $0 >= start }; nameUnits = nameUnits.filter { $0.key < start }
        // Nobody needs to decide about the name of a file that isn't copied.
        let used = Set(nameUnits.values.flatMap { $0.map(\.0) }); nameIndex = nameIndex.filter { used.contains($0.value) }; for u in names.units.indices where !used.contains(u) { names.units[u].text = "" }
        skipped.append((name, (e.errorDescription ?? "") + " " + L("It is not copied.", "Sie wird nicht kopiert.")))
    }
    private static let leftOut: Set<String> = [".git", ".svn", ".hg", ".DS_Store", "__MACOSX", ".Spotlight-V100", ".Trashes", ".fseventsd"]
    private func openFolder(_ url: URL, _ progress: @escaping @Sendable (Double, String) -> Void) async throws {
        let root = nodes.count; nodes.append(Node(id: root, file: FolderFile(), name: url.lastPathComponent, parent: nil, child: nil, original: nil, url: url, path: nil)); roots.append(root); addNames(root, [url.lastPathComponent])
        var files: [(URL, String)] = []; let base = url.standardizedFileURL.path
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey]) else { throw AnonymizerError.unreadable(url.lastPathComponent) }
        while let u = walk.nextObject() as? URL {
            let name = u.lastPathComponent
            if Self.leftOut.contains(name) { walk.skipDescendants(); if name == ".git" { skipped.append((name, L("The version history is not copied, because it holds every old state.", "Der Versionsverlauf wird nicht kopiert, weil er jeden alten Stand enthält."))) }; continue }
            let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if v?.isSymbolicLink == true { skipped.append((name, L("Links to other files are not copied.", "Verweise auf andere Dateien werden nicht kopiert."))); continue }
            if v?.isRegularFile == true { let full = u.standardizedFileURL.path; files.append((u, full.hasPrefix(base + "/") ? String(full.dropFirst(base.count + 1)) : name)) }
            if files.count > 50_000 { throw AnonymizerError.tooLarge(url.lastPathComponent) }
        }
        files.sort { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
        for (i, f) in files.enumerated() {
            try Task.checkCancellation(); let done = Double(i), n = Double(files.count), start = nodes.count
            do { try await open(url: f.0, path: f.1, parent: root, depth: 0) { p, t in progress((done + p) / n, t) } }
            catch let e as AnonymizerError where e != .cancelled { leaveOut(f.1, e, from: start) }
        }
    }

    private func open(url: URL, path: String?, parent: Int?, depth: Int, _ progress: @escaping @Sendable (Double, String) -> Void) async throws {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0, name = url.lastPathComponent
        var head = Data(); if let h = try? FileHandle(forReadingFrom: url) { head = (try? h.read(upToCount: 4096)) ?? Data(); try? h.close() } else { throw AnonymizerError.unreadable(name) }
        // Films stay on the disk; everything else is read into memory.
        let isMedia = Opener.isMedia([UInt8](head), ext: url.pathExtension.lowercased()); guard isMedia || size < 3_000_000_000 else { throw AnonymizerError.tooLarge(name) }
        let data = isMedia ? head : try Data(contentsOf: url)
        try await add(data: data, url: url, name: name, path: path, parent: parent, child: nil, depth: depth, progress)
    }

    private func add(data: Data, url: URL?, name: String, path: String?, parent: Int?, child: Int?, depth: Int, _ progress: @escaping @Sendable (Double, String) -> Void) async throws {
        progress(0, name)
        var context = ReadContext(workFolder: folder) { progress($0 * 0.9, name) }; context.readings = readings; context.textOnly = isCheck; context.id = Readings.fingerprint(data)
        let file = try await Opener.open(data: data, url: url, name: name, context: context)
        if let child, let p = parent, let n = nodes[p].file.children[child].maxBytes { (file as? ImageFile)?.maxBytes = n; (file as? SplicedFile)?.maxBytes = n }
        if file.coverage == .none, child == nil, !isCheck { throw AnonymizerError.unsupported(name) }
        do { try await file.analyze(context) } catch is Recognition.Failed { throw AnonymizerError.notSeen(name) }
        let id = nodes.count; nodes.append(Node(id: id, file: file, name: name, parent: parent, child: child, original: file is MediaFile ? nil : data, url: url, path: path))
        if parent == nil { roots.append(id) }
        if let path { addNames(id, path.components(separatedBy: "/")) } else if parent == nil { addNames(id, [name]) } else if nodes[parent!].file is ArchiveFile { addNames(id, name.components(separatedBy: "/")) }
        guard !file.children.isEmpty else { return }
        guard depth < 5 else { file.notes.append(L("Nested too deeply: files inside were not checked.", "Zu tief verschachtelt: Enthaltene Dateien wurden nicht geprüft.")); file.coverage = min(file.coverage, .partial); return }
        for (i, c) in file.children.enumerated() {
            try Task.checkCancellation()
            do { try await add(data: c.data, url: nil, name: c.name, path: nil, parent: id, child: i, depth: depth + 1) { _, _ in progress(Double(i) / Double(file.children.count), name) } }
            catch AnonymizerError.locked { file.notes.append(L("“\(c.name)” inside is protected with a password and was not checked.", "„\(c.name)“ darin ist mit einem Passwort geschützt und wurde nicht geprüft.")); file.coverage = min(file.coverage, .partial) }
            catch AnonymizerError.unreadable { unread += 1; file.notes.append(L("“\(c.name)” inside can’t be read and was not checked.", "„\(c.name)“ darin ist nicht lesbar und wurde nicht geprüft.")); file.coverage = min(file.coverage, .partial) }
        }
    }

    /// Files inside others that couldn't be opened.
    private var unread = 0
    private var nameIndex: [String: Int] = [:]
    private func addNames(_ node: Int, _ parts: [String]) {
        nameUnits[node] = parts.enumerated().map { i, p in
            // The ending stays; it says how to open the file.
            let text = i == parts.count - 1 ? Self.stem(p) : p; if let u = nameIndex[text] { return (u, i) }
            let u = names.add(text); nameIndex[text] = u; return (u, i)
        }
    }
    static func stem(_ n: String) -> String { let e = (n as NSString).pathExtension; return e.isEmpty || e.count > 10 || n.hasPrefix(".") && !n.dropFirst().contains(".") ? n : String(n.dropLast(e.count + 1)) }

    // MARK: Finding

    /// Can run again with other options or another wish; the files stay open.
    public func find(options new: Options? = nil, progress: @escaping @Sendable (Double) -> Void = { _ in }) async {
        let old = Dictionary(findings.map { (Self.key($0), $0.isOn) }) { a, _ in a }, oldDefaults = defaults
        if let new { options = new }
        plan = await Self.understand(options.instruction, usesModel: options.usesLanguageModel)
        let files = allFiles, detector = Detector(files: files, options: options, plan: plan, cache: cache)
        // Inside a document, files name each other by such numbers. Changing one would tear them apart.
        detector.partNames = Set(nodes.flatMap { ([$0.name] + $0.file.parts).flatMap(Detector.uniqueIDs) })
        await detector.run(progress: progress)
        usedModel = options.usesLanguageModel && LocalModel.isReady; modelReadShare = detector.modelReadShare; modelMissed = detector.modelMissed; owners = detector.ownerOf
        build(detector, files)
        // Switches the user moved stay where they are.
        for i in findings.indices { let k = Self.key(findings[i]); if let was = old[k], let d = oldDefaults[k], was != d { findings[i].isOn = was } }
        makeStandIns(files)
    }
    private var defaults: [String: Bool] = [:]
    private static func key(_ f: Finding) -> String { "\(f.category.rawValue)|\(f.value)|\(f.source == .picture ? "\(f.occurrences.first?.hashValue ?? 0)" : "")" }

    /// Reads the wish by rule; what the rules don't understand goes to the language model.
    public static func understand(_ wish: String, usesModel: Bool = true) async -> Plan {
        guard wish.contains(where: \.isLetter) else { return Plan() }
        let (plan, complete) = Plan.read(wish); if complete || !usesModel { return plan }
        guard var better = await LocalModel.plan(for: wish) else { return plan }
        for w in plan.hideWords where !better.hideWords.contains(w) { better.hideWords.append(w) }; for w in plan.keepWords where !better.keepWords.contains(w) { better.keepWords.append(w) }
        better.keepWords.removeAll { better.hideWords.contains($0) && !plan.keepWords.contains($0) }; return better
    }

    private func build(_ detector: Detector, _ files: [OpenFile]) {
        struct Group { var category: Category; var values: [String: Int] = [:]; var spots: [Occurrence] = []; var source: Finding.Source; var unsure = true; var order: (Int, Int, Int) }
        var groups: [String: Group] = [:], shadows: [(String, Occurrence, String)] = []
        for (f, byUnit) in detector.spans.enumerated() { for u in byUnit.keys.sorted() {
            let text = files[f].units[u].text as NSString, spans = byUnit[u]!.sorted { ($0.rank, $0.range.length) > ($1.rank, $1.range.length) }; var taken: [(NSRange, Category)] = []
            for s in spans where s.range.location + s.range.length <= text.length && s.range.length > 0 {
                let value = Detector.decoded(text.substring(with: s.range)), key = "\(s.category.rawValue)|\(owner(value, s.category))", spot = Occurrence(file: f, place: .text(unit: u, range: s.range), rank: s.rank)
                // What is part of something larger isn't listed again. Links are the exception: without the link, its parts still count.
                if taken.contains(where: { $0.1 != .link && NSIntersectionRange($0.0, s.range).length == s.range.length }) { shadows.append((key, spot, value)); continue }
                taken.append((s.range, s.category))
                if groups[key] == nil { groups[key] = Group(category: s.category, source: s.source, order: (f, u, s.range.location)) }
                groups[key]!.values[value, default: 0] += 1; groups[key]!.spots.append(spot); if !s.isUnsure { groups[key]!.unsure = false }
                if s.source == .you { groups[key]!.source = .you }
            }
        } }
        // Hidden under a larger find: used when the larger one is switched off.
        var seen = Set(groups.values.flatMap(\.spots)); for (key, spot, _) in shadows where groups[key] != nil && seen.insert(spot).inserted { groups[key]!.spots.append(spot) }
        let on = plan.categories(from: options.categories); var list: [Finding] = []
        func isKept(_ v: String) -> Bool { let n = Detector.normal(v, .custom); return (options.neverHide + plan.keepWords).contains { w in let k = Detector.normal(w, .custom); return !k.isEmpty && (n == k || !Detector.ranges(of: k, in: n).isEmpty) } }
        for (_, g) in groups.sorted(by: { ($0.value.category, $0.value.order.0, $0.value.order.1, $0.value.order.2) < ($1.value.category, $1.value.order.0, $1.value.order.1, $1.value.order.2) }) {
            // People are shown with their full name, everything else as written most often.
            let words = { (s: String) in g.category == .person ? min(s.split(separator: " ").count, 3) : 0 }
            let value = g.values.max { (words($0.key), $0.value, $0.key.count, $1.key) < (words($1.key), $1.value, $1.key.count, $0.key) }!.key
            var o = on.contains(g.category) && !isKept(value); if g.source == .you { o = true }
            list.append(Finding(id: list.count, category: g.category, value: Self.shown(value, g.spots.first, files), occurrences: g.spots, count: g.values.values.reduce(0, +), source: g.source, isOn: o, isUnsure: g.unsure))
        }
        var number: [String: Int] = [:]
        for (f, file) in files.enumerated() {
            for (i, o) in file.objects.enumerated() where o.category != .custom {
                number[o.title, default: 0] += 1; let backs = o.category == .face && o.eyes == nil && o.person != nil
                var title = o.title; if o.category != .code && o.category != .voice { title += " \(number[o.title]!)" }
                // In a film the time says which one it is.
                if o.category != .voice, let a = o.track?.start, let z = o.track?.end { func clock(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }; title += Int(a) == Int(z) ? " (\(clock(a)))" : " (\(clock(a))–\(clock(z)))" }
                list.append(Finding(id: list.count, category: o.category, value: title, occurrences: [Occurrence(file: f, place: .object(i))], source: .picture, isOn: on.contains(o.category) && !(backs && options.faceCover != .person), isUnsure: backs, thumbnail: o.thumbnail))
            }
            for (i, m) in file.metadata.enumerated() {
                let spot = Occurrence(file: f, place: .metadata(i))
                if let j = list.firstIndex(where: { $0.category == .metadata && $0.value == "\(m.name): \(m.value)" }) { list[j].occurrences.append(spot); list[j].count += 1 }
                else if m.name == L("Press details", "Pressedaten"), let j = list.firstIndex(where: { $0.category == .metadata && $0.value.contains(m.value) && $0.occurrences.contains { $0.file == f } }) { list[j].occurrences.append(spot) }
                else { list.append(Finding(id: list.count, category: .metadata, value: "\(m.name): \(m.value)", occurrences: [spot], source: .metadata, isOn: on.contains(.metadata))) }
            }
        }
        for m in manual { var f = m; f = Finding(id: list.count, category: f.category, value: f.value, occurrences: f.occurrences, source: .you, isOn: f.isOn, isUnsure: false, thumbnail: f.thumbnail); list.append(f) }
        defaults = Dictionary(list.map { (Self.key($0), $0.isOn) }) { a, _ in a }; findings = list
    }
    private static func shown(_ v: String, _ spot: Occurrence?, _ files: [OpenFile]) -> String {
        if let spot, case .text(let u, _) = spot.place, files[spot.file].units[u].isDaySerial, let d = Double(v) { return Date(timeIntervalSince1970: (d - 25569) * 86400).formatted(.dateTime.day().month().year()) }
        return v.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
    }
    private func owner(_ v: String, _ c: Category) -> String { let n = Detector.normal(v, c); return owners["\(c.rawValue)|\(n)"] ?? n }

    private func makeStandIns(_ files: [OpenFile]) {
        var taken: Set<String> = []; var budget = 3_000_000
        for f in files { for u in f.units where u.role != .technical && budget > 0 { for w in u.text.split(whereSeparator: { !$0.isLetter }) where w.count > 2 { taken.insert(w.lowercased()); budget -= 1 } } }
        for f in files { for u in f.units where budget > 0 && u.role != .technical && u.text.utf16.count <= 24 && u.text.contains(where: \.isNumber) { taken.insert(u.text); budget -= 1 } }
        var full: [(first: String, last: String)] = []; for f in findings where f.category == .person { let p = Detector.nameParts(f.value).map { $0.lowercased() }; if p.count > 1 { full.append(f.value.contains(",") ? (p[1], p[0]) : (p[0], p[p.count - 1])) } }
        // First and last name in two columns or fields next to each other belong together as well.
        for f in files {
            var first: (at: Int, name: String)?, last: (at: Int, name: String)?, column = -1, seen: Set<String> = []
            for (i, u) in f.units.enumerated() where u.role == .value {
                // The next row or record begins where the columns start over or a field comes again.
                if let c = u.column { if c <= column { first = nil; last = nil }; column = c } else if let k = u.key, !seen.insert(k).inserted { first = nil; last = nil; seen = [k] }
                guard let k = u.key, let isFamily = FieldNames.isFamilyName(k) else { continue }; let words = Detector.nameParts(u.text).map { $0.lowercased() }; guard let name = isFamily ? words.last : words.first else { continue }
                full.append(isFamily ? ("", name) : (name, "")); if isFamily { last = (i, name) } else { first = (i, name) }
                if let a = first, let b = last, u.column != nil || abs(a.at - b.at) < 5 { full.append((a.name, b.name)); first = nil; last = nil }
            }
        }
        var found: Set<String> = [], dates: Set<String> = []
        for f in findings { for o in f.occurrences { if case .text(let u, let r) = o.place, r.length >= (f.category == .money ? 3 : 4) { let v = (files[o.file].units[u].text as NSString).substring(with: r); if v.contains(where: \.isNumber) { found.insert(v); if f.category == .date { dates.insert(v) } } } } }
        standIns = StandIns(style: options.style, taken: taken, found: found, names: full, dates: dates)
    }

    // MARK: The user's choices

    public func set(_ id: Int, on: Bool) { guard findings.indices.contains(id) else { return }; findings[id].isOn = on; if let m = manual.firstIndex(where: { $0.value == findings[id].value }) { manual[m].isOn = on } }
    public func set(_ category: Category, on: Bool) { for i in findings.indices where findings[i].category == category { set(i, on: on) } }
    public func setStyle(_ s: Style) { guard s != options.style else { return }; options.style = s; makeStandIns(allFiles) }
    public func setFaceCover(_ c: FaceCover) { options.faceCover = c; for i in findings.indices where findings[i].category == .face && findings[i].isUnsure { findings[i].isOn = c == .person } }
    public func setRenames(_ on: Bool) { options.renamesFiles = on }

    /// Hides a word everywhere, chosen by the user in the text.
    @discardableResult public func hide(_ word: String) -> Int? {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines); guard !w.isEmpty else { return nil }
        if let i = findings.firstIndex(where: { $0.value.caseInsensitiveCompare(w) == .orderedSame }) { set(i, on: true); return i }
        var spots: [Occurrence] = []
        for (f, file) in allFiles.enumerated() { for (u, unit) in file.units.enumerated() { let ns = unit.text as NSString; var r = NSRange(location: 0, length: ns.length); while true { let m = ns.range(of: w, options: .caseInsensitive, range: r); if m.location == NSNotFound { break }; spots.append(Occurrence(file: f, place: .text(unit: u, range: m), rank: 102)); r = NSRange(location: m.location + m.length, length: ns.length - m.location - m.length) } } }
        guard !spots.isEmpty else { return nil }
        let f = Finding(id: findings.count, category: .custom, value: w, occurrences: spots, count: spots.count, source: .you, isOn: true); findings.append(f); manual.append(f); return f.id
    }
    /// Covers a box drawn by hand.
    @discardableResult public func cover(node: Int, page: Int, rect: CGRect) -> Int {
        let file = nodes[node].file; let n = manual.filter { $0.thumbnail != nil || $0.occurrences.contains { if case .object = $0.place { return true }; return false } }.count + 1
        file.objects.append(VisualObject(category: .custom, title: L("Your own area", "Eigener Bereich"), region: Region(page: page, quad: Quad(rect))))
        let f = Finding(id: findings.count, category: .custom, value: L("Your own area \(n)", "Eigener Bereich \(n)"), occurrences: [Occurrence(file: node, place: .object(file.objects.count - 1))], source: .you, isOn: true); findings.append(f); manual.append(f); return f.id
    }

    // MARK: Edits

    /// What has to change in every file, with the current switches.
    func edits() -> [Edits] { if let ready { return ready }; let e = workOut(); ready = e; return e }
    private func workOut() -> [Edits] {
        let files = allFiles; var out = files.map { _ in Edits() }
        var spots: [Int: [Int: [(NSRange, Int, Category)]]] = [:]
        for f in findings where f.isOn { for o in f.occurrences { switch o.place {
            case .text(let u, let r): if o.file == nodes.count, !options.renamesFiles { continue }; spots[o.file, default: [:]][u, default: []].append((r, o.rank, f.category))
            case .object(let i): out[o.file].objects.insert(i)
            case .metadata(let i): out[o.file].metadata.insert(i)
        } } }
        for (f, units) in spots { for (u, list) in units {
            let unit = files[f].units[u], text = unit.text as NSString; var taken: [NSRange] = [], result: [TextEdit] = []
            // A private web address goes as a whole, with everything that is in it.
            func weight(_ s: (NSRange, Int, Category)) -> Int { s.2 == .link && list.contains { $0.2 != .link && NSIntersectionRange($0.0, s.0).length == $0.0.length } ? 200 : s.1 }
            for (r, _, c) in list.map({ ($0.0, weight($0), $0.2) }).sorted(by: { ($0.1, $0.0.length) > ($1.1, $1.0.length) }) where !taken.contains(where: { NSIntersectionRange($0, r).length > 0 }) {
                taken.append(r); let written = text.substring(with: r), old = Detector.decoded(written), own = owner(old, c)
                var new = standIns.replacement(for: old, category: c, owner: own, isNumber: unit.isNumber, isSerial: unit.isDaySerial, role: unit.role)
                if old != written, c != .link { new = new.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? new }
                result.append(TextEdit(range: r, replacement: new, label: "\(c.label) \(standIns.labelNumber(c, own))"))
            }
            // Half-covered finds: what sticks out of the stronger one goes too.
            for (r, _, c) in list { var rest = [r]; for t in taken { rest = rest.flatMap { Self.minus($0, t) } }; for whole in rest { guard let p = Self.sticksOut(whole, text, c) else { continue }; taken.append(p); let old = text.substring(with: p); result.append(TextEdit(range: p, replacement: standIns.replacement(for: old, category: c, owner: owner(old, c), isNumber: unit.isNumber, role: unit.role), label: c.label)) } }
            out[f].texts[u] = result
        } }
        for (n, r) in repairs { out[n].extra = r }; for (n, v) in rawRepairs { out[n].raw = v }
        for i in out.indices { out[i].faceCover = options.faceCover; out[i].drawsLabels = options.style == .labels }
        return out
    }
    /// What is left of a find beside a stronger one: without the gap around it, and only if it says something. The " zu " in
    /// "Universität zu Kiel" and the "Vers.-Nr." in front of a number stay.
    private static func sticksOut(_ r: NSRange, _ text: NSString, _ c: Category) -> NSRange? {
        var r = r; let edge = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:/|·•-–—(")), tail = edge.union(CharacterSet(charactersIn: ".)"))
        func isIn(_ i: Int, _ set: CharacterSet) -> Bool { Unicode.Scalar(text.character(at: i)).map(set.contains) ?? false }
        while r.length > 0, isIn(r.location, tail) { r.location += 1; r.length -= 1 }; while r.length > 0, isIn(NSMaxRange(r) - 1, edge) { r.length -= 1 }
        guard r.length > 0 else { return nil }; let s = text.substring(with: r); guard matters(s) else { return nil }
        let hasDigit = s.contains(where: \.isNumber)
        switch c {
        case .person, .organization, .place, .address: return hasDigit || s.contains(where: \.isUppercase) || s.unicodeScalars.contains { $0.value > 0x2E7F } ? r : nil
        case .idNumber, .bank, .phone, .plate, .birthDate, .date, .money: return hasDigit ? r : nil
        default: return r
        }
    }
    /// "Frau " or "Dr. " next to a name says nothing.
    private static func matters(_ s: String) -> Bool { let w = s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init); return !w.allSatisfy { $0.count < 2 || Names.notNames.contains($0) || ["dr", "prof", "med", "dipl", "ing", "mr", "ms", "von", "van", "de", "und", "and", "mailto", "tel", "sms", "callto", "http", "https", "www", "sip"].contains($0) } }
    private static func minus(_ a: NSRange, _ b: NSRange) -> [NSRange] {
        let i = NSIntersectionRange(a, b); guard i.length > 0 else { return [a] }
        return [NSRange(location: a.location, length: i.location - a.location), NSRange(location: i.location + i.length, length: a.location + a.length - i.location - i.length)].filter { $0.length > 0 }
    }
    static func changed(_ text: String, _ edits: [TextEdit]?) -> String {
        guard let edits else { return text }; let s = (text as NSString).mutableCopy() as! NSMutableString
        for e in edits.sorted(by: { $0.range.location > $1.range.location }) { s.replaceCharacters(in: e.range, with: e.replacement) }; return s as String
    }
    /// The new name of a file, or of every step of its path.
    func newPath(_ node: Int, _ e: Edits) -> [String] {
        let old = nodes[node].path?.components(separatedBy: "/") ?? (nodes[node].parent == nil ? [nodes[node].name] : nodes[node].name.components(separatedBy: "/"))
        return (nameUnits[node] ?? []).map { unit, i in
            let new = Self.changed(names.units[unit].text, e.texts[unit]).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-"), ext = i == old.count - 1 ? String(old[i].dropFirst(names.units[unit].text.count)) : ""
            return (new.isEmpty ? "file" : new) + ext
        }
    }

    // MARK: Writing

    public struct Result: Sendable {
        public var urls: [URL] = []
        public var hidden = 0
        /// Values that are still in the copy. Has to be empty.
        public var leftovers: [(value: String, file: String)] = []
        public var checked = true
        public var coverage = Coverage.full
        public var isClean: Bool { leftovers.isEmpty && checked && coverage == .full }
    }

    /// The changed files, bottom-up: pictures first, then the documents they are in.
    private func outputs(_ all: [Edits], progress: @escaping @Sendable (Double) -> Void) async throws -> [Int: FileOutput] {
        var edits = all, out: [Int: FileOutput] = [:]; let nameEdits = all[nodes.count]
        for (done, node) in nodes.reversed().enumerated() {
            try Task.checkCancellation(); progress(Double(done) / Double(nodes.count))
            if let p = node.parent, let c = node.child, nodes[p].file is ArchiveFile { let new = newPath(node.id, nameEdits).joined(separator: "/"); if new != node.name { edits[p].childNames[c] = new } }
            guard !node.isFolder, !edits[node.id].isEmpty else { continue }
            let result = try await node.file.write(edits[node.id]); out[node.id] = result
            if let p = node.parent, let c = node.child { edits[p].children[c] = result }
        }
        return out
    }

    /// Writes the copies, checks them, and only then puts them next to the originals (or into `target`).
    /// What the check still finds is covered as well, and the copy is written again.
    public func save(to target: URL? = nil, progress: @escaping @Sendable (Double, String) -> Void = { _, _ in }) async throws -> Result {
        guard !roots.isEmpty else { throw AnonymizerError.unreadable(urls.first?.lastPathComponent ?? "") }
        let fm = FileManager.default; var result = Result(); repairs = [:]; rawRepairs = [:]; result.hidden = findings.filter(\.isOn).count; result.coverage = coverage
        var staged: [URL] = [], base = 0.0
        for round in 0..<3 {
            let share = round == 0 ? 0.8 : 0.1, from = base; base += share
            let stage = folder.appendingPathComponent("copy-\(UUID().uuidString)", isDirectory: true); staged = try await write(into: stage) { progress(from + $0 * share * 0.5, L("Writing", "Schreiben")) }
            progress(from + share * 0.55, L("Checking", "Prüfen")); result.checked = true
            let left: [Leftover]; do { left = try await check(staged) { progress(from + share * (0.55 + $0 * 0.45), L("Checking", "Prüfen")) } } catch is CancellationError { throw CancellationError() } catch { result.checked = false; break }
            result.leftovers = left.map { ($0.value, $0.file) }
            guard !left.isEmpty, round < 2, repair(left) else { break }
        }
        for (root, u) in zip(roots, staged) {
            var place = target ?? nodes[root].url!.deletingLastPathComponent(); if !fm.isWritableFile(atPath: place.path) { place = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory }
            let end = Self.free(place.appendingPathComponent(u.lastPathComponent, isDirectory: nodes[root].isFolder)); try fm.moveItem(at: u, to: end); result.urls.append(end)
        }
        progress(1, ""); return result
    }
    /// One folder per dropped item, so equal names don't meet.
    private func write(into stage: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [URL] {
        let all = edits(), out = try await outputs(all, progress: progress), fm = FileManager.default, mark = L(" (anonymized)", " (anonymisiert)"); var urls: [URL] = []
        for root in roots {
            let node = nodes[root], name = newPath(root, all[nodes.count]).first ?? node.name, place = stage.appendingPathComponent("\(root)", isDirectory: true); try fm.createDirectory(at: place, withIntermediateDirectories: true)
            if node.isFolder {
                let copy = place.appendingPathComponent(name + mark, isDirectory: true); try fm.createDirectory(at: copy, withIntermediateDirectories: true)
                for n in nodes where n.parent == root && n.path != nil {
                    var parts = newPath(n.id, all[nodes.count]); if let e = out[n.id]?.newExtension { parts[parts.count - 1] = Self.stem(parts.last!) + "." + e }
                    let u = Self.free(parts.reduce(copy) { $0.appendingPathComponent($1) }); try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try put(n, out[n.id], u)
                    if let m = try? fm.attributesOfItem(atPath: n.url!.path)[.posixPermissions] as? Int, m & 0o111 != 0 { try? fm.setAttributes([.posixPermissions: m], ofItemAtPath: u.path) }
                }
                urls.append(copy)
            } else {
                // Copies of hidden files such as .env are visible, or nobody would find them.
                let visible = name.hasPrefix(".") ? String(name.dropFirst()) : name, stem = Self.stem(visible), ext = out[root]?.newExtension ?? String(visible.dropFirst(stem.count + 1)); let u = place.appendingPathComponent(stem + mark + (ext.isEmpty ? "" : "." + ext)); try put(node, out[root], u); urls.append(u)
            }
        }
        return urls
    }

    struct Leftover { var value: String, file: String, node: Int?, regions: [Region], count = 0 }
    private var repairs: [Int: [Region]] = [:] { didSet { ready = nil } }
    private var rawRepairs: [Int: Set<String>] = [:] { didSet { ready = nil } }
    /// Covers what the check found. Returns false if there is nothing to be done about it.
    private func repair(_ left: [Leftover]) -> Bool {
        let files = allFiles; var did = false
        // Large tables have thousands of cells and findings, so both are looked through once, not once per value.
        var owner: [String: Int] = [:]; for (i, f) in findings.enumerated() where f.isOn { for v in [f.value] + f.occurrences.compactMap({ o in if case .text(let u, let r) = o.place { (files[o.file].units[u].text as NSString).substring(with: r) } else { nil } }) where owner[v] == nil { owner[v] = i } }
        var places: [Int: [String: [Int]]] = [:]
        func units(_ n: Int, with v: String) -> [Int] {
            if let p = places[n] { return p[v] ?? [] }
            let list = Array(Set(left.filter { $0.node == n }.map(\.value))), needles = Needles(list.map { Array($0.utf8) }); var p: [String: [Int]] = [:]
            for (u, unit) in files[n].units.enumerated() { for i in needles.found(in: Array(unit.text.utf8)) { p[list[i], default: []].append(u) } }
            places[n] = p; return p[v] ?? []
        }
        for l in left { guard let n = l.node, n < nodes.count else { continue }
            if !l.regions.isEmpty { repairs[n, default: []] += l.regions.map { Region(page: $0.page, quad: $0.quad.grown(0.15)) }; did = true; continue }
            let before = did; did = false
            if let f = owner[l.value] {
                let known = Set(findings[f].occurrences.filter { $0.file == n }.map(\.place))
                for u in units(n, with: l.value) { for r in Self.ranges(l.value, files[n].units[u].text) where !known.contains(.text(unit: u, range: r)) { findings[f].occurrences.append(Occurrence(file: n, place: .text(unit: u, range: r), rank: 40)); did = true } }
            }
            // Outside of every text the app understands: overwritten where it stands.
            if !did, l.value.count >= 3, files[n] is SplicedFile || files[n] is BinaryFile { did = rawRepairs[n, default: []].insert(l.value).inserted }
            did = did || before
        }
        return did
    }
    private func put(_ n: Node, _ o: FileOutput?, _ u: URL) throws { if let o { try o.write(to: u) } else if let d = n.original { try d.write(to: u) } else { try Data(contentsOf: n.url!, options: .mappedIfSafe).write(to: u) } }
    static func free(_ u: URL) -> URL { var out = u, n = 2; let ext = u.pathExtension, base = u.deletingPathExtension().lastPathComponent; while FileManager.default.fileExists(atPath: out.path) { out = u.deletingLastPathComponent().appendingPathComponent(ext.isEmpty || u.hasDirectoryPath ? "\(u.lastPathComponent) \(n)" : "\(base) \(n).\(ext)", isDirectory: u.hasDirectoryPath); n += 1 }; return out }

    /// The finished file for the preview on screen.
    public func preview(node root: Int) async throws -> FileOutput? { let all = edits(); return try await outputs(all) { _ in }[root] ?? nodes[root].original.map { FileOutput($0) } }

    // MARK: Checking

    /// Opens the copies like new files and looks for every value that should be gone, also in the raw bytes.
    private func check(_ urls: [URL], progress: @escaping @Sendable (Double) -> Void) async throws -> [Leftover] {
        let files = allFiles; var values: [String: Set<String>] = [:], kept: Set<String> = []
        for f in findings { for o in f.occurrences { guard case .text(let u, let r) = o.place else { continue }; if o.file == nodes.count, !options.renamesFiles { continue }
            let v = (files[o.file].units[u].text as NSString).substring(with: r)
            if f.isOn { if v.count >= 3, !files[o.file].units[u].isNumber || v.count >= 5 { values[v, default: []].insert(f.value) } } else { kept.insert(v) } } }
        // Each part of a full name counts too: "Tobias" alone must not stay behind.
        // "Some Person" and "Outlook Express" have no first name: their words are words.
        for f in findings where f.isOn && f.category == .person { let parts = Detector.nameParts(f.value), isSure = parts.count < 4 && parts.contains(where: Names.isGiven)
            if parts.count > 1 { for p in parts where p.count >= 4 && !Names.ambiguous.contains(p.lowercased()) && (isSure || Names.isGiven(p) || !Names.isEveryday(p)) { values[p, default: []].insert(f.value) } } }
        for k in kept { values[k] = nil }
        // What was hidden only where it stood may be an everyday word elsewhere.
        let kinds = Dictionary(findings.map { ($0.value, $0.category) }) { a, _ in a }
        for (v, owners) in values where owners.allSatisfy({ o in kinds[o].map { !Doubts.isLinkable(v, $0) } ?? false }) { values[v] = nil }
        // Everyday words and lower-case words are hidden where they are a name, not wherever they appear. A key's first line stays on purpose.
        let quiet: [Category] = [.person, .organization, .place], byID = Dictionary(findings.filter { quiet.contains($0.category) }.map { ($0.value, true) }) { a, _ in a }
        for (v, owners) in values where owners.allSatisfy({ byID[$0] == true }) && !v.contains(" ") && (v.first?.isUppercase != true || Names.notNames.contains(v.lowercased()) || v.count < 4 && v != v.uppercased()) { values[v] = nil }
        for v in values.keys where v.hasPrefix("-----") && v.hasSuffix("-----") { values[v] = nil }
        guard !values.isEmpty else { return [] }
        let copy = Job(check: urls, readings); try await copy.read { p, _ in progress(p * 0.8) }
        let same = copy.nodes.count == nodes.count
        // What couldn't be opened was never copied, so in the copy everything has to open, and no worse than before.
        guard copy.unread <= unread, copy.skipped.isEmpty, same ? !zip(copy.nodes, nodes).contains(where: { $0.file.coverage < $1.file.coverage }) : !copy.nodes.contains(where: { $0.file.coverage == .none }) || nodes.contains(where: { $0.file.coverage == .none }) else { throw AnonymizerError.unreadable(copy.skipped.first?.name ?? urls.first?.lastPathComponent ?? "") }
        var left: [Leftover] = []; let wanted = values.keys.sorted { $0.count > $1.count }
        let words = Needles(wanted.map { Array($0.utf8) }), long = wanted.filter { $0.count >= 5 }, narrow = Needles(long.map { Array($0.utf8) }), wide = Needles(long.map { [UInt8]($0.data(using: .utf16LittleEndian) ?? Data()) })
        // Values inside something the user keeps are there on purpose.
        let keptTexts = kept.filter { $0.count >= 4 && (!words.found(in: Array($0.utf8)).isEmpty || $0.contains("%") && !words.found(in: Array(Detector.decoded($0).utf8)).isEmpty) }
        for n in copy.nodes {
            try Task.checkCancellation()
            let skip: Set<TextUnit.Role> = [.technical]; var text = n.file.units.filter { !skip.contains($0.role) }.map(\.text).joined(separator: "\n") + "\n" + n.file.metadata.map(\.value).joined(separator: "\n") + "\n" + n.name
            for k in keptTexts where text.contains(k) { text = text.replacingOccurrences(of: k, with: " ") }
            if text.contains("%") { text = Detector.decoded(text) }
            for v in words.found(in: Array(text.utf8)).sorted().map({ wanted[$0] }) { let count = Self.ranges(v, text).count; guard count > 0 else { continue }
                let isPicture = n.file is ImageFile || n.file is PDFFile
                left.append(Leftover(value: v, file: n.name, node: same ? n.id : nil, regions: isPicture ? n.file.units.enumerated().flatMap { u, unit in Self.ranges(v, unit.text).flatMap { n.file.regions(unit: u, range: $0) } } : [], count: count))
            }
            guard let raw = n.original else { continue }
            let bytes = [UInt8](raw)
            for v in narrow.found(in: bytes, whole: { $0 < 7 }).union(wide.found(in: bytes, step: 2, whole: { $0 < 14 })).sorted().map({ long[$0] }) where !keptTexts.contains(where: { $0.contains(v) }) && !left.contains(where: { $0.value == v && $0.file == n.name }) { left.append(Leftover(value: v, file: n.name, node: same ? n.id : nil, regions: [])) }
        }
        progress(1); let madeUp = Dictionary(uniqueKeysWithValues: Set(left.map { $0.node ?? -1 }).map { ($0, self.madeUp(in: $0, left)) }); return left.filter { !madeUp[$0.node ?? -1, default: []].contains($0.value) }
    }
    /// Values that are only there because they are somebody else's replacement: the 3rd moved by 40 days can be the 12th of the list. Every place of the original is replaced, and the copy has no more of them than were put in.
    private func madeUp(in node: Int, _ left: [Leftover]) -> Set<String> {
        guard node >= 0, node < nodes.count else { return [] }; let mine = left.filter { $0.node == node && $0.count > 0 && $0.regions.isEmpty }, needles = Needles(mine.map { Array($0.value.utf8) }), all = edits()[node].texts
        var put = [Int](repeating: 0, count: mine.count), isOpen = [Bool](repeating: false, count: mine.count)
        for list in all.values { for e in list { for i in needles.found(in: Array(e.replacement.utf8)) { put[i] += Self.ranges(mine[i].value, e.replacement).count } } }
        for (u, unit) in allFiles[node].units.enumerated() { for i in needles.found(in: Array(unit.text.utf8)) where put[i] > 0 && !isOpen[i] { isOpen[i] = Self.ranges(mine[i].value, unit.text).contains { r in !(all[u] ?? []).contains { NSIntersectionRange($0.range, r).length > 0 } } } }
        return Set(mine.indices.filter { put[$0] > 0 && !isOpen[$0] && mine[$0].count <= put[$0] }.map { mine[$0].value })
    }
    private static func ranges(_ v: String, _ text: String) -> [NSRange] { (try? NSRegularExpression(pattern: "(?<![\\p{L}\\d])\(NSRegularExpression.escapedPattern(for: v))(?![\\p{L}\\d])"))?.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range) ?? [] }
}

/// Looks for thousands of values in one pass over the bytes.
struct Needles {
    private let list: [[UInt8]]; private let starts: [UInt32: Alike<UInt8>]; private var seen = [Bool](repeating: false, count: 65536)
    init(_ list: [[UInt8]]) {
        self.list = list; var starts: [UInt32: [Int]] = [:]
        for (i, n) in list.enumerated() where n.count >= 3 { starts[UInt32(n[0]) | UInt32(n[1]) << 8 | UInt32(n[2]) << 16, default: []].append(i); seen[Int(n[0]) | Int(n[1]) << 8] = true }
        self.starts = starts.mapValues { Alike($0) { list[$0] } }
    }
    /// - Parameter whole: for which lengths (in bytes) the value has to stand alone; "Bauer" isn't in "Bauernhof".
    func found(in b: [UInt8], step: Int = 1, whole: (Int) -> Bool = { _ in false }) -> Set<Int> {
        var out: Set<Int> = []; guard b.count > 2, !starts.isEmpty else { return out }
        b.withUnsafeBufferPointer { b in seen.withUnsafeBufferPointer { seen in
            for p in 0..<(b.count - 2) where seen[Int(b[p]) | Int(b[p + 1]) << 8] {
                guard let hits = starts[UInt32(b[p]) | UInt32(b[p + 1]) << 8 | UInt32(b[p + 2]) << 16] else { continue }
                for i in hits.candidates(b, p) where !out.contains(i) { let n = list[i]; if p + n.count <= b.count, n.withUnsafeBufferPointer({ memcmp($0.baseAddress!, b.baseAddress! + p, n.count) == 0 }) {
                    func letter(_ q: Int) -> Bool { q >= 0 && q < b.count && (b[q] >= 0xC0 || (b[q] | 0x20) >= 0x61 && (b[q] | 0x20) <= 0x7A) && (step == 1 || q + 1 < b.count && b[q + 1] == 0) }
                    func digit(_ q: Int) -> Bool { q >= 0 && q < b.count && b[q] >= 0x30 && b[q] <= 0x39 && (step == 1 || q + 1 < b.count && b[q + 1] == 0) }
                    if whole(n.count), letter(p - step) || letter(p + n.count) { continue }
                    if n[0] >= 0x30, n[0] <= 0x39, digit(p - step) { continue }; if n[n.count - step] >= 0x30, n[n.count - step] <= 0x39, digit(p + n.count) { continue }
                    out.insert(i)
                } }
            }
        } }
        return out
    }
}
