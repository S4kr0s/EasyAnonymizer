import Foundation

/// Finds everything in the text of a set of files and groups it into findings.
final class Detector: @unchecked Sendable {
    let files: [OpenFile]
    let options: Options
    let plan: Plan
    /// Spans by file and unit.
    private(set) var spans: [[Int: [Span]]]
    private let lock = NSLock()
    private let cache: ModelCache
    /// Set when a very long text was only partly read by the language model.
    private(set) var modelReadShare = 1.0
    /// How many pieces the model couldn't read.
    private(set) var modelMissed = 0

    init(files: [OpenFile], options: Options, plan: Plan, cache: ModelCache = ModelCache()) {
        self.files = files; self.options = options; self.plan = plan; self.cache = cache; spans = Array(repeating: [:], count: files.count)
        // A text next to program code belongs to the program.
        // An e-book or a saved web page has a style sheet, and a folder of letters may hold one script: those are no programs.
        let sources = files.filter { $0.isSource && !$0.isStyle }.count, hasSource = sources > 0 && (sources * 10 >= files.filter { !$0.units.isEmpty }.count || files.contains { $0.isProgram && !$0.isSource && !($0 is KeyValueFile) })
        let declared = files.reduce(into: Set<String>()) { all, f in if f.isSource { all.formUnion(Doubts.declared(in: f.units)) } }
        places = files.map { f in Doubts.Place(isProgram: f.isProgram || hasSource && (f is PlainTextFile || f is JSONFile || f is MarkupFile), isSource: f.isSource, isFilm: f is MediaFile, isLock: f.isLock, declared: declared) }
    }
    private let places: [Doubts.Place]
    /// Groups of fields ("users[].", a table) that hold something only people or only things have.
    private lazy var groups: [(people: Set<String>, things: Set<String>)] = files.map { f in
        var people: Set<String> = [], things: Set<String> = [], seen: Set<String> = []
        for u in f.units { if let k = u.key, seen.insert(k).inserted { if FieldNames.isAboutPeople(k) { people.insert(Self.parent(k)) } else if FieldNames.isAboutThings(k) { things.insert(Self.parent(k)) } } }
        return (people, things)
    }
    private static func parent(_ k: String) -> String { k.lastIndex(of: ".").map { String(k[..<$0]) } ?? "" }

    private func add(_ all: [Span], file: Int, unit: Int) {
        let u = files[file].units[unit], new: [Span] = all.isEmpty ? [] : { let ns = u.text as NSString; return all.filter { !Doubts.isHarmless($0, in: ns, unit: u, place: places[file]) } }()
        guard !new.isEmpty else { return }
        lock.lock(); spans[file][unit, default: []] += new; lock.unlock()
    }

    // MARK: Flows: units read together

    struct Flow { var file: Int; var text: String; var parts: [(unit: Int, start: Int, length: Int)] }

    private func flows(limit: Int) -> [Flow] {
        var out: [Flow] = []
        for (f, file) in files.enumerated() {
            var open: [Int: Flow] = [:], order: [Int] = []
            func close(_ id: Int) { if let flow = open.removeValue(forKey: id) { out.append(flow); order.removeAll { $0 == id } } }
            for (i, u) in file.units.enumerated() where u.role == .prose {
                let n = u.text.utf16.count
                if u.flow < 0 { out.append(Flow(file: f, text: u.text, parts: [(i, 0, n)])); continue }
                if var flow = open[u.flow] {
                    let at = flow.text.utf16.count
                    // Break long texts at an empty line, or anywhere once they get too long.
                    if at + n > limit * 2 || (at > limit && n == 0) { close(u.flow); open[u.flow] = Flow(file: f, text: u.text, parts: [(i, 0, n)]); order.append(u.flow); continue }
                    flow.text += "\n" + u.text; flow.parts.append((i, at + 1, n)); open[u.flow] = flow
                } else { open[u.flow] = Flow(file: f, text: u.text, parts: [(i, 0, n)]); order.append(u.flow) }
            }
            for id in order { close(id) }
        }
        return out
    }

    /// Puts a span of a flow back onto its units; one that crosses a line break becomes several.
    private func add(_ new: [Span], flow: Flow) {
        for s in new {
            let end = s.range.location + s.range.length
            for p in flow.parts where p.start < end && p.start + p.length > s.range.location {
                let a = max(s.range.location, p.start), b = min(end, p.start + p.length); guard b > a else { continue }
                var part = s; part.range = NSRange(location: a - p.start, length: b - a); add([part], file: flow.file, unit: p.unit)
            }
        }
    }

    // MARK: Steps

    func run(progress: @escaping @Sendable (Double) -> Void) async {
        let modelOn = options.usesLanguageModel && LocalModel.isReady
        await rules(); progress(modelOn ? 0.2 : 0.7)
        if modelOn {
            await columnsWithModel(); if Task.isCancelled { return }
            progress(0.3)
            await proseWithModel { progress(0.3 + 0.6 * $0) }
        }
        columnsByMajority(); link(); progress(1)
    }

    /// {"name": "Ziva Quenfell", "age": 41} is a person; alone, the value has to look like one.
    private func vetted(_ spans: [Span], _ u: TextUnit, _ group: (people: Set<String>, things: Set<String>), isProgram: Bool) -> [Span] {
        guard let k = u.key, FieldNames.isVague(k) || isProgram && FieldNames.isVagueInProgram(k), spans.contains(where: { $0.source == .field && $0.category == .person }), !group.people.contains(Self.parent(k)) else { return spans }
        if k.lowercased().replacingOccurrences(of: "_", with: "").hasSuffix("displayname"), !Names.couldBePerson(u.text) { return spans.filter { !($0.source == .field && $0.category == .person) } }
        // A single unknown word in a list of names is more likely a surname than a product, unless a price stands next to it.
        let isStrict = isProgram || u.text.contains(" ") || u.text.range(of: "\\d\\.\\d|^\\w{1,2}\\d$", options: .regularExpression) != nil || Doubts.isCamelCase(u.text) || group.things.contains(Self.parent(k)); guard isStrict, !Names.couldBePerson(u.text, strict: isProgram) else { return spans }
        return spans.filter { !($0.source == .field && $0.category == .person) }
    }

    private func rules() async {
        let groups = groups
        await withTaskGroup(of: Void.self) { group in
            for (f, file) in files.enumerated() {
                for start in stride(from: 0, to: file.units.count, by: 2000) {
                    group.addTask { for i in start..<min(start + 2000, file.units.count) { self.add(self.vetted(self.rules(for: file.units[i]), file.units[i], groups[f], isProgram: file.isProgram), file: f, unit: i) } }
                }
            }
            for flow in flows(limit: 20000) {
                group.addTask {
                    self.add(Self.inPieces(flow.text) { text in
                        Patterns.find(in: text, role: .prose) + Names.find(in: text, role: .prose) + Names.detected(in: text) + Self.labelled(text) + Self.encodedFinds(text) + Self.assigned(text)
                            + Names.tagged(in: text).filter { s in !LocalModel.isReady || !self.options.usesLanguageModel || !s.isUnsure }
                    }.filter { s in s.category != .device || self.partNames.isEmpty || !self.partNames.contains((flow.text as NSString).substring(with: s.range).uppercased()) }, flow: flow)
                }
            }
        }
    }

    /// Long texts in parts: padding ("00000…", rows of spaces) and data blocks without a gap hold nothing private, but search patterns choke on them.
    static func inPieces(_ text: String, _ work: (String) -> [Span]) -> [Span] {
        let ns = text as NSString, n = ns.length; guard n > 300 else { return work(text) }
        var c = [unichar](repeating: 0, count: n); ns.getCharacters(&c); var cuts: [NSRange] = [], start = 0, i = 0, token = 0, isCut = false
        while i < n {
            var e = i + 1; while e < n, c[e] == c[i] { e += 1 }
            if e - i >= 24 { if i > start { cuts.append(NSRange(location: start, length: i - start)) }; start = e; token = 0; isCut = true; i = e; continue }
            token = c[i] <= 0x20 ? 0 : token + e - i
            if token > 500, c[i] & 0xFC00 != 0xDC00 { cuts.append(NSRange(location: start, length: i - start)); start = i; token = 0; isCut = true }
            i = e
        }
        guard isCut else { return work(text) }; if n > start { cuts.append(NSRange(location: start, length: n - start)) }
        return cuts.filter { $0.length > 2 }.flatMap { r in work(ns.substring(with: r)).map { s in
            var s = s; s.range.location += r.location
            // A long key goes on where the part ended.
            if s.category == .secret, NSMaxRange(s.range) == NSMaxRange(r) { var e = NSMaxRange(r); while e < n, c[e] > 0x20, ![0x22, 0x27, 0x3C, 0x3E, 0x2C, 0x3B, 0x29, 0x7D].contains(c[e]) { e += 1 }; s.range.length = e - s.range.location }
            return s
        } }
    }
    // MARK: Web addresses: "Rechnung%20J%C3%B6rg%20Falk.pdf"

    private static let encodedRun = try! NSRegularExpression(pattern: "(?:%[0-9A-Fa-f]{2})+")
    /// Reads "%20" and the like. `map` says where every character stood; one more entry marks the end.
    private static func decode(_ s: String) -> (text: String, map: [Int])? {
        guard s.contains("%") else { return nil }; let ns = s as NSString, runs = encodedRun.matches(in: s, range: NSRange(location: 0, length: ns.length)); guard !runs.isEmpty else { return nil }
        var out: [UInt16] = [], map: [Int] = [], at = 0, changed = false
        func copy(to end: Int) { for i in at..<max(at, end) { out.append(ns.character(at: i)); map.append(i) }; at = max(at, end) }
        for r in runs.map(\.range) {
            let hex = Array(ns.substring(with: r).utf8), bytes = stride(from: 0, to: hex.count, by: 3).map { UInt8(String(decoding: hex[($0 + 1)..<($0 + 3)], as: UTF8.self), radix: 16)! }
            guard let plain = String(validating: bytes, as: UTF8.self), !bytes.contains(where: { $0 < 32 }) else { continue }
            copy(to: r.location); var p = r.location
            for u in plain.unicodeScalars { for c in String(u).utf16 { out.append(c); map.append(p) }; p += String(u).utf8.count * 3 }
            at = NSMaxRange(r); changed = true
        }
        guard changed else { return nil }; copy(to: ns.length); map.append(ns.length); return (String(decoding: out, as: UTF16.self), map)
    }
    static func decoded(_ s: String) -> String { decode(s)?.text ?? s }
    private static func encodedFinds(_ text: String) -> [Span] {
        guard let d = decode(text) else { return [] }
        return (Patterns.find(in: d.text, role: .value).filter { $0.category != .link } + Names.find(in: d.text, role: .value)).compactMap { s in
            let a = d.map[s.range.location], b = d.map[NSMaxRange(s.range)]; guard b - a != s.range.length else { return nil }
            var s = s; s.range = NSRange(location: a, length: b - a); return s
        }
    }

    /// Numbers such as 24A5AB29-E1BA-43E9-8F5B-E6345AFB6C28 in the names of the files.
    var partNames: Set<String> = []
    private static let uniqueID = try! NSRegularExpression(pattern: "[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}")
    /// An address every project has, such as the one of a package registry.
    static func hasNoOwner(_ link: String) -> Bool { Patterns.isPublicLink(link) }
    static func uniqueIDs(_ s: String) -> [String] { uniqueID.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).map { (s as NSString).substring(with: $0.range).uppercased() } }

    private func rules(for u: TextUnit) -> [Span] {
        let found = plainRules(for: u) + (u.role == .technical ? [] : Self.encodedFinds(u.text)); guard !partNames.isEmpty, found.contains(where: { $0.category == .device }) else { return found }
        return found.filter { s in s.category != .device || !partNames.contains((u.text as NSString).substring(with: s.range).uppercased()) }
    }
    /// Names outside of quotes: in a comment over several lines, or <p>Anna Falk</p>.
    private static func names(inCode text: String) -> [Span] {
        let ns = text as NSString; return Names.find(in: text, role: .code).filter { $0.rank >= 59 || $0.rank == 48 || $0.rank == 58 && !$0.isUnsure || [52, 58].contains($0.rank) && Doubts.isText($0.range, ns) }
    }
    private func plainRules(for u: TextUnit) -> [Span] {
        // Fields are judged as a whole, so only long ones without a name are read in parts.
        if u.text.utf16.count > 1500, u.role != .prose, u.role != .technical { return Self.inPieces(u.text) { var p = u; p.text = $0; return self.rules(piece: p) } }
        return rules(piece: u)
    }
    private func rules(piece u: TextUnit) -> [Span] {
        let length = u.text.utf16.count
        switch u.role {
        case .prose:
            // A long value in a sensitive field, such as an address with line breaks.
            if let k = u.key, let c = FieldNames.category(for: k, value: u.text), c != .organization, c != .place, length < 200, !FieldNames.isPlaceholder(u.text, for: c) { return [Span(range: NSRange(location: 0, length: length), category: c, source: .field, rank: 89)] }
            return []
        case .technical: return []
        case .header, .identifier: return Patterns.find(in: u.text, role: .identifier) + (u.role == .identifier && u.text.contains(" ") ? Names.rare(u.text) : [])
        case .fileName:
            // "Lebenslauf_Anna_Falk" reads like "Lebenslauf Anna Falk". In a whole path such as "C:\\Temp\\{24672545-…}\\a.docx" numbers of devices count, too.
            let spaced = String(u.text.map { $0 == "_" || $0 == "-" || $0 == "+" ? " " : $0 })
            return Patterns.find(in: u.text, role: .identifier).filter { ![.device, .link, .network].contains($0.category) || u.text.contains("\\") } + (spaced.utf16.count == length ? Names.find(in: spaced, role: .value).filter { $0.category == .person } + Names.rare(inFileName: spaced) : [])
        case .code: return Patterns.find(in: u.text, role: .code) + Self.names(inCode: u.text) + Names.inCode(u.text) + Names.notesInCode(u.text) + Names.besideMails(u.text) + Self.assigned(u.text)
        case .value: break
        }
        var out = Patterns.find(in: u.text, role: .value)
        // The lines of a notebook.
        if let k = u.key, k == "source" || k.hasSuffix(".source") { return out + Names.inCode(u.text) + Self.assigned(u.text) }
        // {"location": [45.5152, -122.6784]}
        if let k = u.key, let d = FieldNames.decimalsOfPoint(k) {
            if u.text.range(of: "^[-+]?\\d{1,3}\\.\\d{\(d),}$", options: .regularExpression) != nil, abs(Double(u.text) ?? 999) <= 180 { return [Span(range: NSRange(location: 0, length: length), category: .coordinates, source: .field, rank: 89)] }
            // "48.137, 11.576" and [-122.6784, 45.5152]
            if u.text.range(of: "^\\s*[\\[(]?\\s*[-+]?\\d{1,3}(?:\\.\\d+)?\\s*[,;/ ]\\s*[-+]?\\d{1,3}\\.\\d{\(max(d, 2)),}\\s*[\\])]?\\s*$", options: .regularExpression) != nil, Checks.isPoint(u.text), let r = u.text.range(of: "[-+]?\\d.*\\d", options: .regularExpression) { return [Span(range: NSRange(r, in: u.text), category: .coordinates, source: .field, rank: 89)] }
        }
        if u.isNumber, let k = u.key, FieldNames.category(for: k) == nil { out.removeAll { $0.category == .phone || $0.category == .idNumber } }
        // contact: { name: Anna Falk, mail: … }
        if u.text.hasPrefix("{") || u.text.hasPrefix("[") { return out + Names.find(in: u.text, role: .value) + Self.assigned(u.text) }
        if let k = u.key, let c = FieldNames.category(for: k, value: u.text), !FieldNames.isPlaceholder(u.text, for: c) {
            // "source: fonts/5BEF….ttf" is a path, no number of a person.
            if c == .idNumber || c == .device, u.text.contains("/") { return out }
            // "Shop <noreply@shop.de>"
            if c == .email, u.text.contains(" "), out.contains(where: { $0.category == .email }) { return out + Names.find(in: u.text, role: .value) + Names.beforeMail(u.text) }
            // DATABASE_URL=postgres://user:password@host/name: only what is private in it.
            if c == .secret, u.text.contains("://"), out.contains(where: { $0.category == .secret }) { return out }
            var category = c
            // "Wohnort: Husum" is a town, no street.
            if c == .address, !u.text.contains(where: \.isNumber), FieldNames.isTown(k) { category = .place }
            // author = "mwiesner" is an account.
            if c == .person, !FieldNames.isVague(k), !FieldNames.isVagueInProgram(k), u.text.range(of: "^[a-z][a-z0-9._-]{3,}$", options: .regularExpression) != nil, !Names.isGiven(u.text), !Names.isEveryday(u.text) { category = .username }
            if c == .organization, Names.find(in: u.text, role: .value).contains(where: { $0.category == .person && $0.range.length == length }) { category = .person }
            if u.isNumber, [.person, .organization, .place, .email, .username, .link].contains(c), c != .username { return out }
            let quiet = c == .date || c == .money
            var range = Names.trimmed(NSRange(location: 0, length: length), in: u.text as NSString)
            // "Contact: Petra Krenn, Tel. 0228 654321": the number is found on its own.
            if c == .person, let cut = u.text.range(of: "\\s*(?:[,;|·(]\\s*|\\s)(?:tel|phone|fon|mobil|mobile|handy|fax|e-?mail|mail)\\b.*$", options: [.regularExpression, .caseInsensitive]), cut.lowerBound > u.text.startIndex { range = Names.trimmed(NSRange(u.text.startIndex..<cut.lowerBound, in: u.text), in: u.text as NSString) }
            // An IBAN in a field called "account" is still an IBAN.
            if let whole = out.first(where: { $0.range == range && $0.rank > 70 }), !quiet { category = whole.category }
            out.append(Span(range: range, category: category, source: .field, rank: quiet ? 39 : 89))
        } else if u.key.map({ !FieldNames.isKnown($0) }) ?? true {
            out += Names.find(in: u.text, role: .value)
            // {"properties": {"name": "Ziva Quenfell"}}: a place, a thing or a person.
            if out.isEmpty, u.text.contains(" ") { out += Names.rare(u.text) }
        }
        else { out += Names.find(in: u.text, role: .value).filter { $0.rank >= 57 } }
        return out
    }

    private static let assignment = try! NSRegularExpression(pattern: "[\"'`]?(?<![\\w$.-])([A-Za-z_][\\w-]{2,40})[\"'`]?\\]?\\s{0,20}(?::\\s?(?:str|String|string|int|Int|number|text|varchar)\\s?=|:=|=>|=(?!=)|:)\\s{0,20}(?:[a-zA-Z]{0,2}\"((?:[^\"\\\\\\n]|\\\\.){2,200})\"|[a-zA-Z]{0,2}'((?:[^'\\\\\\n]|\\\\.){2,200})'|`([^`\\n]{2,200})`|(\\+?\\d{4,20})(?![\\w.]))")
    /// {"last_name": "Falk"} and phone = 4155550123 in program code: the name in front says what it is.
    static func assigned(_ text: String) -> [Span] {
        let ns = text as NSString; guard ns.length < 5000 else { return [] }; var out: [Span] = []
        assignment.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m, let g = (2...5).first(where: { m.range(at: $0).location != NSNotFound }) else { return }
            let key = ns.substring(with: m.range(at: 1)), r = m.range(at: g), v = ns.substring(with: r)
            // "name" alone can be anything in a program.
            guard !["cookie", "set-cookie", "name", "names", "title", "label", "address", "key", "token_type", "id"].contains(key.lowercased()), let c = FieldNames.category(for: key, value: v), ![.date, .money, .link, .network, .device].contains(c), !FieldNames.isPlaceholder(v, for: c), !Doubts.isTemplate(v), !FieldNames.isVague(key) || Names.couldBePerson(v) else { return }
            if g == 5, [.person, .organization, .place, .email, .username].contains(c) { return }
            if [.person, .organization, .place, .address].contains(c), v.first?.isUppercase != true && !(c == .address && v.contains(where: \.isNumber)) || !Names.isPlausible(v) || v.split(separator: " ").count > 6 { return }
            // password = "Passwort eingeben" is a text on the screen.
            if c == .secret, v.contains(" ") || key.lowercased().hasSuffix("label") || !v.contains(where: { $0.isNumber || $0.isPunctuation || $0.isSymbol }) && v.count < 12 { return }
            if c == .username, v.contains(" ") { return }
            out.append(Span(range: r, category: c, source: .field, rank: 79))
        }
        return out
    }

    private static let labelLine = try! NSRegularExpression(pattern: "(?m)(?:^|\\t|\\s{2,}+|[|•])[ \\t]*+[•*–-]?[ \\t]*+((?:\\p{L}|\\d)[\\p{L}\\d .’'/()-]{1,40}?)[ \\t]*:[ \\t]*([^\\t\\n|]{1,120}?)(?=\\s{2,}|\\t|\\n|\\||$)")
    /// "Mieter: Jonas Falk" and other lines of a form.
    static func labelled(_ text: String) -> [Span] {
        let ns = text as NSString; var out: [Span] = []
        labelLine.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }; let label = ns.substring(with: m.range(at: 1)), value = ns.substring(with: m.range(at: 2))
            guard label.split(separator: " ").count <= 4, let c = FieldNames.category(for: label, value: value), !FieldNames.isPlaceholder(value, for: c) else { return }
            if [.person, .organization, .place, .username].contains(c), value.split(separator: " ").count > 6 || value.first?.isLowercase == true && c != .username { return }
            if c == .person, !Names.isPlausible(value) { return }
            let quiet = c == .date || c == .money; var range = Names.trimmed(m.range(at: 2), in: ns)
            // "Ofc. T. Delacroix #4471" and "Marisol Quintanilla (F, 34), …"
            if c == .person {
                if let cut = value.range(of: "\\s*(?:#\\s?\\d|\\(|,\\s*\\D{0,12}\\d).*$", options: .regularExpression), cut.lowerBound > value.startIndex, value[..<cut.lowerBound].contains(where: \.isLetter) { range = NSRange(location: m.range(at: 2).location, length: (String(value[..<cut.lowerBound]) as NSString).length) }
            }
            // "Unterschrift: Anna Falk geheim: …" ends where the name ends. What follows is read as a line of its own.
            if c == .person, let stop = value.range(of: "\\s+(?!(?:von|van|de|der|den|zu|di|del|la|el|al|und|and)\\b)\\p{Ll}.*$", options: .regularExpression) {
                let cut = (String(value[..<stop.lowerBound]) as NSString).length; range = Names.trimmed(NSRange(location: range.location, length: min(range.length, cut)), in: ns)
                let rest = m.range(at: 2).location + cut; for var s in labelled(ns.substring(with: NSRange(location: rest, length: NSMaxRange(m.range(at: 2)) - rest))) { s.range.location += rest; out.append(s) }
            }
            out.append(Span(range: c == .person ? Names.strippedStart(range, in: ns) : range, category: c, source: .field, rank: quiet ? 39 : 80))
        }
        return out
    }

    // MARK: Columns

    private func columnValues() -> [(file: Int, column: Int, key: String?, units: [Int])] {
        var out: [(Int, Int, String?, [Int])] = []
        for (f, file) in files.enumerated() {
            var groups: [Int: [Int]] = [:]
            for (i, u) in file.units.enumerated() where u.role == .value { if let c = u.column { groups[c, default: []].append(i) } }
            for (c, units) in groups.sorted(by: { $0.key < $1.key }) { out.append((f, c, file.units[units[0]].key, units)) }
        }
        return out
    }

    /// If most cells of a column are names, the rest are too, even rare ones no list knows.
    private func columnsByMajority() {
        // An "ID" in a table of people is somebody's number, unless it only counts the rows.
        let columns = columnValues(); func name(_ k: String?) -> String? { k.map { $0.split(separator: ".").last.map(String.init) ?? $0 } }
        let people = Set(columns.filter { c in name(c.key).map { k in !FieldNames.isAmbiguous(k) && [.person, .email].contains(FieldNames.category(for: k)) } ?? false }.map(\.file))
        func countsRows(_ units: [Int], _ file: Int) -> Bool { let n = units.prefix(1000).map { Int(files[file].units[$0].text) }; guard n.count > 2, let first = n[0], first == 0 || first == 1 else { return false }; return n.indices.allSatisfy { n[$0] == first + $0 } }
        for c in columns where people.contains(c.file) && name(c.key)?.lowercased() == "id" && !countsRows(c.units, c.file) { for i in c.units {
            let t = files[c.file].units[i].text; guard t.count >= 3, t.count <= 64, !FieldNames.isPlaceholder(t, for: .idNumber), t.contains(where: \.isNumber), t.contains(where: \.isLetter) || t.count >= 5 else { continue }
            add([Span(range: NSRange(location: 0, length: t.utf16.count), category: .idNumber, source: .field, rank: 60)], file: c.file, unit: i)
        } }
        for (f, _, _, units) in columnValues() where units.count >= 3 {
            var votes: [Category: Int] = [:]
            for i in units {
                let n = files[f].units[i].text.utf16.count
                for c in Set((spans[f][i] ?? []).filter { $0.range.length * 10 >= n * 9 }.map(\.category)) { votes[c, default: 0] += 1 }
            }
            guard let (c, n) = votes.max(by: { $0.value < $1.value }), n * 10 >= units.count * 6, c != .date, c != .money else { continue }
            for i in units where !(spans[f][i] ?? []).contains(where: { $0.category == c }) {
                let t = files[f].units[i].text; guard !FieldNames.isPlaceholder(t, for: c), !(files[f].units[i].isNumber && c == .person) else { continue }
                add([Span(range: Names.trimmed(NSRange(location: 0, length: t.utf16.count), in: t as NSString), category: c, source: .field, rank: 60)], file: f, unit: i)
            }
        }
    }

    private func columnsWithModel() async {
        var ask: [(file: Int, units: [Int], name: String, samples: [String])] = []
        for (f, _, key, units) in columnValues() {
            guard !(key.map { FieldNames.isKnown($0.split(separator: ".").last.map(String.init) ?? $0) } ?? false), files[f] is DelimitedFile || files[f] is JSONFile || files[f] is SpreadsheetColumns || key != nil else { continue }
            let texts = Array(Set(units.prefix(200).map { files[f].units[$0].text })).filter { t in t.contains(where: \.isLetter) && t.count > 1 && t.count < 80 && !t.hasPrefix("http") && !t.hasPrefix("#") }.sorted()
            guard !texts.isEmpty, units.filter({ spans[f][$0] != nil }).count * 2 < units.count else { continue }
            // Codes, enum values and markup never hold names.
            guard texts.contains(where: { $0.contains(where: \.isUppercase) && !$0.contains("_") && !$0.contains("/") }) else { continue }
            ask.append((f, units, key ?? L("column", "Spalte"), texts))
            if ask.count >= 48 { break }
        }
        guard !ask.isEmpty, let answers = await cache.fields(ask.map { ($0.name, $0.samples) }) else { return }; if !answers.isWhole { modelMissed += 1 }
        for (i, c) in answers.found {
            for u in ask[i].units {
                let unit = files[ask[i].file].units[u]; guard !unit.isNumber, !FieldNames.isPlaceholder(unit.text, for: c) else { continue }
                add([Span(range: Names.trimmed(NSRange(location: 0, length: unit.text.utf16.count), in: unit.text as NSString), category: c, source: .model, rank: 54)], file: ask[i].file, unit: u)
            }
        }
    }

    // MARK: Language model on sentences

    static let chunk = 2200, maxBatches = 90
    private func proseWithModel(progress: @escaping @Sendable (Double) -> Void) async {
        let all = flows(limit: Self.chunk).filter { f in f.text.filter(\.isLetter).count >= 12 }
        // Short single texts (cells, comments) travel together.
        var batches: [[Flow]] = [], size = 0
        for f in all { let n = f.text.count; if batches.isEmpty || size + n > Self.chunk { batches.append([f]); size = n } else { batches[batches.count - 1].append(f); size += n } }
        let wishes = plan.wishes
        // Hundreds of pages would take many minutes; the rules have read everything already.
        if batches.count > Self.maxBatches { modelReadShare = Double(Self.maxBatches) / Double(batches.count); batches = Array(batches.prefix(Self.maxBatches)) }
        for (n, batch) in batches.enumerated() {
            if Task.isCancelled { return }
            let text = batch.map(\.text).joined(separator: "\n\n")
            if let hits = await cache.hits(text) {
                if !hits.isWhole { modelMissed += 1 }
                for h in hits.found { for flow in batch { add(Self.locate(h.text, category: h.category, in: flow.text), flow: flow) } }
            }
            for w in wishes {
                let answer = await cache.passages(w, text); if answer?.isWhole == false { modelMissed += 1 }
                for passage in answer?.found ?? [] where passage.count > 1 {
                    for flow in batch { add(Self.ranges(of: passage, in: flow.text).map { Span(range: $0, category: .custom, source: .model, rank: 87) }, flow: flow) }
                }
            }
            progress(Double(n + 1) / Double(batches.count))
        }
    }

    /// The model copies text almost exactly; this finds the real position and throws out what can't be right.
    static func locate(_ raw: String, category: Category, in text: String) -> [Span] {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”„,;:.")))
        if category == .person {
            // "per Vollmacht an Nguyen": a name starts with a capital letter or "von".
            var w = s.components(separatedBy: " "); while w.count > 1, let f = w.first, f.first?.isLowercase == true, !["von", "van", "de", "der", "den", "di", "del", "della", "da", "dos", "al", "el", "bin", "ibn", "ter", "ten", "zu", "zum"].contains(f) { w.removeFirst() }; s = w.joined(separator: " ")
            // "Plath, per Vollmacht an Nguyen"
            if let r = s.range(of: ", \\p{Ll}", options: .regularExpression) { s = String(s[..<r.lowerBound]) }
            for t in ["Familie ", "Fam. ", "Hr. ", "Fr. ", "i. A. ", "i.A. ", "i. V. ", "i.V. ", "Dipl.-Ing. ", "Dipl.-Kfm. ", "Frau ", "Herrn ", "Herr ", "Mrs. ", "Mr. ", "Ms. ", "Mrs ", "Mr ", "Ms ", "Prof. ", "Dr. ", "Dr ", "med. ", "Sir "] { while s.hasPrefix(t) { s = String(s.dropFirst(t.count)) } }
            if let comma = s.firstIndex(of: ","), s[comma...].contains(where: \.isNumber) { s = String(s[..<comma]) }
            guard Names.isPlausible(s), s.contains(where: \.isUppercase), !s.contains(where: \.isNumber), !s.contains("@"), s.count > 1, s.count < 60 else { return [] }
        }
        // 'Gaststätte "Zum Anker': the closing quote belongs to it.
        if s.filter({ $0 == "\"" }).count % 2 == 1, text.contains(s + "\"") { s += "\"" }
        if category == .address, let r = s.range(of: ", bei ") { s = String(s[..<r.lowerBound]) }
        if [.idNumber, .phone, .birthDate].contains(category), s.range(of: "^\\d{1,2}\\.\\s?\\d{1,2}\\.?$", options: .regularExpression) != nil { return [] }
        // "BSNR 012345678": the label isn't part of the number. "HRB 4711" and "KI AB 123" are.
        if [.idNumber, .bank, .phone].contains(category) {
            var w = s.components(separatedBy: " "); while w.count > 1, let f = w.first, !f.contains(where: \.isNumber), f.count > 3 || f.contains(where: \.isLowercase) || f.hasSuffix(":") { w.removeFirst() }; s = w.joined(separator: " ")
        }
        if category == .organization || category == .place { guard Names.isPlausible(s), s.contains(where: \.isUppercase), s.count > 1, s.count < 90 else { return [] } }
        if [.idNumber, .phone, .birthDate].contains(category) { guard s.filter(\.isNumber).count >= 3, s.count < 50 else { return [] } }
        // The date of a letter is no birth date. A recent one only counts with a word such as "born" (there are rules for that).
        if category == .birthDate, let y = s.range(of: "(?:19|20)\\d{2}", options: .regularExpression).flatMap({ Int(s[$0]) }), y > Calendar.current.component(.year, from: Date()) - 4 { return [] }
        if category == .idNumber, Patterns.looksLikeDate(s) || Double(s.replacingOccurrences(of: ",", with: ".")) != nil && s.count < 5 { return [] }
        if category == .email { guard s.contains("@") else { return [] } }
        if category == .address { guard s.count > 5, s.contains(where: \.isLetter) else { return [] } }
        if category == .username { guard s.count > 2, !s.contains(" ") else { return [] } }
        let rank: Int = switch category { case .person: 57; case .address: 65; case .organization: 50; case .place: 44; default: 55 }
        return ranges(of: s, in: text).map { Span(range: $0, category: category, source: .model, rank: rank) }
    }

    static func ranges(of needle: String, in text: String) -> [NSRange] {
        let words = needle.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !words.isEmpty, let re = try? NSRegularExpression(pattern: "(?<![\\p{L}\\d])\(words.joined(separator: "\\s+"))(?![\\p{L}\\d])") else { return [] }
        return re.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    // MARK: Linking: what was found once is found everywhere

    private struct Entry { var phrase: [UInt16]; var category: Category; var owner: String; var needsCapital: Bool; var rank: Int }

    static let mailHosts: Set<String> = ["gmail.com", "googlemail.com", "gmx.de", "gmx.net", "gmx.at", "gmx.ch", "web.de", "t-online.de", "outlook.com", "outlook.de", "hotmail.com", "hotmail.de", "live.com", "live.de", "msn.com", "yahoo.com", "yahoo.de", "icloud.com", "me.com", "mac.com", "aol.com", "aol.de", "freenet.de", "posteo.de", "mailbox.org", "proton.me", "protonmail.com", "arcor.de", "orange.fr", "free.fr", "libero.it", "mail.ru", "yandex.ru", "zoho.com", "fastmail.com", "bluewin.ch", "vodafone.de", "1und1.de"]
    static let legalForm = try! NSRegularExpression(pattern: "\\s+(?:gGmbH|GmbH(?:\\s?&\\s?Co\\.?\\s?KG)?|AG|SE|KG|KGaA|OHG|GbR|e\\.\\s?V\\.?|eG|e\\.\\s?K\\.?|UG(?:\\s\\(haftungsbeschränkt\\))?|mbH|Inc\\.?|LLC|Ltd\\.?|Limited|PLC|LLP|Corp\\.?|Corporation|S\\.?A\\.?(?:S|R\\.?L)?\\.?|S\\.?L\\.?|S\\.?p\\.?A\\.?|S\\.?r\\.?l\\.?|B\\.?V\\.?|N\\.?V\\.?|A/S|AB|Oy)$", options: [])

    private(set) var ownerOf: [String: String] = [:]     // normalised value → the finding it belongs to

    static func normal(_ s: String, _ c: Category) -> String {
        switch c {
        case .phone:
            var d = s.filter(\.isNumber); if s.contains("(0)") { d = s.replacingOccurrences(of: "(0)", with: "").filter(\.isNumber) }
            if d.hasPrefix("00") { d = String(d.dropFirst(2)) } else if d.hasPrefix("0") { return "49" + d.dropFirst() }
            return d
        case .bank, .idNumber, .plate, .device: return s.lowercased().filter { $0.isLetter || $0.isNumber }
        default: return s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }

    private func link() {
        let hasEncoded = files.contains { $0.units.contains { $0.text.contains("%") && Self.encodedRun.firstMatch(in: $0.text, range: NSRange(location: 0, length: ($0.text as NSString).length)) != nil } }
        var entries: [Entry] = [], persons: [String] = []; var seen: Set<String> = []
        func put(_ phrase: String, _ c: Category, owner: String, capital: Bool, rank: Int) {
            let p = phrase.lowercased(); guard seen.insert("\(c.rawValue)|\(p)").inserted else { return }
            guard c == .custom || Doubts.isLinkable(phrase, c) else { return }
            entries.append(Entry(phrase: Array(p.utf16), category: c, owner: owner, needsCapital: capital, rank: rank))
            if hasEncoded, c != .link, let e = phrase.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)?.lowercased(), e != p { entries.append(Entry(phrase: Array(e.utf16), category: c, owner: owner, needsCapital: capital, rank: rank)) }
        }
        // Values in the order found, longest names first so that parts attach to the full name.
        var values: [Category: [String: Int]] = [:]
        for (f, byUnit) in spans.enumerated() { for (i, list) in byUnit { let ns = files[f].units[i].text as NSString, secrets = list.filter { $0.category == .secret }
            // The "2026" in a password says nothing about the other 2026s.
            for s in list where s.category == .secret || !secrets.contains(where: { $0.rank > s.rank && NSIntersectionRange($0.range, s.range).length == s.range.length }) { values[s.category, default: [:]][Self.decoded(ns.substring(with: s.range)), default: 0] += 1 } } }
        let people = (values[.person] ?? [:]).keys.sorted { ($0.split(separator: " ").count, $0.count, $1) > ($1.split(separator: " ").count, $1.count, $0) }
        var partOwner: [String: String] = [:]
        for name in people {
            let owner = Self.normal(name, .person); let parts = Self.nameParts(name)
            if parts.count == 1, let full = partOwner[parts[0].lowercased()] { ownerOf["person|\(owner)"] = full; continue }
            if parts.count > 1, let full = parts.compactMap({ partOwner[$0.lowercased()] }).first, Set(parts.map { $0.lowercased() }).isSubset(of: Set(full.split(whereSeparator: { " ,".contains($0) }).map(String.init))) { ownerOf["person|\(owner)"] = full; continue }
            persons.append(owner); put(name, .person, owner: owner, capital: false, rank: 56)
            for p in parts where p.count >= 3 && partOwner[p.lowercased()] == nil { partOwner[p.lowercased()] = owner }
        }
        // Huge tables have thousands of names; there every cell is a finding already.
        if people.count < 3000 {
            for name in people {
                let parts = Self.nameParts(name).map { $0.lowercased() }; guard let own = parts.first.flatMap({ partOwner[$0] }) else { continue }
                for (i, p) in parts.enumerated() where p.count >= 3 && !Names.notNames.contains(p) {
                    if parts.count > 1, i < parts.count - 1, Names.words.contains(p) { continue }
                    put(p, .person, owner: partOwner[p] ?? own, capital: true, rank: 49)
                }
                if parts.count >= 2, let a = parts.first, let b = parts.last, a.count > 1, b.count > 2 {
                    for v in [a + b, String(a.prefix(1)) + b, b + String(a.prefix(1)), a + String(b.prefix(1)), b + a] where v.count >= 5 && !Names.isEveryday(v) { put(v, .username, owner: "", capital: false, rank: 47) }
                    for sep in [" ", ", "] { put(b + sep + a, .person, owner: own, capital: true, rank: 56) }
                    put("\(a.prefix(1)). \(b)", .person, owner: own, capital: true, rank: 56)
                }
            }
        }
        for c in [Category.organization, .email, .username, .idNumber, .bank, .device, .secret, .plate, .phone, .network, .address, .custom, .place] {
            for v in (values[c] ?? [:]).keys where v.utf16.count >= (c == .organization || c == .place ? (v == v.uppercased() ? 3 : 4) : 3) {
                let owner = Self.normal(v, c)
                if c == .username, Names.notNames.contains(v.lowercased()) { continue }
                put(v, c, owner: owner, capital: c == .organization || c == .place, rank: c == .custom ? 87 : 43)
                if c == .organization {
                    let ns = v as NSString; let short = Self.legalForm.stringByReplacingMatches(in: v, range: NSRange(location: 0, length: ns.length), withTemplate: "")
                    if short != v, short.count >= 4, !Names.notNames.contains(short.lowercased()) { put(short, .organization, owner: owner, capital: true, rank: 42) }
                }
                if c == .email, let at = v.lastIndex(of: "@") {
                    let domain = String(v[v.index(after: at)...]).lowercased(), local = String(v[..<at])
                    if !Self.mailHosts.contains(domain), !Patterns.isPublicLink("https://\(domain)") {
                        put(domain, .link, owner: domain, capital: false, rank: 35)
                        // Who writes from @brueckner-maschinen.de works at "Brückner". In a program the domain is often the product itself.
                        if !places.contains(where: \.isProgram) { for w in Self.firmNames(domain) where !seen.contains("person|\(w)") { put(w, .organization, owner: Self.normal(w, .organization), capital: true, rank: 40) } }
                    }
                    // "1234567+name@users.noreply.github.com"
                    if domain.hasSuffix("noreply.github.com"), let plus = local.lastIndex(of: "+") { let name = String(local[local.index(after: plus)...]); if name.count > 2 { put(name, .username, owner: name.lowercased(), capital: false, rank: 43) } }
                    if local.count >= 5, !["info", "contact", "kontakt", "support", "office", "service", "admin", "sales", "hello", "noreply", "no-reply", "rechnung", "billing", "webmaster", "newsletter", "kundenservice", "postmaster", "datenschutz"].contains(local.lowercased()), !Names.isEveryday(local) { put(local, .username, owner: local.lowercased(), capital: false, rank: 36) }
                }
                if c == .link, let h = Patterns.host(of: v) { put(h, .link, owner: h, capital: false, rank: 35) }
                if c == .address {
                    // The town and the street of a full address also count alone.
                    let ns = v as NSString
                    if let m = Self.town.firstMatch(in: v, range: NSRange(location: 0, length: ns.length)) { let t = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces); if t.count >= 4 { put(t, .place, owner: Self.normal(t, .place), capital: true, rank: 41) } }
                    if let street = v.components(separatedBy: CharacterSet(charactersIn: ",\n")).first, street != v, street.contains(where: \.isNumber), street.count >= 6 { put(street, .address, owner: Self.normal(street, .address), capital: false, rank: 43) }
                }
            }
        }
        for w in options.alwaysHide + plan.hideWords where w.trimmingCharacters(in: .whitespaces).count >= 1 {
            let t = w.trimmingCharacters(in: .whitespaces); seen.remove("custom|\(t.lowercased())"); put(t, .custom, owner: Self.normal(t, .custom), capital: false, rank: 101)
        }
        guard !entries.isEmpty else { return }
        var heads: [UInt64: [Int]] = [:]
        for (i, e) in entries.enumerated() { heads[Self.head(e.phrase, 0), default: []].append(i) }
        let table = entries, lookup = heads.mapValues { Alike($0) { table[$0].phrase } }
        DispatchQueue.concurrentPerform(iterations: files.count) { f in
            let file = files[f]
            DispatchQueue.concurrentPerform(iterations: (file.units.count + 1999) / 2000) { block in
                for i in (block * 2000)..<min((block + 1) * 2000, file.units.count) { self.add(self.matches(file.units[i], table, lookup, places[f]), file: f, unit: i) }
            }
        }
    }
    static func firmNames(_ domain: String) -> [String] {
        var labels = domain.split(separator: ".").map(String.init); guard let top = labels.popLast(), !["local", "internal", "test", "example", "invalid", "localhost", "lan", "edu", "gov"].contains(top) else { return [] }
        if labels.count > 1, ["co", "com", "org", "ac", "gov"].contains(labels.last) { labels.removeLast() }; guard let main = labels.last else { return [] }
        let words = [main.replacingOccurrences(of: "-", with: " "), main, main.split(separator: "-").first.map(String.init) ?? main].filter { w in w.count > 4 && !Names.isEveryday(w) && !Names.isGiven(w) && !Doubts.tools.contains(w) }
        return words.flatMap { w in let u = w.replacingOccurrences(of: "ue", with: "ü").replacingOccurrences(of: "oe", with: "ö").replacingOccurrences(of: "ae", with: "ä"); return u == w ? [w] : [w, u] }
    }
    private static let town = try! NSRegularExpression(pattern: "\\b\\d{4,5}\\s+(\\p{Lu}[\\p{L}.() -]+)$")

    static func nameParts(_ name: String) -> [String] {
        name.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init).filter { p in
            !["von", "van", "de", "der", "den", "zu", "di", "del", "la", "le", "da", "dos", "al", "el", "dr.", "prof.", "dr", "prof", "med.", "jr.", "sr.", "frau", "herr", "herrn", "familie", "fam.", "hr.", "fr.", "dipl.-ing.", "dipl.-kfm.", "dipl.-psych.", "ofc.", "sgt.", "lt.", "capt.", "det.", "insp.", "rev.", "mr.", "mrs.", "ms.", "mr", "mrs", "ms", "und", "and", "&"].contains(p.lowercased())
        }
    }

    /// The first word (up to four characters) as a number, to find candidates quickly.
    private static func head(_ s: [UInt16], _ at: Int) -> UInt64 {
        var h: UInt64 = 0; for k in 0..<4 where at + k < s.count { let c = s[at + k]; if k > 0, !isWord(c) { break }; h = h << 16 | UInt64(c) }; return h
    }
    @inline(__always) private static func isWord(_ c: UInt16) -> Bool { (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0xC0 && c != 0xD7 && c != 0xF7 && !(c >= 0x2000 && c <= 0x206F)) }

    private func matches(_ u: TextUnit, _ entries: [Entry], _ index: [UInt64: Alike<UInt16>], _ place: Doubts.Place) -> [Span] {
        let original = Array(u.text.utf16), low = Array(u.text.lowercased().utf16)
        guard low.count == original.count, !low.isEmpty else { return [] }     // lowercasing changed the length: rare, skip
        var out: [Span] = [], heads: [UInt64] = []; let ns = u.text as NSString
        for i in 0..<low.count {
            guard i == 0 || !Self.isWord(low[i - 1]) || !Self.isWord(low[i]) || Self.camelStart(original, i) || Self.isEncoded(low, before: i) else { continue }
            heads.removeAll(keepingCapacity: true)
            // A phrase shorter than four characters has a shorter head.
            var h: UInt64 = 0; for k in 0..<4 where i + k < low.count { let c = low[i + k]; if k > 0, !Self.isWord(c) { break }; h = h << 16 | UInt64(c); heads.append(h) }
            for h in heads {
                guard let list = index[h] else { continue }
                for n in list.candidates(low, i) {
                    let e = entries[n], end = i + e.phrase.count
                    guard end <= low.count, low[i..<end].elementsEqual(e.phrase) else { continue }
                    guard end == low.count || !Self.isWord(low[end]) || !Self.isWord(low[end - 1]) || Self.camelStart(original, end) || e.category == .person && low[end] == 0x73 && (end + 1 == low.count || !Self.isWord(low[end + 1])) else { continue }
                    if u.role == .technical, e.rank < 87, e.phrase.count < 6 && !(e.category == .person && e.phrase.count >= 5) { continue }
                    if e.needsCapital, original[i] == low[i], Self.isLetter(low[i]) {
                        // Lower case counts only inside addresses, paths and IDs: "jonas.falk", "/Users/anna".
                        let before = i > 0 ? original[i - 1] : 0, after = end < original.count ? original[end] : 0
                        let glue: Set<UInt16> = [0x2E, 0x5F, 0x2D, 0x40, 0x2F, 0x5C, 0x2B, 0x7E]
                        let single = i == 0 && end == low.count && u.role != .prose
                        // ['Ada', 'ada', 'ADA']
                        let isQuoted = u.role == .code && [0x22, 0x27, 0x60].contains(before) && after == before && e.category == .person && e.phrase.count > 2 && { let w = String(decoding: e.phrase, as: UTF16.self); return Names.isGiven(w) && !Names.words.contains(w) && w != "max" }()
                        guard isQuoted || glue.contains(before) || after == 0x25 || Self.isEncoded(low, before: i) || glue.contains(after) && !(after == 0x2E && (end + 1 >= original.count || original[end + 1] == 0x20)) && !(after == 0x2D && u.role == .prose) || single else { continue }
                    }
                    if Doubts.isHarmlessLink(NSRange(location: i, length: e.phrase.count), e.category, in: ns, place: place, isCode: u.role == .code) { continue }
                    out.append(Span(range: NSRange(location: i, length: e.phrase.count), category: e.category, source: e.category == .custom ? .you : .linked, rank: e.rank))
                    if e.category == .person, !e.owner.isEmpty {
                        let v = Self.normal(Self.decoded(String(decoding: original[i..<end], as: UTF16.self)), .person)
                        if v != e.owner { lock.lock(); if ownerOf["person|\(v)"] == nil { ownerOf["person|\(v)"] = e.owner }; lock.unlock() }
                    }
                }
            }
        }
        return out
    }
    private static func isEncoded(_ s: [UInt16], before i: Int) -> Bool { i >= 3 && s[i - 3] == 0x25 && isHex(s[i - 2]) && isHex(s[i - 1]) }
    private static func isHex(_ c: UInt16) -> Bool { (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66) }
    private static func isLetter(_ c: UInt16) -> Bool { isWord(c) && !(c >= 0x30 && c <= 0x39) }
    private static func camelStart(_ s: [UInt16], _ i: Int) -> Bool { i > 0 && i < s.count && s[i] >= 0x41 && s[i] <= 0x5A && s[i - 1] >= 0x61 && s[i - 1] <= 0x7A }
}

/// Remembers the model's answers, so changing a wish doesn't mean reading everything again.
actor ModelCache {
    private var hits: [String: [LocalModel.Hit]] = [:], passages: [String: [String]] = [:], fields: [String: [Int: Category]] = [:]
    func hits(_ text: String) async -> LocalModel.Answer<[LocalModel.Hit]>? { if let h = hits[text] { return .init(found: h) }; let h = await LocalModel.find(in: text); if let h, h.isWhole { hits[text] = h.found }; return h }
    func passages(_ wish: String, _ text: String) async -> LocalModel.Answer<[String]>? { let k = wish + "\u{1}" + text; if let p = passages[k] { return .init(found: p) }; let p = await LocalModel.find(wish, in: text); if let p, p.isWhole { passages[k] = p.found }; return p }
    func fields(_ list: [(name: String, samples: [String])]) async -> LocalModel.Answer<[Int: Category]>? { let k = list.map { $0.name + "\u{1}" + $0.samples.joined(separator: "\u{2}") }.joined(separator: "\u{3}"); if let f = fields[k] { return .init(found: f) }; let f = await LocalModel.judge(fields: list); if let f, f.isWhole { fields[k] = f.found }; return f }
}

/// Marks spreadsheet files whose cells carry real columns.
protocol SpreadsheetColumns {}
