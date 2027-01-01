import Foundation

/// Email files. The message is taken apart and put together again, so delivery traces, IDs and other headers
/// nobody sees don't survive by accident.
final class MailFile: OpenFile, @unchecked Sendable {
    fileprivate enum Body { case text(units: Range<Int>, isHTML: Bool, markup: MarkupFile?), attachment(child: Int), multipart([Part]) }
    fileprivate struct Header { var name: String; var units: Range<Int>?; var value: String }
    fileprivate final class Part { var headers: [Header] = []; var type = "text/plain"; var parameters: [String: String] = [:]; var disposition = ""; var fileName: String?; var nameUnit: Int?; var body: Body = .multipart([]); var isPacked = false }
    private var messages: [Part] = []
    var newExtension: String?
    private var isBox = false
    private var plainSources: [Int: (part: ObjectIdentifier, line: Int)] = [:]
    /// Units of HTML bodies live in a MarkupFile of their own; this maps ours onto theirs.
    private var markupUnits: [Int: (file: MarkupFile, unit: Int)] = [:]
    private var bodyLines: [ObjectIdentifier: [Int]] = [:]
    private var removable: [Int: String] = [:]     // metadata index → header name
    private var flowCount = 0

    /// Headers a reader needs. All others are traces.
    private static let visible: Set<String> = ["from", "to", "cc", "bcc", "reply-to", "subject", "date", "sender", "organization"]
    private static let structural: Set<String> = ["mime-version", "content-type", "content-transfer-encoding", "content-disposition", "content-id", "content-description"]

    init(_ buffer: TextBuffer, ext: String) {
        super.init()
        var bytes = buffer.bytes
        if ext == "emlx", let nl = bytes.firstIndex(of: 0x0A), let n = Int(String(decoding: bytes[0..<nl], as: UTF8.self).trimmingCharacters(in: .whitespaces)) { bytes = Array(bytes[(nl + 1)..<min(nl + 1 + n, bytes.count)]) }
        if bytes.starts("From ", at: 0) {
            isBox = true; var start = 0, i = 0
            func close(_ end: Int) { if end > start, let nl = bytes[start..<end].firstIndex(of: 0x0A) { messages.append(parse(Array(bytes[(nl + 1)..<end]), top: true)) } }
            while i < bytes.count { if i > start, bytes[i - 1] == 0x0A, bytes.starts("From ", at: i) { close(i); start = i }; i += 1 }
            close(bytes.count)
        } else { messages = [parse(bytes, top: true)] }
    }

    /// A message that comes from another format (Outlook).
    init(headers: [(String, String)], text: String?, html: String?, attachments: [(String, Data)]) {
        super.init(); let top = Part()
        for (n, v) in headers where !v.isEmpty { addHeader(n, v, to: top) }
        var parts: [Part] = []
        if let text, html == nil || text.contains(where: { !$0.isWhitespace }) { let p = Part(); setText(text, isHTML: false, on: p); parts.append(p) }
        if let html { let p = Part(); p.type = "text/html"; setText(html, isHTML: true, on: p); parts.append(p) }
        if parts.count == 2 { let alternative = Part(); alternative.type = "multipart/alternative"; alternative.body = .multipart(parts); parts = [alternative] }
        for (name, data) in attachments { let p = Part(); p.type = "application/octet-stream"; p.disposition = "attachment"; attach(name: name, data, to: p); parts.append(p) }
        if parts.count == 1 { top.type = parts[0].type; top.body = parts[0].body; if let l = bodyLines[ObjectIdentifier(parts[0])] { bodyLines[ObjectIdentifier(top)] = l }; keep.append(parts[0]) } else { top.type = "multipart/mixed"; top.body = .multipart(parts) }
        messages = [top]
    }
    private var keep: [Part] = []

    // MARK: Reading

    private func parse(_ b: [UInt8], top: Bool) -> Part {
        let part = Part(); var i = 0, lines: [(String, String)] = []
        while i < b.count {
            var e = i; while e < b.count, b[e] != 0x0A { e += 1 }
            let line = String(decoding: b[i..<(e > i && b[e - 1] == 0x0D ? e - 1 : e)], as: UTF8.self); i = min(e + 1, b.count)
            if line.isEmpty { break }
            if line.first == " " || line.first == "\t", !lines.isEmpty { lines[lines.count - 1].1 += " " + line.trimmingCharacters(in: .whitespaces) }
            else if let c = line.firstIndex(of: ":") { lines.append((String(line[..<c]), line[line.index(after: c)...].trimmingCharacters(in: .whitespaces))) }
        }
        var transfer = "7bit"
        for (n, v) in lines {
            switch n.lowercased() {
            case "content-type": let p = Self.parameters(v); part.type = p.0; part.parameters = p.1
            case "content-transfer-encoding": transfer = v.lowercased().trimmingCharacters(in: .whitespaces)
            case "content-disposition": let p = Self.parameters(v); part.disposition = p.0; part.fileName = p.1["filename"]
            case "content-id": part.headers.append(Header(name: n, value: v))
            case let l where Self.structural.contains(l): break
            case let l where Self.visible.contains(l) && top: addHeader(n, Self.decodeWords(v), to: part)
            default: if top { removable[metadata.count] = n; metadata.append(MetadataItem(n, Self.decodeWords(v))); part.headers.append(Header(name: n, value: v)) }
            }
        }
        let body = Array(b[i...])
        if part.type.hasPrefix("multipart/"), let boundary = part.parameters["boundary"] {
            var parts: [Part] = [], start: Int?, at = 0; let mark = Array("--\(boundary)".utf8)
            while let hit = body.firstRange(of: mark, from: at) {
                guard hit == 0 || body[hit - 1] == 0x0A else { at = hit + 1; continue }
                if let s = start { var e = hit; if e > s, body[e - 1] == 0x0A { e -= 1 }; if e > s, body[e - 1] == 0x0D { e -= 1 }; parts.append(parse(Array(body[s..<max(e, s)]), top: false)) }
                var n = hit + mark.count; if body.starts("--", at: n) { start = nil; break }
                while n < body.count, body[n] != 0x0A { n += 1 }; start = n + 1; at = min(n + 1, body.count)
            }
            if let s = start, s < body.count { parts.append(parse(Array(body[s...]), top: false)) }
            part.body = .multipart(parts); return part
        }
        part.isPacked = transfer == "base64"
        let raw: Data = switch transfer { case "base64": Data(base64Encoded: Data(body), options: .ignoreUnknownCharacters) ?? Data(); case "quoted-printable": Self.quoted(body); default: Data(body) }
        let name = part.fileName ?? part.parameters["name"]
        if part.type == "message/rfc822" { attach(name: name.map(Self.decodeWords) ?? "Message.eml", raw, to: part) }
        else if part.type.hasPrefix("text/"), !part.disposition.hasPrefix("attachment"), part.type == "text/plain" || part.type == "text/html" {
            let charset = part.parameters["charset"] ?? "utf-8", cf = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            let enc = cf == kCFStringEncodingInvalidId ? String.Encoding.utf8 : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            setText(String(data: raw, encoding: enc) ?? String(decoding: raw, as: UTF8.self), isHTML: part.type == "text/html", on: part)
        } else { attach(name: name.map(Self.decodeWords) ?? "\(L("Attachment", "Anhang")) \(children.count + 1).\(Self.ext(part.type))", raw, to: part) }
        return part
    }
    private static func ext(_ mime: String) -> String { ["image/jpeg": "jpg", "image/png": "png", "image/gif": "gif", "application/pdf": "pdf", "text/calendar": "ics", "text/csv": "csv", "text/vcard": "vcf"][mime] ?? "bin" }

    private func addHeader(_ name: String, _ value: String, to part: Part) {
        let isPeople = ["from", "to", "cc", "bcc", "reply-to", "sender"].contains(name.lowercased()), start = units.count
        if isPeople {
            // "Anna Falk <anna@firma.de>, Ben <ben@firma.de>": names and addresses one by one.
            for piece in Self.people(value) { var u = TextUnit(piece.0, role: .value, key: piece.1 ? "display name" : "email", flow: -1); u.isNumber = false; units.append(u) }
        } else { units.append(TextUnit(value, role: name.lowercased() == "subject" ? .prose : .value, key: name.lowercased() == "subject" ? nil : name, flow: -1)) }
        part.headers.append(Header(name: name, units: start..<units.count, value: value))
    }
    /// (text, is it a name) in order; the rest is rebuilt when writing.
    private static func people(_ s: String) -> [(String, Bool)] {
        var out: [(String, Bool)] = [], q = false, cur = "", list: [String] = []
        for c in s { if c == "\"" { q.toggle() }; if c == ",", !q { list.append(cur); cur = "" } else { cur.append(c) } }; list.append(cur)
        for entry in list {
            let e = entry.trimmingCharacters(in: .whitespaces); if e.isEmpty { continue }
            if let a = e.lastIndex(of: "<"), let z = e.lastIndex(of: ">"), a < z { let n = e[..<a].trimmingCharacters(in: CharacterSet(charactersIn: " \"'")); if !n.isEmpty { out.append((n, true)) } else { out.append(("", true)) }; out.append((String(e[e.index(after: a)..<z]), false)) }
            else { out.append(("", true)); out.append((e, false)) }
        }
        return out
    }

    private func setText(_ s: String, isHTML: Bool, on part: Part) {
        let start = units.count; flowCount += 1
        if isHTML {
            let m = MarkupFile(TextBuffer(utf8: Array(s.utf8)), rules: .html)
            for (i, u) in m.units.enumerated() { var c = u; if c.flow >= 0 { c.flow = flowCount * 10 }; markupUnits[units.count] = (m, i); units.append(c) }
            for slot in m.embedded { htmlImages.append((m, slot.child, children.count)); children.append(m.children[slot.child]) }
            part.body = .text(units: start..<units.count, isHTML: true, markup: m)
        } else {
            for l in s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") { units.append(TextUnit(l, role: .prose, flow: flowCount * 10)) }
            part.body = .text(units: start..<units.count, isHTML: false, markup: nil)
        }
    }
    private var htmlImages: [(MarkupFile, Int, Int)] = []

    private func attach(name: String, _ data: Data, to part: Part) {
        part.nameUnit = units.count; units.append(TextUnit(name, role: .fileName, flow: -1)); part.fileName = name
        part.body = .attachment(child: children.count); children.append(ChildFile(name: name, data: data))
    }

    private static func parameters(_ v: String) -> (String, [String: String]) {
        var out: [String: String] = [:], parts: [String] = [], q = false, cur = ""
        for c in v { if c == "\"" { q.toggle() } else if c == ";", !q { parts.append(cur); cur = "" } else { cur.append(c) } }; parts.append(cur)
        for p in parts.dropFirst() { let kv = p.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }; if kv.count == 2 {
            var k = kv[0].lowercased(), val = kv[1]
            if let star = k.firstIndex(of: "*") { k = String(k[..<star]); if let r = val.range(of: "''") { val = String(val[r.upperBound...]) }; val = (out[k] ?? "") + (val.removingPercentEncoding ?? val) }
            out[k] = val } }
        return (parts[0].trimmingCharacters(in: .whitespaces).lowercased(), out)
    }
    static func quoted(_ b: [UInt8]) -> Data {
        var out = Data(), i = 0
        while i < b.count {
            if b[i] == 0x3D { if i + 1 < b.count, b[i + 1] == 0x0A { i += 2; continue }; if i + 2 < b.count, b[i + 1] == 0x0D { i += 3; continue }
                if i + 2 < b.count, let v = UInt8(String(decoding: b[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) { out.append(v); i += 3; continue } }
            out.append(b[i]); i += 1
        }
        return out
    }
    static func decodeWords(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        let re = try! NSRegularExpression(pattern: "=\\?([^?]+)\\?([bBqQ])\\?([^?]*)\\?=(?:\\s+(?==\\?))?"), ns = s as NSString; var out = "", at = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at)); at = m.range.location + m.range.length
            let cf = CFStringConvertIANACharSetNameToEncoding(ns.substring(with: m.range(at: 1)) as CFString), enc = cf == kCFStringEncodingInvalidId ? String.Encoding.utf8 : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf)), text = ns.substring(with: m.range(at: 3))
            let d = ns.substring(with: m.range(at: 2)).lowercased() == "b" ? Data(base64Encoded: text, options: .ignoreUnknownCharacters) ?? Data() : quoted(Array(text.replacingOccurrences(of: "_", with: " ").utf8))
            out += String(data: d, encoding: enc) ?? String(decoding: d, as: UTF8.self)
        }
        return out + ns.substring(from: at)
    }

    // MARK: Writing

    private func text(_ unit: Int, _ edits: Edits) -> String {
        guard let list = edits.texts[unit] else { return units[unit].text }
        let s = (units[unit].text as NSString).mutableCopy() as! NSMutableString
        for e in list.sorted(by: { $0.range.location > $1.range.location }) { s.replaceCharacters(in: e.range, with: e.replacement) }
        return s as String
    }
    private static func word(_ s: String) -> String { s.allSatisfy { $0.isASCII && $0 != "\n" } ? s : "=?utf-8?B?\(Data(s.utf8).base64EncodedString())?=" }

    private func render(_ p: Part, top: Bool, _ edits: Edits) async throws -> String {
        var out = ""; let dropped = Set(edits.metadata.compactMap { removable[$0]?.lowercased() })
        for h in p.headers {
            if h.units == nil { if h.name.lowercased() == "content-id" || !dropped.contains(h.name.lowercased()) { out += "\(h.name): \(h.value)\r\n" }; continue }
            let r = h.units!
            if ["from", "to", "cc", "bcc", "reply-to", "sender"].contains(h.name.lowercased()) {
                var list: [String] = []
                for i in stride(from: r.lowerBound, to: r.upperBound - 1, by: 2) { let n = text(i, edits), a = text(i + 1, edits); list.append(n.isEmpty ? a : "\(n.allSatisfy(\.isASCII) ? "\"\(n.replacingOccurrences(of: "\"", with: ""))\"" : Self.word(n)) <\(a)>") }
                out += "\(h.name): \(list.joined(separator: ",\r\n "))\r\n"
            } else { out += "\(h.name): \(Self.word(text(r.lowerBound, edits)))\r\n" }
        }
        if top { out += "MIME-Version: 1.0\r\n" }
        func base64(_ d: Data) -> String { d.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]) }
        switch p.body {
        case .multipart(let parts):
            let boundary = "part-\(UUID().uuidString.prefix(12))"; out += "Content-Type: \(p.type); boundary=\"\(boundary)\"\r\n\r\n"
            for c in parts { out += "--\(boundary)\r\n" + (try await render(c, top: false, edits)) + "\r\n" }
            out += "--\(boundary)--\r\n"
        case .text(let r, let isHTML, let markup):
            var data: Data
            if let markup {
                var inner = Edits(); for i in r { if let e = edits.texts[i], let m = markupUnits[i] { inner.texts[m.unit] = e } }
                for (file, childIn, childOut) in htmlImages where file === markup { inner.children[childIn] = edits.children[childOut] }
                data = try await markup.write(inner).data()
            } else { data = Data(r.map { text($0, edits) }.joined(separator: "\r\n").utf8) }
            if data.isEmpty { data = Data("\r\n".utf8) }
            // A text that could be read in the original stays readable; lines over 998 bytes aren't allowed in a mail.
            let plain = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
            let isPacked = p.isPacked || plain.contains("\0") || plain.components(separatedBy: "\r\n").contains { $0.utf8.count > 990 || isBox && $0.hasPrefix("From ") }
            out += "Content-Type: \(isHTML ? "text/html" : "text/plain"); charset=utf-8\r\nContent-Transfer-Encoding: \(isPacked ? "base64" : plain.allSatisfy(\.isASCII) ? "7bit" : "8bit")\r\n\r\n\(isPacked ? base64(data) : plain)\r\n"
        case .attachment(let child):
            var name = p.nameUnit.map { text($0, edits) } ?? "file"; if let e = edits.children[child]?.newExtension { name = (name as NSString).deletingPathExtension + "." + e }
            let data = try edits.children[child]?.data() ?? children[child].data, disposition = p.disposition.isEmpty ? "attachment" : p.disposition
            let encoded = name.allSatisfy(\.isASCII) ? "filename=\"\(name)\"" : "filename*=UTF-8''\(name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "file")"
            if p.type == "message/rfc822" { out += "Content-Type: message/rfc822\r\nContent-Disposition: attachment; \(encoded)\r\n\r\n\(String(decoding: data, as: UTF8.self))\r\n" }
            else { out += "Content-Type: \(p.type)\r\nContent-Disposition: \(disposition); \(encoded)\r\nContent-Transfer-Encoding: base64\r\n\r\n\(base64(data))\r\n" }
        }
        return out
    }

    override func write(_ edits: Edits) async throws -> FileOutput {
        var out = ""
        for m in messages { if isBox { out += "From MAILER-DAEMON Thu Jan  1 00:00:00 1970\n" }; let s = try await render(m, top: true, edits); out += isBox ? s.replacingOccurrences(of: "\r\n", with: "\n") + "\n" : s }
        return FileOutput(Data(out.utf8), newExtension: newExtension)
    }
}

/// Contacts (vCard), calendars (iCalendar) and LDIF: `NAME;PARAMETERS:VALUE`, long lines folded.
final class CardFile: SplicedFile, @unchecked Sendable {
    private static let keys: [String: String] = ["FN": "full name", "N": "full name", "NICKNAME": "nickname", "EMAIL": "email", "TEL": "phone", "ADR": "address", "LABEL": "address", "ORG": "company", "BDAY": "birthday", "ANNIVERSARY": "birthday", "URL": "website", "GEO": "coordinates", "IMPP": "username", "X-SOCIALPROFILE": "website", "ORGANIZER": "email", "ATTENDEE": "email", "CONTACT": "contact person", "LOCATION": "address", "UID": "uuid", "RELATED": "full name", "X-ABRELATEDNAMES": "full name", "CN": "full name", "SN": "last name", "GIVENNAME": "first name", "MAIL": "email", "TELEPHONENUMBER": "phone", "MOBILE": "mobile", "UID;LDAP": "username", "STREET": "street", "POSTALADDRESS": "address", "O": "company", "USERPASSWORD": "password", "L": "city", "DN": "full name", "HOMEPHONE": "phone", "X-WR-CALNAME": "calendar", "X-WR-RELCALID": "uuid"]
    init(_ buffer: TextBuffer) {
        super.init(); buffers = [buffer]; let b = buffer.bytes; var i = 0
        while i < b.count {
            // One logical line, unfolded.
            var pieces: [Range<Int>] = [], start = i
            while true {
                var e = start; while e < b.count, b[e] != 0x0A { e += 1 }
                pieces.append(start..<(e > start && b[e - 1] == 0x0D ? e - 1 : e)); i = min(e + 1, b.count)
                if i < b.count, b[i] == 0x20 || b[i] == 0x09 { start = i + 1 } else { break }
            }
            let whole = pieces.map { buffer.string($0) }.joined(); var q = false, colon: String.Index?
            for k in whole.indices { if whole[k] == "\"" { q.toggle() } else if whole[k] == ":", !q { colon = k; break } }
            guard let colon else { continue }
            let head = String(whole[..<colon]), headCount = head.utf8.count + 1; var name = head.split(separator: ";").first.map(String.init)?.uppercased() ?? ""
            if let dot = name.firstIndex(of: "."), name.hasPrefix("ITEM") { name = String(name[name.index(after: dot)...]) }
            if ["BEGIN", "END", "VERSION", "PRODID", "CALSCALE", "METHOD", "DTSTART", "DTEND", "DTSTAMP", "RRULE", "TZID", "TZOFFSETFROM", "TZOFFSETTO", "SEQUENCE", "TRANSP", "STATUS", "OBJECTCLASS", "REV"].contains(name) { continue }
            let line = pieces[0].lowerBound..<i
            if ["PHOTO", "LOGO", "KEY", "SOUND", "JPEGPHOTO"].contains(name) {
                metadataSplices[metadata.count] = [(0, Splice(range: line, bytes: []))]; metadata.append(MetadataItem(L("Contact picture", "Kontaktbild"), "\(whole.utf8.count / 1024) kB")); continue
            }
            // Quoted names in parameters: ATTENDEE;CN="Anna Falk":mailto:…
            if let r = head.range(of: "CN=", options: .caseInsensitive) {
                var v = head[r.upperBound...]; var lead = head[..<r.upperBound].utf8.count
                if v.first == "\"" { v = v.dropFirst().prefix { $0 != "\"" }; lead += 1 } else { v = v.prefix { $0 != ";" } }
                addPiece(String(v), offset: lead, pieces, key: "full name", escape: .none)
            }
            let value = String(whole[whole.index(after: colon)...]); guard !value.isEmpty else { continue }
            let key = Self.keys[name] ?? name.lowercased(), isText = ["SUMMARY", "DESCRIPTION", "NOTE", "COMMENT", "X-ALT-DESC"].contains(name)
            if isText || !value.contains(";") || name == "ADR" || name == "GEO" { addPiece(value, offset: headCount, pieces, key: isText ? nil : key, escape: .ical, prose: isText) }
            else { var at = headCount; for part in value.split(separator: ";", omittingEmptySubsequences: false) { if !part.isEmpty { addPiece(String(part), offset: at, pieces, key: key, escape: .ical) }; at += part.utf8.count + 1 } }
        }
    }
    /// Maps part of an unfolded line back to its folded pieces.
    private func addPiece(_ s: String, offset: Int, _ pieces: [Range<Int>], key: String?, escape: Escape, prose: Bool = false) {
        var builder = UnitBuilder(), seen = 0; let end = offset + s.utf8.count
        for p in pieces { let a = max(offset, seen), z = min(end, seen + p.count); if z > a { let r = (p.lowerBound + a - seen)..<(p.lowerBound + z - seen); builder.append(buffers[0].string(r), raw: r) }; seen += p.count }
        guard !builder.isEmpty else { return }
        add(TextUnit(builder.text, role: prose ? .prose : .value, key: key, flow: -1), UnitSource(buffer: 0, segments: builder.segments, escape: escape))
    }
}

/// Database dumps: the column list of an INSERT names the values.
final class SQLFile: SplicedFile, @unchecked Sendable {
    init(_ buffer: TextBuffer) {
        super.init(); buffers = [buffer]; let b = buffer.bytes; var i = 0, columns: [String] = [], tableColumns: [String: [String]] = [:], ids: [String: Int] = [:]
        func column(_ k: String) -> Int { if let c = ids[k] { return c }; ids[k] = ids.count; return ids.count - 1 }
        func unit(_ s: String, _ r: Range<Int>, map: [Int32]? = nil, key: String?, escape: Escape, role: TextUnit.Role, number: Bool = false) {
            guard !r.isEmpty else { return }
            var u = TextUnit(s, role: role == .value ? TextUnit.valueRole(s) : role, key: key, flow: -1, column: key.map(column)); u.isNumber = number
            add(u, UnitSource(buffer: 0, segments: [Segment(start: 0, count: s.utf16.count, raw: r.lowerBound, rawEnd: r.upperBound, map: map)], escape: escape))
        }
        func words(_ s: String) -> [String] { s.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \n\r\t`\"[]")) } }
        let statement = try! NSRegularExpression(pattern: "^\\s*(?:(INSERT|REPLACE)\\s+(?:IGNORE\\s+|OR\\s+\\w+\\s+)?INTO\\s+([^\\s(]+)\\s*(?:\\(([^)]*)\\))?\\s*VALUES|COPY\\s+([^\\s(]+)\\s*\\(([^)]*)\\)\\s+FROM\\s+stdin|CREATE\\s+TABLE\\s+(?:IF\\s+NOT\\s+EXISTS\\s+)?([^\\s(]+)\\s*\\()", options: [.caseInsensitive])
        var atStart = true
        while i < b.count {
            if atStart {
                atStart = false; let head = buffer.string(i..<min(i + 6000, b.count).alignedToCharacter(b)), ns = head as NSString
                columns = []
                if let m = statement.firstMatch(in: head, range: NSRange(location: 0, length: ns.length)) {
                    func g(_ k: Int) -> String? { m.range(at: k).location == NSNotFound ? nil : ns.substring(with: m.range(at: k)) }
                    func table(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: "`\"[]")).lowercased() }
                    let used = ns.substring(to: m.range.length).utf8.count
                    if g(1) != nil { columns = g(3).map(words) ?? tableColumns[table(g(2)!)] ?? []; i += used; values(); continue }
                    if let list = g(5) { columns = words(list); i += used; while i < b.count, b[i] != 0x0A { i += 1 }; i += 1; copy(); atStart = true; continue }
                    if let t = g(6) { let body = head[Range(NSRange(location: m.range.length, length: ns.length - m.range.length), in: head)!]; var list: [String] = [], depth = 0, cur = ""; for c in body { if c == "(" { depth += 1 } else if c == ")" { depth -= 1; if depth < 0 { break } } else if c == ",", depth == 0 { list.append(cur); cur = ""; continue }; cur.append(c) }; list.append(cur)
                        tableColumns[table(t)] = list.compactMap { $0.split(whereSeparator: \.isWhitespace).first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "`\"[]")) } }.filter { !["PRIMARY", "KEY", "UNIQUE", "CONSTRAINT", "INDEX", "FOREIGN", "CHECK"].contains($0.uppercased()) } }
                }
            }
            switch b[i] {
            case 0x3B: atStart = true; i += 1
            case 0x27: i = string(from: i, key: nil)
            case 0x2D where b.starts("--", at: i): var e = i; while e < b.count, b[e] != 0x0A { e += 1 }; unit(buffer.string(i..<e), i..<e, key: nil, escape: .iniLine, role: .prose); i = e; if columns.isEmpty { atStart = true }
            default: i += 1
            }
        }
        func string(from: Int, key: String?) -> Int {
            var e = from + 1, map: [Int32] = [], out: [UInt8] = [], escaped = false
            while e < b.count { if b[e] == 0x27 { if e + 1 < b.count, b[e + 1] == 0x27 { escaped = true; e += 2; continue }; break }; if b[e] == 0x5C, e + 1 < b.count { escaped = true; e += 2; continue }; e += 1 }
            let r = (from + 1)..<min(e, b.count)
            if escaped {
                var k = r.lowerBound; while k < r.upperBound { let two = k + 1 < r.upperBound && (b[k] == 0x5C || b[k] == 0x27 && b[k + 1] == 0x27); let at = Int32(k - r.lowerBound); if two { let c = b[k + 1]; out.append(b[k] == 0x5C && c == 0x6E ? 0x0A : c); map.append(at); k += 2 } else { let n = b[k] < 0x80 ? 1 : b[k] < 0xE0 ? 2 : b[k] < 0xF0 ? 3 : 4; out += b[k..<min(k + n, r.upperBound)]; map.append(at); if n == 4 { map.append(at) }; k += n } }
                map.append(Int32(r.count))
            }
            unit(escaped ? String(decoding: out, as: UTF8.self) : buffer.string(r), r, map: escaped ? map : nil, key: key, escape: .sql, role: .value); return min(e + 1, b.count)
        }
        func values() {
            var index = 0, depth = 0
            while i < b.count, b[i] != 0x3B {
                let key = index < columns.count ? columns[index] : nil
                switch b[i] {
                case 0x28: if depth == 0 { index = 0 }; depth += 1; i += 1
                case 0x29: depth -= 1; i += 1
                case 0x2C: if depth == 1 { index += 1 }; i += 1
                case 0x27: i = string(from: i, key: key)
                case 0x2D, 0x30...0x39:
                    var e = i + 1; while e < b.count, b[e] == 0x2E || (b[e] >= 0x30 && b[e] <= 0x39) { e += 1 }
                    unit(buffer.string(i..<e), i..<e, key: key, escape: .none, role: .value, number: true); i = e
                default: i += 1
                }
            }
        }
        func copy() {
            while i < b.count, !b.starts("\\.", at: i) {
                var c = 0, s = i
                while i < b.count, b[i] != 0x0A { if b[i] == 0x09 { field(s..<i, c); c += 1; s = i + 1 }; i += 1 }
                field(s..<i, c); i += 1
            }
            while i < b.count, b[i] != 0x0A { i += 1 }
        }
        func field(_ r: Range<Int>, _ c: Int) { let s = buffer.string(r); if s != "\\N" { unit(s, r, key: c < columns.count ? columns[c] : nil, escape: .iniLine, role: .value) } }
    }
    override func location(unit: Int) -> String? { units[unit].key }
}
private extension Int { func alignedToCharacter(_ b: [UInt8]) -> Int { var i = self; while i < b.count, i > 0, b[i] & 0xC0 == 0x80 { i -= 1 }; return i } }

/// Rich text. Works on the tokens, so the formatting stays untouched.
final class RTFFile: SplicedFile, @unchecked Sendable {
    init(_ data: Data) {
        super.init(); let b = [UInt8](data); buffers = [TextBuffer(utf8: b)]
        // RTF is ASCII; bytes above 127 only occur in old files and are read as Windows text.
        var i = 0, depth = 0, skip: Int?, units16: [UInt16] = [], pieces: [(Int, Int)] = [], unicodeSkip = 1, skipStack: [Int] = [1]
        var infoStart: (depth: Int, at: Int)?, picture: (depth: Int, at: Int, kind: String)?
        func flush() {
            defer { units16 = []; pieces = [] }
            guard !units16.isEmpty else { return }
            let text = String(decoding: units16, as: UTF16.self); guard text.contains(where: { !$0.isWhitespace }) else { return }
            // One segment per character keeps formatting codes between letters alive.
            var segments: [Segment] = [], start = 0
            while start < pieces.count {
                var end = start + 1; while end < pieces.count, pieces[end].0 == pieces[end - 1].1 { end += 1 }
                var map = pieces[start..<end].map { Int32($0.0 - pieces[start].0) }; map.append(Int32(pieces[end - 1].1 - pieces[start].0))
                segments.append(Segment(start: start, count: end - start, raw: pieces[start].0, rawEnd: pieces[end - 1].1, map: map)); start = end
            }
            add(TextUnit(text, role: .prose), UnitSource(buffer: 0, segments: segments, escape: .rtf))
        }
        // Groups marked with "\\*" hold comments' authors, link targets, bookmarks and settings. Their text is read on its own, so it doesn't cut a name in the middle of a line.
        var aside: [(depth: Int, units: [UInt16], pieces: [(Int, Int)])] = [], object: (depth: Int, at: Int)?
        let technical: Set<String> = ["listtable", "listoverridetable", "rsidtbl", "generator", "themedata", "colorschememapping", "latentstyles", "datastore", "xmlnstbl", "panose", "falt", "mmathPr", "wgrffmtfilter", "blipuid", "picprop", "shppict", "nonshppict", "objclass", "listpicture", "pgdsctbl", "ftnsep", "ftnsepc", "aftnsep", "aftnsepc", "fontemb", "fontfile", "pn", "pnseclvl", "cs", "ts", "tsrowd", "ds", "pnpict", "oleclsid", "passwordhash", "expandedcolortbl", "htmltag", "mhtmltag", "template"]
        // Comments and what was deleted while changes were tracked.
        var starts: [Int] = [], note: (depth: Int, at: Int, word: String)?, commented: [Splice] = [], changed: [Splice] = [], said: [String] = [], isGone = false, goneStack: [Bool] = [], gone: [Range<Int>] = [], goneText: [[UInt16]] = [], hasChanges = false
        func put(_ u: UInt16, _ a: Int, _ z: Int) {
            guard skip == nil else { return }; units16.append(u); pieces.append((a, z))
            if isGone, note == nil, a < z { if let l = gone.last, l.upperBound == a { gone[gone.count - 1] = l.lowerBound..<z; goneText[gone.count - 1].append(u) } else { gone.append(a..<z); goneText.append([u]) } }
        }
        while i < b.count {
            switch b[i] {
            case 0x7B: depth += 1; skipStack.append(unicodeSkip); starts.append(i); goneStack.append(isGone); i += 1
            case 0x7D:
                if let s = infoStart, s.depth == depth { let text = String(decoding: b[s.at..<i], as: UTF8.self); metadataSplices[metadata.count] = [(0, Splice(range: s.at..<i, bytes: []))]; metadata.append(MetadataItem(L("Document details", "Dokumentangaben"), Self.plain(text))); infoStart = nil }
                if let p = picture, p.depth == depth { addPicture(b, p.at..<i, p.kind); picture = nil }
                if skip == depth { skip = nil }
                if let o = object, o.depth == depth { metadataSplices[metadata.count] = [(0, Splice(range: o.at..<i, bytes: []))]; metadata.append(MetadataItem(L("Embedded file", "Eingebettete Datei"), L("not copied, its picture stays", "wird nicht übernommen, ihr Bild bleibt"))); object = nil }
                if let a = aside.last, a.depth == depth { flush(); units16 = a.units; pieces = a.pieces; aside.removeLast() }
                if let g = note, g.depth == depth {
                    let cut = Splice(range: g.at..<(i + 1), bytes: []); if g.word == "revtbl" { changed.append(cut) } else { commented.append(cut); if g.word == "annotation" { said.append(Self.plain(String(decoding: b[g.at..<i], as: UTF8.self))) } }; note = nil
                }
                depth -= 1; unicodeSkip = skipStack.popLast() ?? 1; starts.removeLast(starts.isEmpty ? 0 : 1); isGone = goneStack.popLast() ?? false; i += 1
            case 0x5C:
                guard i + 1 < b.count else { i += 1; continue }
                let c = b[i + 1]
                if c == 0x27, i + 3 < b.count { let v = UInt8(String(decoding: b[(i + 2)...(i + 3)], as: UTF8.self), radix: 16) ?? 63; for u in (String(data: Data([v]), encoding: .windowsCP1252) ?? "?").utf16 { put(u, i, i + 4) }; i += 4; continue }
                if !((c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A)) { if c == 0x2A {
                    var a = i + 2; while a < b.count, b[a] == 0x5C || b[a] == 0x20 || b[a] == 0x0A || b[a] == 0x0D { a += 1 }; var z = a; while z < b.count, (b[z] >= 0x61 && b[z] <= 0x7A) || (b[z] >= 0x41 && b[z] <= 0x5A) { z += 1 }
                    let word = String(decoding: b[a..<z], as: UTF8.self)
if Self.commentGroups.contains(word) || word == "revtbl", note == nil { note = (depth, starts.last ?? i, word) }
                    if word == "objdata" { object = (depth, z); if skip == nil { skip = depth } } else if skip == nil { if technical.contains(word) { skip = depth } else { aside.append((depth, units16, pieces)); units16 = []; pieces = [] } }
                    i += 2; continue
                }; if c == 0x7E { put(0x20, i, i + 2) } else if c == 0x5C || c == 0x7B || c == 0x7D { put(UInt16(c), i, i + 2) } else if c == 0x0A || c == 0x0D { flush() }; i += 2; continue }
                var e = i + 1; while e < b.count, (b[e] >= 0x61 && b[e] <= 0x7A) || (b[e] >= 0x41 && b[e] <= 0x5A) { e += 1 }
                let word = String(decoding: b[(i + 1)..<e], as: UTF8.self); var n = e; if n < b.count, b[n] == 0x2D { n += 1 }; while n < b.count, b[n] >= 0x30, b[n] <= 0x39 { n += 1 }
                let number = Int(String(decoding: b[e..<n], as: UTF8.self)); if n < b.count, b[n] == 0x20 { n += 1 }
                switch word {
                case "u": let v = UInt16(truncatingIfNeeded: number ?? 63); var z = n, left = unicodeSkip; while left > 0, z < b.count { if b.starts("\\'", at: z) { z += 4 } else if b[z] == 0x5C || b[z] == 0x7B || b[z] == 0x7D { break } else { z += 1 }; left -= 1 }; put(v, i, z); i = z; continue
                case "uc": unicodeSkip = number ?? 1
                case "chatn": commented.append(Splice(range: i..<n, bytes: Array("{}".utf8)))
                // An empty group keeps the words before and after it apart.
                case "deleted", "mvf", "revised", "mvt", "revauth", "revdttm", "revauthdel", "revdttmdel", "crauth", "crdate":
                    if skip == nil { hasChanges = true; if word == "deleted" || word == "mvf" { isGone = number != 0 }; changed.append(Splice(range: i..<n, bytes: Array("{}".utf8))) }
                case "plain": isGone = false
                case "par", "sect", "page", "row", "cell", "nestcell", "column": flush()
                case "line": if skip == nil, !units16.isEmpty { flush() }
                case "tab": put(0x20, i, i)
                case "emdash": put(0x2014, i, n); case "endash": put(0x2013, i, n)
                case "lquote": put(0x2018, i, n); case "rquote": put(0x2019, i, n); case "ldblquote": put(0x201C, i, n); case "rdblquote": put(0x201D, i, n)
                case "bin": n += number ?? 0
                case "info": if skip == nil { skip = depth; infoStart = (depth, n) }
                case "fonttbl", "colortbl", "stylesheet", "listtable", "listoverridetable", "rsidtbl", "generator", "themedata", "colorschememapping", "latentstyles", "datastore", "xmlnstbl": if skip == nil { skip = depth }
                case "pict": if skip == nil || skip == depth - 1 || skip == depth { picture = (depth, n, "") }; if skip == nil { skip = depth }
                case "pngblip": picture?.kind = "png"; case "jpegblip": picture?.kind = "jpg"
                case "objdata": if object == nil { object = (depth, n); if skip == nil { skip = depth } }
                default: break
                }
                i = n
            case 0x0A, 0x0D: i += 1
            default: if b[i] < 0x80 { put(UInt16(b[i]), i, i + 1) } else { for u in (String(data: Data([b[i]]), encoding: .windowsCP1252) ?? "?").utf16 { put(u, i, i + 1) } }; i += 1
            }
        }
        flush()
        if !commented.isEmpty { metadataSplices[metadata.count] = commented.map { (0, $0) }; metadata.append(.comments(said)) }
        if hasChanges { metadataSplices[metadata.count] = (changed + gone.map { Splice(range: $0, bytes: []) }).map { (0, $0) }; metadata.append(.changes(deleted: goneText.map { String(decoding: $0, as: UTF16.self) })) }
    }
    private static let commentGroups: Set<String> = ["atnid", "atnauthor", "annotation", "atrfstart", "atrfend", "atnref", "atndate", "atntime", "atnparent", "atnicn"]
    private var pictures: [(range: Range<Int>, child: Int)] = []
    private func addPicture(_ b: [UInt8], _ r: Range<Int>, _ kind: String) {
        guard !kind.isEmpty else { return }
        // The hex digits come after the last control word.
        var s = r.upperBound; while s > r.lowerBound, b[s - 1] == 0x0A || b[s - 1] == 0x0D || (b[s - 1] >= 0x30 && b[s - 1] <= 0x39) || (b[s - 1] | 0x20 >= 0x61 && b[s - 1] | 0x20 <= 0x66) { s -= 1 }
        var out = Data(), hi: UInt8?
        for c in b[s..<r.upperBound] { let v: UInt8; switch c { case 0x30...0x39: v = c - 0x30; case 0x61...0x66: v = c - 0x57; case 0x41...0x46: v = c - 0x37; default: continue }; if let h = hi { out.append(h << 4 | v); hi = nil } else { hi = v } }
        guard out.count > 60 else { return }
        // Signature check skips stray digits of the last control word.
        let magic: [UInt8] = kind == "png" ? [0x89, 0x50] : [0xFF, 0xD8]; guard let at = [UInt8](out.prefix(16)).firstRange(of: magic, from: 0) else { return }
        pictures.append((s..<r.upperBound, children.count)); children.append(ChildFile(name: "\(L("Picture", "Bild")) \(children.count + 1).\(kind)", data: Data(out.dropFirst(at))))
    }
    override func splices(_ edits: Edits, isShort: Bool = false) -> [[Splice]] {
        var out = super.splices(edits, isShort: isShort)
        for p in pictures { if let d = try? edits.children[p.child]?.data() { out[0].append(Splice(range: p.range, bytes: Array(("\n" + d.map { String(format: "%02x", $0) }.joined()).utf8))) } }
        return out
    }
    private static func plain(_ s: String) -> String { s.replacingOccurrences(of: "\\{\\\\\\*\\\\atn[a-z]+ [^{}]*\\}|\\\\[a-z]+-?\\d* ?|\\\\\\*|[{}]", with: " ", options: .regularExpression).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}

/// Property lists in binary form (also .webarchive and many app files). Text ones are XML.
final class PropertyListFile: OpenFile, @unchecked Sendable {
    private let root: Any, format: PropertyListSerialization.PropertyListFormat
    private var count = 0
    init(_ data: Data, name: String) throws {
        var f = PropertyListSerialization.PropertyListFormat.binary
        guard let r = try? PropertyListSerialization.propertyList(from: data, options: [], format: &f) else { throw AnonymizerError.unreadable(name) }
        root = r; format = f; super.init(); _ = walk(root, key: "", nil)
    }
    /// Visits everything in a fixed order: once to read, once more to write.
    private func walk(_ v: Any, key: String, _ edits: Edits?) -> Any {
        if edits == nil, v as AnyObject === root as AnyObject { count = 0 }
        func unit(_ s: String, _ role: TextUnit.Role) -> String {
            defer { count += 1 }
            guard let edits else { units.append(TextUnit(s, role: role == .value ? TextUnit.valueRole(s) : role, key: role == .identifier ? nil : key, flow: -1)); return s }
            guard let list = edits.texts[count] else { return s }
            let m = (s as NSString).mutableCopy() as! NSMutableString; for e in list.sorted(by: { $0.range.location > $1.range.location }) { m.replaceCharacters(in: e.range, with: e.replacement) }; return m as String
        }
        switch v {
        case let d as [String: Any]:
            var out: [String: Any] = [:]
            for k in d.keys.sorted() { let mime = d["WebResourceMIMEType"] as? String; let nk = unit(k, .identifier)
                if k == "WebResourceData", let data = d[k] as? Data { out[nk] = child(data, name: "page.\(mime == "text/html" ? "html" : mime?.components(separatedBy: "/").last ?? "bin")", edits) } else { out[nk] = walk(d[k]!, key: k, edits) } }
            return out
        case let a as [Any]: return a.map { walk($0, key: key, edits) }
        case let s as String: return unit(s, .value)
        case let d as Data where d.count > 40: return child(d, name: "\(key).bin", edits)
        default: return v
        }
    }
    private var childCount = 0
    private func child(_ d: Data, name: String, _ edits: Edits?) -> Data { defer { childCount += 1 }; guard let edits else { children.append(ChildFile(name: name, data: d)); return d }; return (try? edits.children[childCount]?.data()) ?? d }
    override func write(_ edits: Edits) async throws -> FileOutput {
        count = 0; childCount = 0
        return FileOutput(try PropertyListSerialization.data(fromPropertyList: walk(root, key: "", edits), format: format, options: 0))
    }
}

extension MarkupRules {
    static let svg = MarkupRules(inline: ["tspan", "a"], role: .prose, flow: 0, attribute: { e, a in
        ["docname", "export-filename", "label", "title", "desc", "href", "absref", "content", "aria-label", "data-name"].contains(a) ? .value : a.hasPrefix("xmlns") ? .skip : .technical
    })
}
