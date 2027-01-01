import Foundation

/// Shared by the ZIP-of-XML families: several text parts, embedded pictures and files, and details to drop.
class PackageFile: MarkupFile, SpreadsheetColumns, @unchecked Sendable {
    let zip: ZipArchive
    var partIndex: [String: Int] = [:]                 // part name → buffer
    var childPart: [String: Int] = [:]                 // part name → child
    var dropped: Set<String> = []                      // parts always left out
    var dropWithMetadata: [Int: Set<String>] = [:]     // metadata item → parts
    let name: String

    init(_ zip: ZipArchive, name: String) { self.zip = zip; self.name = name; super.init() }

    @discardableResult func load(_ part: String) throws -> Int? {
        guard partIndex[part] == nil, let e = zip.entries.first(where: { $0.name == part }), let buffer = TextBuffer(try zip.data(of: e)) else { return partIndex[part] }
        partIndex[part] = buffers.count; buffers.append(buffer); return buffers.count - 1
    }
    func addChild(_ part: String) throws {
        guard let e = zip.entries.first(where: { $0.name == part }) else { return }
        childPart[part] = children.count; children.append(ChildFile(name: (part as NSString).lastPathComponent, data: try zip.data(of: e)))
    }
    /// An element's text or an attribute as a removable detail.
    func addDetail(_ title: String, _ value: String, buffer: Int, range: Range<Int>, replacement: String = "") {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        metadataSplices[metadata.count] = [(buffer, Splice(range: range, bytes: Array(replacement.utf8)))]; metadata.append(MetadataItem(title, value))
    }
    func finish(_ part: String, _ bytes: Data, _ edits: Edits) -> Data { bytes }

    /// What others wrote next to the text, and what was deleted but is still in the file.
    var comments: Int?, changes: Int?
    func addNotes(comments c: [String], hasComments: Bool, deleted d: [String], hasChanges: Bool) {
        if hasComments { comments = metadata.count; metadata.append(.comments(c)) }
        if hasChanges { changes = metadata.count; metadata.append(.changes(deleted: d)) }
    }

    override func write(_ edits: Edits) async throws -> FileOutput {
        let texts = editedBuffers(edits); var z = ZipArchive.Writer(), gone = dropped
        for m in edits.metadata { gone.formUnion(dropWithMetadata[m] ?? []) }
        for e in zip.entries where !e.isFolder && !gone.contains(e.name) {
            var data: Data
            if let i = partIndex[e.name] { data = texts[i] } else if let c = childPart[e.name], let new = edits.children[c] { data = try new.data() } else { data = try zip.data(of: e) }
            data = finish(e.name, data, edits); z.add(e.name, data, store: e.name == "mimetype")
        }
        return FileOutput(z.finish(), newExtension: newExtension(edits))
    }
    func newExtension(_ edits: Edits) -> String? { nil }
}

/// Word, Excel, PowerPoint (and Visio) files, including templates and files with macros.
final class OfficeFile: PackageFile, @unchecked Sendable {
    private var macros: Int?
    private var goneParts: Set<String> = []
    private var cellPlaces: [Int: String] = [:]

    init(office zip: ZipArchive, name: String) throws {
        super.init(zip, name: name)
        let names = zip.entries.map(\.name); parts = names
        // Order for people: main text first.
        func rank(_ n: String) -> Int { n.hasSuffix("document.xml") ? 0 : n.contains("/slides/") ? 1 : n.contains("sharedStrings") ? 1 : n.contains("header") || n.contains("footer") ? 2 : n.contains("docProps") ? 9 : 5 }
        let xml = names.filter { $0.hasSuffix(".xml") || $0.hasSuffix(".rels") || $0.hasSuffix(".vml") }.sorted { (rank($0), $0.count, $0) < (rank($1), $1.count, $1) }
        let columns = try sharedStringColumns()
        for part in xml where part != "[Content_Types].xml" {
            if part == "docProps/core.xml" || part == "docProps/app.xml" || part == "docProps/custom.xml" { try details(part); continue }
            guard let i = try load(part) else { continue }
            let place = Self.place(part)
            if part == "xl/sharedStrings.xml" { sharedStrings(i, columns); continue }
            if part.hasPrefix("xl/worksheets/sheet") { sheet(i, part: part, place: place); continue }
            let first = units.count; addMarkup(buffer: i, rules: Self.rules(for: part), place: place); if part.contains("pivotCache") { pivot(i, part, from: first) }
            if part == "word/settings.xml" { settings(i) }
        }
        for n in names where !n.hasSuffix(".xml") && !n.hasSuffix(".rels") && !n.hasSuffix(".vml") && !n.hasSuffix("/") {
            let l = n.lowercased()
            if l.contains("thumbnail") { dropWithMetadata[metadata.count] = [n]; metadata.append(MetadataItem(L("Preview picture", "Vorschaubild"), L("small picture of the first page", "kleines Bild der ersten Seite"))) }
            else if l.hasSuffix("vbaproject.bin") || l.hasSuffix("vbaprojectsignature.bin") { if macros == nil { macros = metadata.count; metadata.append(MetadataItem(L("Macros", "Makros"), L("program code, can contain names and paths", "Programmcode, kann Namen und Pfade enthalten"))) }; dropWithMetadata[macros!, default: []].insert(n) }
            else if l.contains("printersettings") { dropWithMetadata[metadata.count] = [n]; metadata.append(MetadataItem(L("Printer settings", "Druckereinstellungen"), L("printer name and options", "Druckername und Optionen"))) }
            else if !l.hasSuffix(".odttf") && !l.hasSuffix(".fntdata") { try addChild(n) }
        }
        notes(names)
        if macros != nil { for n in names where n.contains("vbaData") { dropWithMetadata[macros!]!.insert(n) } }
    }

    private static let removed: Set<String> = ["del", "moveFrom", "moveFromRangeStart", "moveFromRangeEnd", "moveToRangeStart", "moveToRangeEnd", "rPrChange", "pPrChange", "sectPrChange", "tblPrChange", "tblPrExChange", "tcPrChange", "trPrChange", "tblGridChange", "numberingChange", "cellIns", "cellDel", "cellMerge",
                                               "customXmlInsRangeStart", "customXmlInsRangeEnd", "customXmlDelRangeStart", "customXmlDelRangeEnd", "customXmlMoveFromRangeStart", "customXmlMoveFromRangeEnd", "customXmlMoveToRangeStart", "customXmlMoveToRangeEnd"]
    private static let relationship = try! NSRegularExpression(pattern: "<Relationship\\s[^>]*>"), reference = try! NSRegularExpression(pattern: "\\s(?:r:\\w+|o:relid)=\"([^\"]+)\"")
    private static let anchors: Set<String> = ["commentRangeStart", "commentRangeEnd", "commentReference"]
    private func notes(_ names: [String]) {
        let l = names.filter { $0.range(of: #"^(word|xl|ppt)/((comments[A-Za-z]*\d*|people|commentAuthors|authors)\.xml|(comments|threadedComments|persons)/.*|_rels/comments\d*\.xml\.rels)$"#, options: .regularExpression) != nil }
        var said: [String] = []; for n in l { if let i = partIndex[n] { said += Markup.texts(buffers[i].bytes, in: ["comment", "threadedComment", "cm"]) } }
        var deleted: [String] = [], changed = false
        for (n, i) in partIndex where n.hasPrefix("word/") && n.hasSuffix(".xml") && !l.contains(n) {
            let b = buffers[i].bytes; guard ["del ", "ins ", "moveFrom ", "PrChange "].contains(where: { b.firstRange(of: Array($0.utf8), from: 0) != nil }) else { continue }
            deleted += Markup.texts(b, in: ["del", "moveFrom"])
            Markup.scan(b, isHTML: false) { if case .start(let n, _, _, _) = $0, n.hasPrefix("w:"), Self.removed.contains(String(n.dropFirst(2))) || n == "w:ins" || n == "w:moveTo" { changed = true } }
        }
        let logs = names.filter { $0.hasPrefix("xl/revisions/") }
        // An empty list of people is in many files.
        addNotes(comments: said, hasComments: l.contains { !$0.hasSuffix("people.xml") && !$0.hasSuffix("uthors.xml") && !$0.contains("/persons/") }, deleted: deleted, hasChanges: changed || !logs.isEmpty)
        let people = l.filter { $0.hasSuffix("people.xml") || $0.hasSuffix("uthors.xml") || $0.contains("/persons/") }
        if let comments { dropWithMetadata[comments] = Set(l) } else if let changes { dropWithMetadata[changes] = Set(people) }
        if let changes { dropWithMetadata[changes, default: []].formUnion(logs) }
        // A picture that only a comment or deleted text shows stays in the file otherwise.
        func targets(_ part: String) -> [String: String] {
            let p = part as NSString, rels = (p.deletingLastPathComponent as NSString).appendingPathComponent("_rels/\(p.lastPathComponent).rels"); guard let i = partIndex[rels] else { return [:] }
            let s = String(decoding: buffers[i].bytes, as: UTF8.self) as NSString; var out: [String: String] = [:]
            for m in Self.relationship.matches(in: s as String, range: NSRange(location: 0, length: s.length)) {
                let tag = s.substring(with: m.range); func value(_ n: String) -> String? { tag.range(of: "\\b\(n)=\"[^\"]*\"", options: .regularExpression).map { String(tag[$0].dropFirst(n.count + 2).dropLast()) } }
                guard let id = value("Id"), let t = value("Target"), value("TargetMode") != "External" else { continue }
                out[id] = String((("/" + (t.hasPrefix("/") ? String(t.dropFirst()) : (p.deletingLastPathComponent as NSString).appendingPathComponent(t))) as NSString).standardizingPath.dropFirst())
            }
            return out
        }
        func used(_ d: Data) -> Set<String> { let s = String(decoding: d, as: UTF8.self); return Set(Self.reference.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range(at: 1), in: s)!]) }) }
        var shown: Set<String> = [], inChanges: Set<String> = [], inComments: Set<String> = []
        for (n, i) in partIndex where n.hasSuffix(".xml") {
            let t = targets(n); guard !t.isEmpty else { continue }
            if l.contains(n) { inComments.formUnion(t.values); continue }
            let data = Data(buffers[i].bytes); guard changed, n.hasPrefix("word/") else { shown.formUnion(t.values); continue }
            let before = used(data), after = used(Markup.strip(data) { Self.removed.contains($0) ? .remove : .keep })
            for (id, target) in t { if before.contains(id), !after.contains(id) { inChanges.insert(target) } else { shown.insert(target) } }
        }
        let all = Set(names); func isContent(_ n: String) -> Bool { all.contains(n) && n.range(of: "/(?:media|embeddings|charts|diagrams|activeX)/", options: .regularExpression) != nil }
        if let comments { dropWithMetadata[comments, default: []].formUnion(inComments.filter { isContent($0) && !shown.contains($0) && !inChanges.contains($0) }) }
        if let changes { dropWithMetadata[changes, default: []].formUnion(inChanges.filter { isContent($0) && !shown.contains($0) && !inComments.contains($0) }) }
    }

    private static func place(_ part: String) -> String? {
        let base = ((part as NSString).lastPathComponent as NSString).deletingPathExtension, n = base.filter(\.isNumber)
        if part.contains("/slides/") { return L("Slide \(n)", "Folie \(n)") }
        if part.contains("notesSlide") { return L("Notes \(n)", "Notizen \(n)") }
        if part.contains("omments") || part.contains("hreadedComment") { return L("Comments", "Kommentare") }
        if part.contains("header") { return L("Header", "Kopfzeile") }; if part.contains("footer") { return L("Footer", "Fußzeile") }
        if part.contains("footnotes") || part.contains("endnotes") { return L("Footnotes", "Fußnoten") }
        if part.contains("chart") { return L("Chart", "Diagramm") }; if part.contains("pivot") { return L("Pivot table", "Pivot-Tabelle") }
        if part.hasSuffix(".rels") { return L("Link target", "Linkziel") }
        if part.hasSuffix("workbook.xml") { return L("Sheet names", "Blattnamen") }
        return part.contains("document.xml") ? L("Text", "Text") : nil
    }

    private static let readable: Set<String> = ["descr", "title", "Target", "alt", "href", "tooltip", "display", "author", "initials", "displayName", "userName", "name", "providerId", "userId", "connection", "command", "sourceFile", "refreshedBy", "lastUser", "alias", "prompt", "promptTitle", "error", "errorTitle"]
    private static let ignoredTargets = "schemas."
    static func rules(for part: String) -> MarkupRules {
        let isRels = part.hasSuffix(".rels"), isPivot = part.contains("pivotCache"), isSheetList = part.hasSuffix("workbook.xml")
        let isCustom = part.hasPrefix("customXml/"), word = part.hasPrefix("word/")
        if isCustom, !isRels { return .xml }
        return MarkupRules(blocks: ["p", "si", "is", "tr", "tc", "txbxContent", "v", "f", "comment", "definedName", "text", "sheet", "pt", "cat", "tbl", "sst", "row", "c", "formula1", "formula2", "oddHeader", "oddFooter", "evenHeader", "evenFooter", "firstHeader", "firstFooter", "cm", "person"],
                           textIn: ["t", "delText", "instrText", "delInstrText", "v", "f", "definedName", "text", "formula1", "formula2", "oddHeader", "oddFooter", "evenHeader", "evenFooter", "firstHeader", "firstFooter", "stp", "author", "oleItem"],
                           breaks: ["br": "\n", "cr": "\n", "tab": "\t"], role: .prose, flow: 0,
                           attribute: { e, a in
            if isRels { return a == "Target" ? .value : .skip }
            if a.hasPrefix("rsid") || a == "uri" { return .skip }
            if isPivot { return a == "v" || a == "refreshedBy" || a == "sheet" ? .value : e == "cacheField" && a == "name" ? .identifier : .technical }
            if isSheetList, e == "sheet", a == "name" { return .identifier }
            if e == "tableColumn" || e == "table" || e == "definedName", a == "name" || a == "displayName" { return .identifier }
            if e == "cNvPr" || e == "docPr" { return a == "id" ? .skip : a == "descr" || a == "title" ? .prose : .technical }
            if word, a == "val" { return ["tag", "alias", "docVar", "placeholder"].contains(e) ? .value : .technical }
            if a == "name", !["author", "cmAuthor", "docVar", "person", "connection"].contains(e) { return .technical }
            return readable.contains(a) ? .value : .technical
        })
    }

    // MARK: Hidden details

    private func details(_ part: String) throws {
        guard let i = try load(part) else { return }
        let titles: [String: String] = ["creator": L("Author", "Autor"), "lastModifiedBy": L("Last changed by", "Zuletzt geändert von"), "title": L("Title", "Titel"), "subject": L("Subject", "Thema"), "keywords": L("Keywords", "Stichwörter"), "description": L("Description", "Beschreibung"), "category": L("Category", "Kategorie"), "Company": L("Company", "Firma"), "Manager": "Manager", "HyperlinkBase": L("Link base", "Linkbasis"), "Template": L("Template", "Vorlage"), "TotalTime": L("Editing time", "Bearbeitungszeit"), "revision": L("Number of saves", "Anzahl Speicherungen"), "created": L("Created", "Erstellt"), "modified": L("Changed", "Geändert"), "lastPrinted": L("Printed", "Gedruckt"), "contentStatus": "Status", "version": "Version", "identifier": "ID"]
        var stack: [String] = [], propertyName: String?
        Markup.scan(buffers[i].bytes, isHTML: false) { event in
            switch event {
            case .start(let n, let attrs, _, let closed): if !closed { stack.append(Markup.local(n)) }; if Markup.local(n) == "property" { propertyName = attrs.first { $0.name == "name" }.map { Markup.decode(buffers[i].bytes, $0.value).0 } }
            case .end: _ = stack.popLast()
            case .text(let r):
                guard let e = stack.last else { return }; let v = Markup.decode(buffers[i].bytes, r).0
                if part.hasSuffix("custom.xml") { addDetail(propertyName ?? e, v, buffer: i, range: r, replacement: Double(v) != nil ? "0" : e == "filetime" || e == "date" ? "2000-01-01T00:00:00Z" : e == "bool" ? "false" : "") }
                else if let t = titles[e] { addDetail(t, v, buffer: i, range: r, replacement: ["created", "modified", "lastPrinted"].contains(e) ? "2000-01-01T00:00:00Z" : ["revision", "TotalTime"].contains(e) ? "1" : "") }
                else if e == "lpstr" { add(TextUnit(v, role: stack.contains("HeadingPairs") ? .technical : .identifier, flow: -1), UnitSource(buffer: i, segments: [Segment(start: 0, count: v.utf16.count, raw: r.lowerBound, rawEnd: r.upperBound, map: Markup.decode(buffers[i].bytes, r).1)], escape: .xml)) }
            default: break
            }
        }
    }

    /// Word numbers every editing session; the numbers link documents of one author.
    private func settings(_ i: Int) {
        let b = buffers[i].bytes
        if let a = b.firstRange(of: Array("<w:rsids>".utf8), from: 0), let z = b.firstRange(of: Array("</w:rsids>".utf8), from: a) { addDetail(L("Editing history", "Bearbeitungsverlauf"), L("numbers of all editing sessions", "Nummern aller Bearbeitungssitzungen"), buffer: i, range: a..<(z + 10)) }
        for tag in ["<w14:docId ", "<w15:docId "] { if let a = b.firstRange(of: Array(tag.utf8), from: 0), let z = b.firstRange(of: Array("/>".utf8), from: a) { addDetail(L("Document ID", "Dokument-ID"), buffers[i].string(a..<z).components(separatedBy: "\"").dropFirst().first ?? "ID", buffer: i, range: a..<(z + 2)) } }
    }
    private static let sessions = try! NSRegularExpression(pattern: " w:rsid[A-Za-z]*=\"[0-9A-Fa-f]{8}\"")

    override func finish(_ part: String, _ data: Data, _ edits: Edits) -> Data {
        var data = data; let noComments = comments.map(edits.metadata.contains) ?? false, noChanges = changes.map(edits.metadata.contains) ?? false
        if part.hasPrefix("word/"), part.hasSuffix(".xml"), noComments || noChanges {
            data = Markup.strip(data) { noComments && Self.anchors.contains($0) || noChanges && Self.removed.contains($0) ? .remove : noChanges && ($0 == "ins" || $0 == "moveTo") ? .unwrap : .keep }
        }
        // In Excel every note is also a small yellow drawing.
        if noComments, part.hasSuffix(".vml") {
            let s = String(decoding: data, as: UTF8.self)
            data = Data(s.replacingOccurrences(of: #"<(\w+):shape [^>]*>(?:(?!</\1:shape>)[\s\S])*ObjectType="Note"(?:(?!</\1:shape>)[\s\S])*</\1:shape>"#, with: "", options: .regularExpression).utf8)
        }
        var gone: Set<String> = []; for m in edits.metadata { gone.formUnion(dropWithMetadata[m] ?? []) }
        let noMacros = macros.map(edits.metadata.contains) ?? false
        if part == "[Content_Types].xml", !gone.isEmpty {
            var s = String(decoding: data, as: UTF8.self)
            for g in gone { s = s.replacingOccurrences(of: "<Override[^>]*PartName=\"/\(NSRegularExpression.escapedPattern(for: g))\"[^>]*/>", with: "", options: [.regularExpression, .caseInsensitive]) }
            if noMacros { for (a, b) in [("vnd.ms-word.document.macroEnabled.main", "vnd.openxmlformats-officedocument.wordprocessingml.document.main"), ("vnd.ms-word.template.macroEnabledTemplate.main", "vnd.openxmlformats-officedocument.wordprocessingml.template.main"), ("vnd.ms-excel.sheet.macroEnabled.main", "vnd.openxmlformats-officedocument.spreadsheetml.sheet.main"), ("vnd.ms-excel.template.macroEnabled.main", "vnd.openxmlformats-officedocument.spreadsheetml.template.main"), ("vnd.ms-powerpoint.presentation.macroEnabled.main", "vnd.openxmlformats-officedocument.presentationml.presentation.main"), ("vnd.ms-powerpoint.slideshow.macroEnabled.main", "vnd.openxmlformats-officedocument.presentationml.slideshow.main"), ("vnd.ms-powerpoint.template.macroEnabled.main", "vnd.openxmlformats-officedocument.presentationml.template.main")] { s = s.replacingOccurrences(of: a, with: b) } }
            return Data(s.utf8)
        }
        if part.hasSuffix(".rels"), !gone.isEmpty {
            var s = String(decoding: data, as: UTF8.self)
            // word/_rels/document.xml.rels describes parts relative to word/.
            let base = ((part as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            for m in try! NSRegularExpression(pattern: "<Relationship [^>]*Target=\"([^\"]*)\"[^>]*/>").matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                let target = String(s[Range(m.range(at: 1), in: s)!]), full = target.hasPrefix("/") ? String(target.dropFirst()) : (base as NSString).appendingPathComponent(target), clean = (("/" + full) as NSString).standardizingPath.dropFirst()
                if gone.contains(String(clean)) { s.removeSubrange(Range(m.range, in: s)!) }
            }
            return Data(s.utf8)
        }
        if part.hasPrefix("xl/worksheets/"), part.hasSuffix(".xml"), gone.contains(where: { $0.contains("rinterSettings") }) {
            return Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "(<pageSetup[^>]*?) r:id=\"[^\"]*\"", with: "$1", options: .regularExpression).utf8)
        }
        if part.hasPrefix("word/"), part.hasSuffix(".xml"), !edits.metadata.isEmpty {
            let s = String(decoding: data, as: UTF8.self); return Data(Self.sessions.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "").utf8)
        }
        // Formulas are worked out again, so no old result keeps a name.
        if part == "xl/workbook.xml", !edits.texts.isEmpty {
            var s = String(decoding: data, as: UTF8.self)
            if s.contains("<calcPr"), !s.contains("fullCalcOnLoad") { s = s.replacingOccurrences(of: "<calcPr", with: "<calcPr fullCalcOnLoad=\"1\"") }
            return Data(s.utf8)
        }
        return data
    }
    override func newExtension(_ edits: Edits) -> String? {
        guard let macros, edits.metadata.contains(macros) else { return nil }
        return ["docm": "docx", "dotm": "dotx", "xlsm": "xlsx", "xltm": "xltx", "pptm": "pptx", "ppsm": "ppsx", "potm": "potx"][(name as NSString).pathExtension.lowercased()]
    }

    // MARK: Spreadsheets

    private var pivotFields: [String: [String]] = [:]
    /// A pivot table keeps its own copy of the cells, also of deleted ones. The field it belongs to says what a value is.
    private func pivot(_ i: Int, _ part: String, from first: Int) {
        let b = buffers[i], number = ((part as NSString).lastPathComponent).filter(\.isNumber), isList = part.contains("Definition"); var fields: [String] = isList ? [] : pivotFields[number] ?? [], at = -1, places: [(raw: Int, field: Int)] = []
        Markup.scan(b.bytes, isHTML: false) { e in
            guard case .start(let n, let attrs, let tag, _) = e else { return }; let l = Markup.local(n)
            if isList { if l == "cacheField" { at = fields.count; fields.append(attrs.first { $0.name == "name" }.map { Markup.decode(b.bytes, $0.value).0 } ?? "") } } else if l == "r" { at = -1 } else if ["s", "n", "d", "b", "e", "m", "x"].contains(l) { at += 1 } else { return }
            places.append((tag.lowerBound, at))
        }
        if isList { pivotFields[number] = fields }
        var o = 0
        for u in first..<max(first, units.count) where units[u].role == .value {
            let raw = sources[u].segments.first?.raw ?? 0; while o + 1 < places.count, places[o + 1].raw <= raw { o += 1 }
            guard o < places.count, places[o].raw <= raw, fields.indices.contains(places[o].field) else { continue }
            units[u].key = fields[places[o].field]; units[u].column = column("pivot|\(fields[places[o].field])")
        }
    }

    /// One sheet's cells: text by shared index, and which row holds the titles.
    private func sharedStringColumns() throws -> [Int: (keys: Set<String>, places: [String], isHeader: Bool)] {
        let sheets = zip.entries.map(\.name).filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }; guard !sheets.isEmpty else { return [:] }
        var strings: [String] = []
        if let e = zip.entries.first(where: { $0.name == "xl/sharedStrings.xml" }), let buf = TextBuffer(try zip.data(of: e)) {
            var cur = "", inT = false
            Markup.scan(buf.bytes, isHTML: false) { ev in switch ev { case .start(let n, _, _, let c): let l = Markup.local(n); if l == "si" { cur = ""; if c { strings.append("") } } else if l == "t" { inT = !c }; case .end(let n, _): let l = Markup.local(n); if l == "si" { strings.append(cur) } else if l == "t" { inT = false }; case .text(let r): if inT { cur += Markup.decode(buf.bytes, r).0 }; default: break } }
        }
        var out: [Int: (keys: Set<String>, places: [String], isHeader: Bool)] = [:]
        for part in sheets.sorted() {
            guard let e = zip.entries.first(where: { $0.name == part }), let buf = TextBuffer(try zip.data(of: e)) else { continue }
            var rows: [Int: [Int: (text: String, shared: Int?)]] = [:], ref = "", type = "", inV = false, inT = false
            Markup.scan(buf.bytes, isHTML: false) { ev in
                switch ev {
                case .start(let n, let attrs, _, _): let l = Markup.local(n); if l == "c" { ref = attrs.first { $0.name == "r" }.map { buf.string($0.value) } ?? ""; type = attrs.first { $0.name == "t" }.map { buf.string($0.value) } ?? "" } else if l == "v" { inV = true } else if l == "t" { inT = true }
                case .end(let n, _): let l = Markup.local(n); if l == "v" { inV = false } else if l == "t" { inT = false }
                case .text(let r): guard inV || inT, let (c, row) = Self.position(ref) else { return }; let v = Markup.decode(buf.bytes, r).0; if type == "s", let i = Int(v) { rows[row, default: [:]][c] = (i < strings.count ? strings[i] : "", i) } else { rows[row, default: [:]][c] = (v, nil) }
                default: break
                }
            }
            let order = rows.keys.sorted(), width = rows.values.flatMap(\.keys).max().map { $0 + 1 } ?? 0
            let header = DelimitedFile.headerIndex(order.prefix(15).map { r in (0..<min(width, 400)).map { rows[r]![$0]?.text ?? "" } }).map { order[$0] }
            headers[part] = header.map { h in rows[h]!.mapValues(\.text) } ?? [:]; headerRows[part] = header
            for (r, cells) in rows { for (c, cell) in cells { if let i = cell.shared {
                var info = out[i] ?? ([], [], false); if r == header { info.isHeader = true } else if let k = headers[part]![c], !k.isEmpty { info.keys.insert(k) }
                if info.places.count < 3 { info.places.append("\(Self.columnName(c))\(r)") }; out[i] = info } } }
        }
        return out
    }
    private var headers: [String: [Int: String]] = [:], headerRows: [String: Int] = [:]
    static func position(_ ref: String) -> (Int, Int)? { var c = 0; for ch in ref { if let a = ch.asciiValue, a >= 65, a <= 90 { c = c * 26 + Int(a) - 64 } else { break } }; return Int(ref.drop { $0.isLetter }).map { (c - 1, $0) } }
    static func columnName(_ c: Int) -> String { var n = c + 1, s = ""; while n > 0 { s = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + s; n = (n - 1) / 26 }; return s }

    private func sharedStrings(_ i: Int, _ info: [Int: (keys: Set<String>, places: [String], isHeader: Bool)]) {
        let start = units.count; var index = -1; var starts: [Int: Int] = [:]
        // Count the entries to know which cell a text belongs to.
        Markup.scan(buffers[i].bytes, isHTML: false) { if case .start(let n, _, let tag, _) = $0, Markup.local(n) == "si" { index += 1; starts[tag.lowerBound] = index } }
        let order = starts.sorted { $0.key < $1.key }
        addMarkup(buffer: i, rules: Self.rules(for: "xl/sharedStrings.xml"))
        var o = 0
        for u in start..<units.count {
            let raw = sources[u].segments.first?.raw ?? 0; while o + 1 < order.count, order[o + 1].key < raw { o += 1 }
            guard o < order.count, let n = info[order[o].value] else { units[u].role = .value; units[u].flow = -1; continue }
            let k = n.keys.sorted { (FieldNames.category(for: $0) != nil ? 0 : 1, $0) < (FieldNames.category(for: $1) != nil ? 0 : 1, $1) }.first
            units[u].key = k; units[u].role = n.isHeader && n.keys.isEmpty ? .header : TextUnit.valueRole(units[u].text); units[u].flow = -1
            units[u].column = k.map { column($0) }; if !n.places.isEmpty { unitPlace[u] = n.places.joined(separator: ", ") }
        }
    }

    private static let headerCode = try! NSRegularExpression(pattern: "&(?:\"[^\"]*\"|K[0-9A-Fa-f]{6}|K\\d\\d[+-]\\d{3}|\\d{1,3}|[A-Za-z&])")
    private func sheet(_ i: Int, part: String, place: String?) {
        let b = buffers[i].bytes, head = headers[part] ?? [:]; var ref = "", type = "", element = ""
        addMarkup(buffer: i, rules: { var r = Self.rules(for: part); r.textIn = ["formula1", "formula2"]; return r }(), place: place)
        Markup.scan(b, isHTML: false) { ev in
            switch ev {
            case .start(let n, let attrs, _, let closed): let l = Markup.local(n); if !closed { element = l }; if l == "c" { ref = attrs.first { $0.name == "r" }.map { buffers[i].string($0.value) } ?? ""; type = attrs.first { $0.name == "t" }.map { buffers[i].string($0.value) } ?? "n" }
            case .end: element = ""
            case .text(let r) where element.hasSuffix("Header") || element.hasSuffix("Footer"):
                // "&CAnna Weber&R&P": letters after a & say where and how, the rest is text.
                let (text, map) = Markup.decode(b, r), ns = text as NSString; var at = 0
                let codes = Self.headerCode.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range) + [NSRange(location: ns.length, length: 0)], whole = Segment(start: 0, count: ns.length, raw: r.lowerBound, rawEnd: r.upperBound, map: map)
                for c in codes { let piece = NSRange(location: at, length: c.location - at); at = NSMaxRange(c); guard piece.length > 0, ns.substring(with: piece).contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                    let from = whole.rawOffset(piece.location, in: b), to = whole.rawOffset(NSMaxRange(piece), in: b), t = Markup.decode(b, from..<to); unitPlace[units.count] = element.hasSuffix("Header") ? L("Header", "Kopfzeile") : L("Footer", "Fußzeile")
                    add(TextUnit(t.0, role: .prose, flow: -1), UnitSource(buffer: i, segments: [Segment(start: 0, count: t.0.utf16.count, raw: from, rawEnd: to, map: t.1)], escape: .xml))
                }
            case .text(let r):
                guard element == "v" && type != "s" && type != "b" && type != "e" || element == "f" || element == "t", let (c, row) = Self.position(ref) else { return }
                let (text, map) = Markup.decode(b, r), isNumber = element == "v" && type != "str" && type != "inlineStr", key = head[c]
                if isNumber, key == nil || FieldNames.category(for: key!) == nil { return }
                var u = TextUnit(text, role: element == "f" ? .code : row == headerRows[part] ? .header : .value, key: element == "f" ? nil : key, flow: -1, column: key.map { column($0) })
                u.isNumber = isNumber
                if isNumber, let v = Double(text), v > 1000, v < 80000, [.birthDate, .date].contains(FieldNames.category(for: key!) ?? .custom) { u.isDaySerial = true }
                unitPlace[units.count] = ref
                add(u, UnitSource(buffer: i, segments: [Segment(start: 0, count: text.utf16.count, raw: r.lowerBound, rawEnd: r.upperBound, map: map)], escape: .xml))
            default: break
            }
        }
    }
}

extension MetadataItem {
    private static func short(_ t: [String]) -> String { let t = t.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }; return t.prefix(3).map { "“\($0.prefix(60))\($0.count > 60 ? "…" : "")”" }.joined(separator: ", ") + (t.count > 3 ? " +\(t.count - 3)" : "") }
    static func comments(_ c: [String]) -> MetadataItem { let s = short(c); return MetadataItem(L("Comments", "Kommentare"), s.isEmpty ? L("notes next to the text", "Notizen neben dem Text") : s) }
    static func changes(deleted d: [String]) -> MetadataItem { let s = short(d); return MetadataItem(L("Tracked changes", "Nachverfolgte Änderungen"), s.isEmpty ? L("who changed what", "wer was geändert hat") : L("deleted: ", "gelöscht: ") + s) }
}

/// LibreOffice and OpenOffice files.
final class OpenDocumentFile: PackageFile, @unchecked Sendable {
    init(document zip: ZipArchive, name: String) throws {
        super.init(zip, name: name)
        if let m = zip.entries.first(where: { $0.name == "META-INF/manifest.xml" }), String(decoding: try zip.data(of: m), as: UTF8.self).contains("encryption-data") { throw AnonymizerError.locked(name) }
        for part in ["content.xml", "styles.xml", "meta.xml", "settings.xml"] {
            guard let i = try load(part) else { continue }
            if part == "meta.xml" { meta(i); continue }
            if part == "settings.xml" { addMarkup(buffer: i, rules: MarkupRules(role: .technical, flow: -1, attribute: { _, _ in .technical })); continue }
            let isSheet = buffers[i].string(0..<min(buffers[i].bytes.count, 20000)).contains("office:spreadsheet")
            var column = 0, row = 0, head: [Int: String] = [:]
            addMarkup(buffer: i, rules: MarkupRules(blocks: ["p", "h", "table-cell", "table-row", "annotation", "creator", "date", "initials", "creator-initials"], breaks: ["line-break": "\n", "tab": "\t", "s": " "], role: isSheet ? .value : .prose, flow: isSheet ? -1 : 0, attribute: { e, a in
                switch a { case "href", "string-value", "description", "title", "formula", "author": .value; case "name" where e == "table": .identifier; case "value", "date-value": .skip; default: .technical }
            }), keyFor: { path, _ in path.contains { $0 == "dc:creator" } ? "author" : isSheet ? nil : nil })
            if isSheet {
                // Second pass: give every cell the title of its column.
                var place: [Int: (Int, Int)] = [:], repeats = 1
                Markup.scan(buffers[i].bytes, isHTML: false) { ev in
                    switch ev {
                    case .start(let n, let attrs, let tag, let closed):
                        if n == "table:table" { row = 0 }; if n == "table:table-row" { column = 0; row += 1 }
                        if n == "table:table-cell" || n == "table:covered-table-cell" { repeats = attrs.first { $0.name == "table:number-columns-repeated" }.flatMap { Int(buffers[i].string($0.value)) } ?? 1; place[tag.lowerBound] = (row, column); if closed { column += repeats } }
                    case .end(let n, _): if n == "table:table-cell" { column += repeats }
                    default: break
                    }
                }
                let cells = place.sorted { $0.key < $1.key }; var o = 0
                for u in units.indices where sources[u].buffer == i {
                    let raw = sources[u].segments.first?.raw ?? 0; while o + 1 < cells.count, cells[o + 1].key <= raw { o += 1 }
                    guard o < cells.count, cells[o].key <= raw else { continue }; let (r, c) = cells[o].value
                    if r == 1 { head[c] = units[u].text; units[u].role = .header } else { units[u].key = head[c]; units[u].column = head[c].map { self.column($0) } }
                    unitPlace[u] = "\(OfficeFile.columnName(c))\(r)"
                }
            }
        }
        for e in zip.entries where !e.isFolder && partIndex[e.name] == nil && e.name != "mimetype" && !e.name.hasPrefix("META-INF/") && !e.name.hasPrefix("Configurations2") {
            if e.name.hasPrefix("Thumbnails/") { dropWithMetadata[metadata.count] = [e.name]; metadata.append(MetadataItem(L("Preview picture", "Vorschaubild"), L("small picture of the first page", "kleines Bild der ersten Seite"))) } else { try addChild(e.name) }
        }
        var said: [String] = [], deleted: [String] = [], changed = false
        for part in ["content.xml", "styles.xml"] { if let i = partIndex[part] { let b = buffers[i].bytes; said += Markup.texts(b, in: ["annotation"]); if b.firstRange(of: Array("tracked-changes".utf8), from: 0) != nil { changed = true; deleted += Markup.texts(b, in: ["deletion"]) } } }
        addNotes(comments: said, hasComments: !said.isEmpty, deleted: deleted, hasChanges: changed)
    }
    private func meta(_ i: Int) {
        var stack: [String] = []; let titles = ["creator": L("Last changed by", "Zuletzt geändert von"), "initial-creator": L("Author", "Autor"), "printed-by": L("Printed by", "Gedruckt von"), "title": L("Title", "Titel"), "subject": L("Subject", "Thema"), "description": L("Description", "Beschreibung"), "keyword": L("Keywords", "Stichwörter"), "creation-date": L("Created", "Erstellt"), "date": L("Changed", "Geändert"), "editing-duration": L("Editing time", "Bearbeitungszeit"), "editing-cycles": L("Number of saves", "Anzahl Speicherungen"), "generator": L("Program", "Programm"), "user-defined": L("Own field", "Eigenes Feld")]
        Markup.scan(buffers[i].bytes, isHTML: false) { ev in
            switch ev { case .start(let n, _, _, let c): if !c { stack.append(Markup.local(n)) }; case .end: _ = stack.popLast()
            case .text(let r): if let e = stack.last, let t = titles[e] { addDetail(t, Markup.decode(buffers[i].bytes, r).0, buffer: i, range: r, replacement: e.hasSuffix("date") ? "2000-01-01T00:00:00" : e == "editing-duration" ? "PT0S" : e == "editing-cycles" ? "1" : "") }
            default: break }
        }
    }
    override func finish(_ part: String, _ data: Data, _ edits: Edits) -> Data {
        if part == "content.xml" || part == "styles.xml" {
            let noComments = comments.map(edits.metadata.contains) ?? false, noChanges = changes.map(edits.metadata.contains) ?? false
            return noComments || noChanges ? Markup.strip(data) { noComments && $0.hasPrefix("annotation") || noChanges && ["tracked-changes", "change", "change-start", "change-end"].contains($0) ? .remove : .keep } : data
        }
        guard part == "META-INF/manifest.xml", edits.metadata.contains(where: { dropWithMetadata[$0] != nil }) else { return data }
        return Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "<manifest:file-entry[^>]*Thumbnails/[^>]*/>", with: "", options: .regularExpression).utf8)
    }
}
