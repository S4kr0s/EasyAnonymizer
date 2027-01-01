import Foundation

/// A small, forgiving scanner for XML and HTML that keeps byte positions.
enum MarkupEvent {
    case start(name: String, attributes: [(name: String, value: Range<Int>)], tag: Range<Int>, selfClosing: Bool)
    case end(name: String, tag: Range<Int>)
    case text(Range<Int>)
    case cdata(Range<Int>)
    case comment(Range<Int>, whole: Range<Int>)
}

enum Markup {
    private static let rawText: Set<String> = ["script", "style"]

    static func scan(_ b: [UInt8], isHTML: Bool, _ emit: (MarkupEvent) -> Void) {
        var i = 0, raw: String?; let n = b.count
        func str(_ r: Range<Int>) -> String { b.withUnsafeBufferPointer { String(decoding: UnsafeBufferPointer(rebasing: $0[r]), as: UTF8.self) } }
        while i < n {
            if let tag = raw {
                // Everything up to </script> is one text.
                let close = Array("</\(tag)".utf8); var j = i
                while j < n, !(b[j] == 0x3C && j + close.count <= n && zip(b[j..<(j + close.count)], close).allSatisfy { ($0 | 0x20) == ($1 | 0x20) }) { j += 1 }
                if j > i { emit(.text(i..<j)) }; i = j; raw = nil; continue
            }
            if b[i] != 0x3C { var j = i; while j < n, b[j] != 0x3C { j += 1 }; emit(.text(i..<j)); i = j; continue }
            if b.starts("<!--", at: i) { let e = b.firstRange(of: Array("-->".utf8), from: i + 4) ?? n; emit(.comment((i + 4)..<min(e, n), whole: i..<min(e + 3, n))); i = min(e + 3, n); continue }
            if b.starts("<![CDATA[", at: i) { let e = b.firstRange(of: Array("]]>".utf8), from: i + 9) ?? n; emit(.cdata((i + 9)..<min(e, n))); i = min(e + 3, n); continue }
            if i + 1 < n, b[i + 1] == 0x3F { i = min((b.firstRange(of: Array("?>".utf8), from: i + 2) ?? n) + 2, n); continue }
            if i + 1 < n, b[i + 1] == 0x21 {
                // DOCTYPE, maybe with an internal subset
                var j = i + 2, depth = 0; while j < n { if b[j] == 0x5B { depth += 1 } else if b[j] == 0x5D { depth -= 1 } else if b[j] == 0x3E, depth <= 0 { break }; j += 1 }
                i = min(j + 1, n); continue
            }
            if i + 1 < n, b[i + 1] == 0x2F { var j = i + 2; while j < n, b[j] != 0x3E { j += 1 }; emit(.end(name: name(str((i + 2)..<j).trimmingCharacters(in: .whitespacesAndNewlines), isHTML), tag: i..<min(j + 1, n))); i = min(j + 1, n); continue }
            guard i + 1 < n, isNameStart(b[i + 1]) else { emit(.text(i..<(i + 1))); i += 1; continue }
            var j = i + 1; while j < n, !isSpace(b[j]), b[j] != 0x3E, b[j] != 0x2F { j += 1 }
            let tagName = name(str((i + 1)..<j), isHTML); var attrs: [(String, Range<Int>)] = [], closing = false
            while j < n, b[j] != 0x3E {
                if isSpace(b[j]) { j += 1; continue }
                if b[j] == 0x2F { closing = true; j += 1; continue }
                closing = false
                let ns = j; while j < n, !isSpace(b[j]), b[j] != 0x3D, b[j] != 0x3E, b[j] != 0x2F || isHTML { j += 1 }
                let an = name(str(ns..<j), isHTML); var k = j; while k < n, isSpace(b[k]) { k += 1 }
                guard k < n, b[k] == 0x3D else { if j == ns { j += 1 }; continue }
                k += 1; while k < n, isSpace(b[k]) { k += 1 }
                guard k < n else { j = k; break }
                if b[k] == 0x22 || b[k] == 0x27 { let q = b[k]; var e = k + 1; while e < n, b[e] != q { e += 1 }; attrs.append((an, (k + 1)..<e)); j = min(e + 1, n) }
                else { var e = k; while e < n, !isSpace(b[e]), b[e] != 0x3E { e += 1 }; attrs.append((an, k..<e)); j = e }
            }
            emit(.start(name: tagName, attributes: attrs, tag: i..<min(j + 1, n), selfClosing: closing)); i = min(j + 1, n)
            if isHTML, !closing, rawText.contains(tagName) { raw = tagName }
        }
    }
    private static func name(_ s: String, _ html: Bool) -> String { html ? s.lowercased() : s }
    private static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || (c >= 0x09 && c <= 0x0D) }
    private static func isNameStart(_ c: UInt8) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c >= 0x80 }
    enum Part { case keep, remove, unwrap }
    /// A copy without some elements: gone with everything inside, or only their tags.
    static func strip(_ data: Data, _ decide: (String) -> Part) -> Data {
        let b = [UInt8](data); var out: [UInt8] = [], from = 0, depth = 0, name = ""; out.reserveCapacity(b.count)
        scan(b, isHTML: false) { e in
            switch e {
            case .start(let n, _, let tag, let closed):
                if depth > 0 { if n == name, !closed { depth += 1 }; return }
                switch decide(local(n)) {
                case .keep: break
                case .unwrap: out += b[from..<tag.lowerBound]; from = tag.upperBound
                case .remove: out += b[from..<tag.lowerBound]; from = tag.upperBound; if !closed { depth = 1; name = n }
                }
            case .end(let n, let tag):
                if depth > 0 { if n == name { depth -= 1; if depth == 0 { from = tag.upperBound } }; return }
                if decide(local(n)) == .unwrap { out += b[from..<tag.lowerBound]; from = tag.upperBound }
            default: break
            }
        }
        // Not closed: better too much gone than something left, but then the file was broken before.
        if depth == 0 { out += b[from...] }; return Data(out)
    }
    /// The texts inside some elements, each once.
    static func texts(_ b: [UInt8], in names: Set<String>) -> [String] {
        var out: [String] = [], depth = 0, cur = ""
        scan(b, isHTML: false) { e in
            switch e {
            case .start(let n, _, _, let closed): if names.contains(local(n)), !closed { depth += 1 }
            case .end(let n, _): if names.contains(local(n)), depth > 0 { depth -= 1; if depth == 0 { out.append(cur.trimmingCharacters(in: .whitespacesAndNewlines)); cur = "" } }
            case .text(let r): if depth > 0 { cur += decode(b, r).0 }
            default: break
            }
        }
        return out
    }
    static func local(_ name: String) -> String { name.lastIndex(of: ":").map { String(name[name.index(after: $0)...]) } ?? name }

    private static let entities: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß", "eacute": "é", "egrave": "è", "agrave": "à", "aacute": "á", "acirc": "â", "ccedil": "ç", "ecirc": "ê", "euml": "ë", "iacute": "í", "icirc": "î", "iuml": "ï", "ntilde": "ñ", "oacute": "ó", "ocirc": "ô", "oslash": "ø", "aring": "å", "aelig": "æ", "uacute": "ú", "ucirc": "û", "ugrave": "ù", "igrave": "ì", "ograve": "ò", "Eacute": "É", "Ccedil": "Ç", "Oslash": "Ø", "Aring": "Å", "ndash": "–", "mdash": "—", "hellip": "…", "euro": "€", "copy": "©", "reg": "®", "bull": "•", "middot": "·", "laquo": "«", "raquo": "»", "bdquo": "„", "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "sect": "§", "deg": "°", "commat": "@", "period": ".", "num": "#"]

    static func decode(_ b: [UInt8], _ r: Range<Int>) -> (String, [Int32]?) {
        guard b[r].contains(0x26) else { return (b.withUnsafeBufferPointer { String(decoding: UnsafeBufferPointer(rebasing: $0[r]), as: UTF8.self) }, nil) }
        var out: [UInt16] = [], map: [Int32] = [], i = r.lowerBound
        func put(_ s: String, _ at: Int) { for u in s.utf16 { out.append(u); map.append(Int32(at - r.lowerBound)) } }
        while i < r.upperBound {
            if b[i] == 0x26, let semi = b[i..<min(i + 12, r.upperBound)].firstIndex(of: 0x3B) {
                let e = String(decoding: b[(i + 1)..<semi], as: UTF8.self); var s = entities[e]
                if e.hasPrefix("#") { let hex = e.dropFirst().first == "x" || e.dropFirst().first == "X"; s = (hex ? UInt32(e.dropFirst(2), radix: 16) : UInt32(e.dropFirst())).flatMap(UnicodeScalar.init).map { String(Character($0)) } }
                if let s { put(s, i); i = semi + 1; continue }
            }
            let c = b[i], n = c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4
            put(String(decoding: b[i..<min(i + n, r.upperBound)], as: UTF8.self), i); i += n
        }
        map.append(Int32(r.count)); return (String(decoding: out, as: UTF16.self), map)
    }
}

extension Array where Element == UInt8 {
    func starts(_ s: StaticString, at i: Int) -> Bool {
        let n = s.utf8CodeUnitCount; guard i + n <= count else { return false }
        return s.withUTF8Buffer { p in for k in 0..<n where self[i + k] != p[k] { return false }; return true }
    }
}

/// What a markup format means: which tags end a paragraph, which attributes people can read.
struct MarkupRules {
    enum AttributeRole { case skip, technical, value, prose, identifier, fileName }
    var isHTML = false
    /// Nil: every element ends the text. Otherwise only these do and the rest is joined (bold words, links).
    var blocks: Set<String>?
    var inline: Set<String> = []
    /// Nil: text counts anywhere. Otherwise only inside these elements.
    var textIn: Set<String>?
    var breaks: [String: String] = [:]
    var role: TextUnit.Role = .prose
    var flow = 0
    /// In a file full of values: elements that hold written text, and those that begin a new one.
    var written: Set<String> = [], sections: Set<String> = []
    /// Elements left out completely.
    var ignored: Set<String> = []
    var attribute: (_ element: String, _ attribute: String) -> AttributeRole = { _, _ in .value }

    static let xml = MarkupRules(role: .value, flow: -1, attribute: { _, a in a.hasPrefix("xmlns") || a == "schemaLocation" || a == "encoding" ? .skip : .value })
    /// Pages, Numbers and Keynote until 2013. Thousands of inner names such as `sfa:ID="SFTVectorStyle-0"` stand around a few words somebody typed.
    static let iWork = MarkupRules(inline: ["span", "link", "insertion-point", "selection-start", "selection-end", "bookmark", "page-start", "container-hint", "footnote-mark", "ghost-text"], breaks: ["br": "\n", "lnbr": "\n", "crbr": "\n", "pgbr": "\n", "contbr": "\n", "sectbr": "\n", "tab": "\t"],
                                   role: .value, flow: -1, written: ["p"], sections: ["text-storage", "text-body"], attribute: { e, a in
        if e == "data" || e == "profile-data" { return ["path", "displayname"].contains(a) ? .fileName : .technical } // the file of that name in the package gets the same new one
        return a.hasPrefix("xmlns") ? .skip : ["string", "s", "v", "val", "fs", "name", "workspace-name", "href", "author", "title", "description", "cell-date"].contains(a) ? .value : .technical
    })
    static let html = MarkupRules(isHTML: true, inline: ["a", "abbr", "b", "bdi", "bdo", "cite", "code", "data", "dfn", "em", "font", "i", "kbd", "mark", "q", "s", "samp", "small", "span", "strike", "strong", "sub", "sup", "time", "tt", "u", "var", "wbr", "ins", "del", "label", "o:p"],
                                  breaks: ["br": "\n"], role: .prose, flow: 0, attribute: { e, a in
        switch a {
        case "href", "src", "action", "content", "value", "placeholder", "alt", "title", "cite", "poster", "srcset", "label", "summary": .value
        case "class", "style", "rel", "type", "charset", "lang", "dir", "width", "height", "xmlns": .skip
        case "id", "name", "for": .technical
        default: a.hasPrefix("data-") || a.hasPrefix("aria-label") ? .value : .technical
        }
    })
}

/// XML, HTML, SVG, GPX, KML and everything built on them.
class MarkupFile: SplicedFile, @unchecked Sendable {
    init(_ buffer: TextBuffer, rules: MarkupRules) {
        super.init(); buffers = [buffer]; addMarkup(buffer: 0, rules: rules); findEmbeddedImages(buffer: 0)
    }
    override init() { super.init() }
    private var columns: [String: Int] = [:]
    var unitPlace: [Int: String] = [:]

    func column(_ key: String) -> Int { if let c = columns[key] { return c }; columns[key] = columns.count; return columns.count - 1 }

    /// Reads one markup buffer into units. `place` names it for the user, such as "Slide 3".
    func addMarkup(buffer index: Int, rules: MarkupRules, place: String? = nil, keyFor: ((_ path: [String], _ attributes: [String: String]) -> String?)? = nil) {
        let buffer = buffers[index], b = buffer.bytes
        var section = 0, waiting = "", path: [String] = [], builder = UnitBuilder(), builderKey: String?, attributesByDepth: [[String: String]] = [], ignoring = 0
        func flush() {
            defer { builder.reset(); builderKey = nil; waiting = "" }
            guard !builder.isEmpty, builder.text.contains(where: { !$0.isWhitespace }) else { return }
            let inScript = path.last == "script" || path.last == "style"
            let isWritten = !rules.written.isEmpty && path.contains { rules.written.contains(Markup.local($0)) }
            var u = isWritten ? TextUnit(builder.text, flow: index * 10_000 + section) : TextUnit(builder.text, role: inScript ? .code : rules.role == .value ? TextUnit.valueRole(builder.text) : rules.role, key: builderKey, flow: rules.flow, column: rules.role == .value ? builderKey.map(column) : nil)
            if rules.role == .value, !isWritten, Double(u.text) != nil { u.isNumber = true }
            if let place { unitPlace[units.count] = place }
            add(u, UnitSource(buffer: index, segments: builder.segments, escape: inScript ? .none : .xml))
        }
        func isBlock(_ name: String) -> Bool { let l = Markup.local(name); return rules.blocks?.contains(l) ?? !rules.inline.contains(rules.isHTML ? name : l) }
        func key() -> String? { keyFor?(path, attributesByDepth.last ?? [:]) ?? (path.isEmpty ? nil : path.suffix(3).map(Markup.local).joined(separator: ".")) }
        let void: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]
        Markup.scan(b, isHTML: rules.isHTML) { event in
            switch event {
            case .start(let name, let attributes, _, let selfClosing):
                let local = Markup.local(name)
                if ignoring > 0 { if !selfClosing { ignoring += 1 }; return }
                if rules.ignored.contains(local) { if !selfClosing { ignoring = 1 }; return }
                if let v = rules.breaks[local] { if !builder.isEmpty { if rules.written.isEmpty { builder.appendVirtual(v) } else { waiting += v } } } else if isBlock(name) { flush() }
                if rules.sections.contains(local) { section += 1 }
                var values: [String: String] = [:]
                for (an, r) in attributes where !r.isEmpty {
                    let role = rules.attribute(local, Markup.local(an)); if role == .skip { continue }
                    let (text, map) = Markup.decode(b, r); values[Markup.local(an)] = text
                    if text.hasPrefix("data:image/") { continue }
                    let k = Self.attributeKey(element: local, attribute: Markup.local(an), all: attributes.map { (Markup.local($0.name), $0.value) }, b)
                    let unitRole: TextUnit.Role = switch role { case .technical: .technical; case .prose: .prose; case .identifier: .identifier; case .fileName: .fileName; default: TextUnit.valueRole(text) }
                    if let place { unitPlace[units.count] = place }
                    var unit = TextUnit(text, role: unitRole, key: k, flow: -1, column: unitRole == .value ? column(k) : nil)
                    unit.isNumber = unitRole == .value && Double(text) != nil
                    add(unit, UnitSource(buffer: index, segments: [Segment(start: 0, count: text.utf16.count, raw: r.lowerBound, rawEnd: r.upperBound, map: map)], escape: .xml))
                }
                if !selfClosing, !(rules.isHTML && void.contains(name)) { path.append(name); attributesByDepth.append(values) }
            case .end(let name, _):
                if ignoring > 0 { ignoring -= 1; return }
                if isBlock(name), rules.breaks[Markup.local(name)] == nil { flush() }
                if let at = path.lastIndex(of: name) { path.removeSubrange(at...); attributesByDepth.removeSubrange(at...) }
            case .text(let r), .cdata(let r):
                guard ignoring == 0, rules.textIn == nil || path.last.map({ rules.textIn!.contains(Markup.local($0)) }) ?? false else { return }
                let isScript = rules.isHTML && (path.last == "script" || path.last == "style")
                var (text, map) = Markup.decode(b, r); if isScript { text = buffer.string(r); map = nil }
                if builder.isEmpty { guard text.contains(where: { !$0.isWhitespace }) else { return }; builderKey = key() }
                // In Pages every paragraph ends with a line break of its own.
                if !waiting.isEmpty { builder.appendVirtual(waiting); waiting = "" }
                builder.append(text, raw: r, map: map)
                if isScript { flush() }
            case .comment(let r, _):
                let s = buffer.string(r); guard s.contains(where: { !$0.isWhitespace }) else { return }
                if let place { unitPlace[units.count] = place }
                add(TextUnit(s, role: .prose, flow: -1), UnitSource(buffer: index, segments: [Segment(start: 0, count: s.utf16.count, raw: r.lowerBound, rawEnd: r.upperBound)], escape: .none))
            }
        }
        flush()
    }

    /// `<meta name="author" content="…">` and `<add key="user" value="…"/>`: the neighbour names the value.
    private static func attributeKey(element: String, attribute: String, all: [(String, Range<Int>)], _ b: [UInt8]) -> String {
        if ["content", "value", "val"].contains(attribute.lowercased()), let n = all.first(where: { ["name", "key", "property", "itemprop", "http-equiv", "id"].contains($0.0.lowercased()) }) {
            return "\(element).\(Markup.decode(b, n.1).0)"
        }
        return "\(element).\(attribute)"
    }

    override func location(unit: Int) -> String? { unitPlace[unit] ?? units[unit].key }
}
