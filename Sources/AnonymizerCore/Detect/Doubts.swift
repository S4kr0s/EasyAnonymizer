import Foundation

/// What looks private but belongs to a program, its packages or its licence. A copy of a project should still build.
enum Doubts {
    /// What is known about the file a find is in.
    struct Place { var isProgram = false, isSource = false, isFilm = false, isLock = false, declared: Set<String> = [] }

    static func isHarmless(_ s: Span, in text: NSString, unit: TextUnit, place: Place) -> Bool {
        guard s.source != .linked, s.source != .you, s.category != .custom, NSMaxRange(s.range) <= text.length else { return false }
        let v = text.substring(with: s.range)
        // A list of downloaded packages names thousands of strangers, and nobody who works here.
        if place.isLock { return !(s.category == .secret && s.rank >= 96 || s.category == .link && !isRegistry(v)) }
        if s.source == .field, v.hasPrefix("{") || v.hasPrefix("[") { return true }
        switch s.category {
        // "per 16 px cell (2048 px atlas)"
        case .phone where s.rank == 73 && v.filter(\.isNumber).count < 6 && text.substring(with: NSRange(location: max(0, s.range.location - 6), length: min(6, s.range.location))).lowercased().contains("cell"): return true
        case .phone: return s.rank < 70 && matches(yearRange, v) || matches(version, v) && v.filter(\.isNumber).count < 7
        // "address: 127.0.0.1:8888" and "address: :8889" are no streets.
        // "Spring 2024", "During 2023" and "Ring 1" end like "Lindenring 4".
        case .address where s.source == .pattern && s.rank == 86 && endsLikeStreet(v): return true
        case .address where place.isProgram && matches(sentence, v): return true
        case .plate: return v.contains("/") || v.contains("_") || v.contains("(")
        // "tracking = 0.14f", "sort order 32000" and "reference: tasks/2026-10/notes.md" in a program
        case .idNumber where s.rank == 77 && place.isSource: return v.contains("/") || v.contains(".") || v.filter(\.isNumber).count < 6
        case .address: return v.contains("`") || v.contains("_") || v.contains("{") || v.contains("\\(") || matches(port, v) && !(unit.key.map(isPostal) ?? false) || place.isProgram && words(v).contains(where: isCamelCase)
        // "$1" and `w-2 ${size}` in a script
        case .money: return isCell(s.range, text, unit) || place.isSource && (v.hasSuffix("$") || v.hasPrefix("$") && v.count < 4 && v.dropFirst().allSatisfy(\.isNumber))
        case .link: return isNoLink(v, place)
        case .birthDate: return s.source == .field && !looksLikeBirth(v, unit.isNumber)
        case .network: return isNoDevice(v, s, text, unit, place)
        case .secret: return isNoSecret(v, s, text, unit, place)
        case .username: return isNoUser(v, s, text, unit, place)
        case .person, .organization, .place:
            if v.contains("://") || v.contains("`") || isTemplate(v) || matches(version, v) { return true }
            let w = words(v); guard !w.isEmpty else { return true }
            if s.category != .person, w.allSatisfy({ licence.contains($0.lowercased()) }) { return true }
            if s.category == .place, isZone(s.range, text) { return true }
            // "PPTX.pptx" is a file.
            if s.category != .person, s.source == .name, !v.contains(" "), v.range(of: "\\.(?:pdf|docx?|xlsx?|pptx?|txt|csv|xml|html?|png|jpe?g|zip|exe|msg|eml|md|json)$", options: [.regularExpression, .caseInsensitive]) != nil { return true }
            // "Jan, Feb, Mar" and "Tue 6 Jan"
            if s.category == .person, v.lowercased() == "jan", text.range(of: "Feb").location != NSNotFound || matches(dayBefore, text.substring(with: NSRange(location: max(0, s.range.location - 4), length: min(4, s.range.location)))) { return true }
            // "HOTEI": one word on a passing sign, half read, is nobody's name. Given names have a rule of their own.
            if place.isFilm, s.source == .name, s.rank < 47, w.count == 1, v == v.uppercased() { return true }
            // "RBProcessState" is a class.
            if s.category == .organization, s.source == .name || s.source == .model, v.range(of: "^[A-Z]{3,}[a-z]+[A-Z][A-Za-z]+$", options: .regularExpression) != nil { return true }
            guard place.isProgram else { return false }
            // {"artistInitials": "Artist initials"}
            if s.category == .person, s.source == .field, w.count > 1, !Names.couldBePerson(v, strict: true), v.contains(" ") { return true }
            // place = "Click a free pad to place"
            if s.category != .person, s.source == .field, w.count > 3, w.filter({ $0.first?.isLowercase == true }).count > 1 { return true }
            if place.isSource, let odd = isOddInSource(v, w, s, text) { return odd }
            // "Copyright Holder. This restriction …"
            if s.category == .organization, s.source == .name, licence.contains(w[0].lowercased()), w[0].lowercased() != "the" || w.allSatisfy({ licence.contains($0.lowercased()) }) { return true }
            if s.category != .person, s.source == .name, w.allSatisfy({ Int($0) != nil || Names.notNames.contains($0.lowercased()) || licence.contains($0.lowercased()) || tools.contains($0.lowercased()) || v == v.uppercased() && Names.isEveryday($0) }) { return true }
            if s.rank == 51 { return false }
            if isQuotedCode(s.range, text) || place.declared.contains(v) { return s.source != .field || place.declared.contains(v) }
            if w.allSatisfy({ tools.contains($0.lowercased()) || licence.contains($0.lowercased()) }) { return true }
            // "X-Discord-User-Token"
            if !v.contains(" "), v.filter({ $0 == "-" }).count > 2 || w.count > 1 && w.contains(where: { tools.contains($0.lowercased()) }) { return true }
            // ALICE, BOB = 1, 2
            if place.isSource, v == v.uppercased(), !isText(s.range, text) { return true }
            // "Easy macOS", "ISO", "WCAG"
            if s.category != .person, s.source == .name && s.rank < 48 || s.source == .model {
                if w.count == 1, v.count < 6 && v == v.uppercased() || s.category == .organization && Names.isEveryday(v) { return true }
                if w.contains(where: { tools.contains($0.lowercased()) }), w.allSatisfy({ tools.contains($0.lowercased()) || licence.contains($0.lowercased()) || Names.isEveryday($0) }) { return true }
            }
            // In program code every other word is written LikeThis.
            if w.count == 1, isCamelCase(v.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`,"))) { return unit.role == .code || s.category == .person || s.category == .place || followsCode(s.range, text) }
            if s.category == .person, s.source == .name && s.rank < 47 || s.source == .model { return w.count == 1 ? !Names.isGiven(v) && (Names.isEveryday(v) || unit.role != .prose || unit.key != nil) : !Names.couldBePerson(v) }
            return false
        default: return false
        }
    }

    /// Words of a program that read like names: "Iris Blade", "Jib Arm SE", "assets live in Resources/Maps".
    private static func isOddInSource(_ v: String, _ w: [String], _ s: Span, _ text: NSString) -> Bool? {
        let after = NSMaxRange(s.range) < text.length ? text.character(at: NSMaxRange(s.range)) : 0
        switch s.category {
        case .person:
            if s.rank == 66, w.count == 1, !Names.isGiven(v), after == 0x2F || tools.contains(v.lowercased()) || Names.isEveryday(v) { return true }
            if s.rank == 58, w.count == 2, Names.ambiguous.contains(w[0].lowercased()), Names.isEveryday(w[1]) { return true }
            if s.rank == 59, Names.isEveryday(w[0]) || isCamelCase(w[0]) { return true }
        case .organization:
            let own = w.last.map { ["SE", "AB", "SA", "AS", "NV", "CO"].contains($0) } ?? false ? w.dropLast() : w[...]
            if s.source == .name, s.rank < 66, own.allSatisfy({ Names.isEveryday($0) || $0.count < 4 }) { return true }
        case .place: if s.source == .pattern, after == 0x2F || w.contains(where: isCamelCase) || Names.isEveryday(v) { return true }
        default: break
        }
        return nil
    }
    /// "$CN$53,100", "$9:$608" and "Sheet1!A$5" in a formula are cells, no dollars. "US$500" and "A$5" in a sentence are money.
    private static func isCell(_ r: NSRange, _ text: NSString, _ unit: TextUnit) -> Bool {
        let v = text.substring(with: r), end = NSMaxRange(r), before = text.substring(with: NSRange(location: max(0, r.location - 6), length: min(6, r.location))), after = text.substring(with: NSRange(location: end, length: min(6, text.length - end)))
        func has(_ s: String, _ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        if v.hasSuffix("$") { return has(after, "^[A-Z]{0,3}\\$?\\d") }
        guard v.hasPrefix("$"), v.dropFirst().first?.isNumber == true else { return false }
        if has(before, "\\$[A-Z]{1,3}$|[!]$|\\d:$|[!:.][A-Z]{1,3}$") || has(after, "^:\\$?[A-Z]{0,3}\\$?\\d") { return true }
        return has(before, "(?:^|[^\\p{L}])[A-Z]{1,3}$") && (unit.role == .code || has(text as String, "^\\s*(?:of:)?="))
    }
    private static let sentence = try! NSRegularExpression(pattern: "\\p{Ll}{4,}\\. \\p{Lu}"), town = try! NSRegularExpression(pattern: "\\b\\d{4,5}\\s+\\p{Lu}")
    private static func endsLikeStreet(_ v: String) -> Bool {
        guard !matches(town, v), let word = words(v.components(separatedBy: .decimalDigits)[0]).last?.lowercased() else { return false }
        return !["weg", "platz", "allee", "gasse"].contains(where: word.hasSuffix) && Words.isEnglish(word)
    }

    /// Whether a value found in one place may be looked for everywhere. `any`, `core` and `secret` would tear a program apart.
    static func isLinkable(_ v: String, _ c: Category) -> Bool {
        guard [.username, .secret, .organization, .place, .person].contains(c), !v.contains(where: { $0.isNumber || $0.isWhitespace }) else { return true }
        let low = v.lowercased(), isPlain = v.allSatisfy(\.isLetter)
        switch c {
        // A word as a password stays a word everywhere else.
        // "117" in a column of prices is an amount only there, and 2024 in a column of years a date only there. Elsewhere it is any number.
        case .money: return v.contains { !$0.isNumber && !".,'’- \u{A0}\u{202F}".contains($0) }
        case .date: return v.contains { !$0.isNumber && $0 != " " }
        case .secret: return !isPlain || v.count >= 12 && v != low && v != v.uppercased() && !Names.isEveryday(v)
        case .username: return !tools.contains(low) && !owners.contains(low) && !(isPlain && Names.isEveryday(v) && !Names.isGiven(v))
        default: return v != low || !isPlain || v.count > 4 && !tools.contains(low) && !Names.isEveryday(v) || c == .person && Names.isGiven(v)
        }
    }
    /// A linked value in a place where it means something else: `Math.max`, "Europe/Berlin".
    static func isHarmlessLink(_ r: NSRange, _ c: Category, in text: NSString, place: Place, isCode: Bool) -> Bool {
        if c == .place { return isZone(r, text) }
        // "Max. 5 people", "Max: 40"
        if c == .person, r.length == 3, text.substring(with: r).lowercased() == "max", NSMaxRange(r) < text.length, text.substring(from: NSMaxRange(r)).range(of: "^(?:[.:]? ?\\d|[.:] \\p{Ll})", options: .regularExpression) != nil { return true }
        guard place.isSource, isCode, c == .person || c == .username || c == .organization else { return false }
        let v = text.substring(with: r); guard !v.contains(" "), !isText(r, text) else { return false }
        // Math.Max(…) is no Max, but FalkKit belongs to Falk.
        let isCall = r.location > 0 && text.character(at: r.location - 1) == 0x2E || NSMaxRange(r) < text.length && text.character(at: NSMaxRange(r)) == 0x28
        return v == v.lowercased() || Names.ambiguous.contains(v.lowercased()) && isCall || Names.isEveryday(v) && !Names.isGiven(v)
    }

    private static func isNoSecret(_ v: String, _ s: Span, _ text: NSString, _ unit: TextUnit, _ place: Place) -> Bool {
        let t = v.trimmingCharacters(in: CharacterSet(charactersIn: ".,:;)")), low = t.lowercased()
        if isTemplate(v) || v.hasSuffix("-\\") || noSecrets.contains(low) || ["change_me", "changeme", "change-me", "your_", "your-", "your ", "<", "xxx", "example"].contains(where: low.hasPrefix) { return true }
        guard s.rank < 96 else { return false }; if matches(version, t) { return true }
        // {"session": "Your session has ended."} and "./src/game-token.ts"
        let key = unit.key?.lowercased() ?? ""
        if s.source == .field, v.split(separator: " ").count > 2, !["pass", "phrase", "seed", "mnemonic", "recovery", "kennwort"].contains(where: key.contains) { return true }
        if ["./", "../", "~/"].contains(where: v.hasPrefix) { return true }
        // apiKey = API_KEY, token: body.access_token
        guard t.range(of: "^[A-Za-z_$][A-Za-z_$.-]*$", options: .regularExpression) != nil else { return false }
        if place.isSource, !isText(s.range, text) { return true }
        // "tok-alice" and "vacation_lang" name something; a word behind "password" is one.
        let line = text.substring(with: NSRange(location: max(0, s.range.location - 60), length: min(60, s.range.location))).lowercased() + (unit.key?.lowercased() ?? "")
        return place.isProgram && !["pass", "pwd", "kennwort", "pin"].contains(where: line.contains) && (t.contains("_") || t.contains("-") || isCamelCase(t) || Names.isEveryday(t))
    }

    private static func isNoDevice(_ v: String, _ s: Span, _ text: NSString, _ unit: TextUnit, _ place: Place) -> Bool {
        // "Refurbished-Mac-mini-Apple": an article, not "Jonas-MacBook".
        if s.rank == 67, v.contains("-"), let first = words(v).first?.lowercased() { let own = first.hasSuffix("s") ? String(first.dropLast()) : first; return !Names.isGiven(first) && !Names.isGiven(own) && Names.isEveryday(first) }
        // "Mac mini M4: removed the 32 GB option"
        if s.source == .field, v.contains(" ") { return true }
        // "\\n" in a program is a line break, a shared folder starts with four of them.
        if s.rank == 68, place.isSource, v.hasPrefix("\\"), !v.hasPrefix("\\\\\\\\"), s.range.location < 2 || text.substring(with: NSRange(location: s.range.location - 2, length: 2)) != "\\\\" { return true }
        // error.internal
        if place.isProgram, unit.role == .identifier, v.allSatisfy({ $0.isLetter || $0 == "." || $0 == "_" }) { return true }
        return place.isSource && v.allSatisfy({ $0.isLetter || $0 == "." || $0 == "_" }) && !isText(s.range, text)
    }

    /// https://${host}, and the public services a program talks to. A link to somebody's profile or channel stays one.
    private static func isNoLink(_ v: String, _ place: Place) -> Bool {
        if let cut = ["${", "\\(", "{{", "%s", "$("].compactMap({ v.range(of: $0)?.lowerBound }).min() { let front = String(v[..<cut]); if front.hasSuffix("://") || Patterns.isPublicLink(front) { return true } }
        guard place.isProgram, let host = Patterns.host(of: v), v.range(of: "\\d{6}", options: .regularExpression) == nil, !v.contains("?"), !v.contains("#") else { return false }
        if host.hasSuffix(".example") { return true }
        let parts = host.split(separator: ".").map(String.init); guard parts.count > 1 else { return false }
        return services.contains(parts.suffix(2).joined(separator: ".")) || ["amazon", "ebay", "google", "apple"].contains(parts[parts.count - 2]) || services.contains(host)
    }

    private static func isNoUser(_ v: String, _ s: Span, _ text: NSString, _ unit: TextUnit, _ place: Place) -> Bool {
        if v.contains("://") || isTemplate(v) || matches(version, v) { return true }
        if v.hasPrefix("[") || v.hasPrefix("(") || v.contains(where: { "^$*{}()\\".contains($0) }) { return true }
        // "@AGENTS.md"
        if v.hasPrefix("@"), ["md", "json", "ts", "js", "txt", "yaml", "yml"].contains((v as NSString).pathExtension) { return true }
        // "Permissions match Discord: you must be a member"
        if s.rank == 65, place.isProgram, Names.isEveryday(v) && !Names.isGiven(v) || place.isSource && isCamelCase(v) { return true }
        if s.rank == 74, owners.contains(v.lowercased()) || v.count == 1 { return true }
        if s.rank == 65, Names.isEveryday(v), !Names.isGiven(v), NSMaxRange(s.range) + 1 < text.length, text.character(at: NSMaxRange(s.range)) == 0x20, UnicodeScalar(text.character(at: NSMaxRange(s.range) + 1)).map(CharacterSet.letters.contains) ?? false { return true }
        if v.hasPrefix("@") { return attributes.contains(v.lowercased()) || isQuotedCode(s.range, text) || place.declared.contains(v) }
        if s.source == .field, place.isProgram, owners.contains(v.lowercased()) || v.count == 1 { return true }
        guard s.source == .pattern else { return false }
        // "user: NSUserName()" and "login: session.login" in a program are no names; "user: anna" in a log is one.
        let before = s.range.location > 0 ? text.character(at: s.range.location - 1) : 0, end = NSMaxRange(s.range), after = end < text.length ? text.character(at: end) : 0
        if s.rank == 65, place.isSource, before != 0x22, before != 0x27, before != 0x60, !isText(s.range, text) { return true }
        if s.rank == 73 || s.rank == 65 { return Self.owners.contains(v.lowercased()) }
        return after == 0x28
    }

    // MARK: Shapes

    private static let yearRange = try! NSRegularExpression(pattern: "^\\(?(?:19|20)\\d\\d\\s?[-–—/,]\\s?(?:19|20)\\d\\d\\)?$")
    private static let version = try! NSRegularExpression(pattern: "^[\\^~><=v ]{0,3}\\d{1,4}\\.\\d{1,4}(?:\\.\\d{1,6})?(?:\\.\\d{1,6})?(?:[-+.][A-Za-z][\\w.+-]*)?$")
    private static let port = try! NSRegularExpression(pattern: "^(?:\\d{1,3}(?:\\.\\d{1,3}){3}|\\[[0-9a-fA-F:]*\\]|localhost|\\*)?:?\\d{0,5}$")
    private static let dayBefore = try! NSRegularExpression(pattern: "\\d\\.?\\s$")
    private static let zone = try! NSRegularExpression(pattern: "(?:Europe|America|Asia|Africa|Australia|Atlantic|Pacific|Indian|Antarctica|US|Etc)(?:\\\\?/|%2F)(?:[A-Za-z_]+\\\\?/)?$")
    /// "Europe/Berlin" is the name of a time zone; programs stop when it changes.
    private static func isZone(_ r: NSRange, _ text: NSString) -> Bool { let n = min(40, r.location); return n > 2 && zone.firstMatch(in: text as String, range: NSRange(location: r.location - n, length: n)) != nil }
    private static func isPostal(_ key: String) -> Bool { let k = key.lowercased(); return ["zip", "plz", "post"].contains(where: k.contains) }
    private static func isRegistry(_ v: String) -> Bool { ["registry.", "opencollective.", "funding", "sponsors", "repo.", "packages.", "tidelift", "pkg.", "crates.io", "rubygems.org", "packagist.org", "patreon.com", "ko-fi.com", "buymeacoffee.com", "paypal.me", "feross.org", "sindresorhus"].contains(where: v.lowercased().contains) || Detector.hasNoOwner(v) }
    /// "birthday-bot:8080" has no date in it.
    private static func looksLikeBirth(_ v: String, _ isNumber: Bool) -> Bool {
        let t = v.trimmingCharacters(in: .whitespaces); guard t.allSatisfy(\.isNumber) else { return true }
        return isNumber ? t.count < 14 && t.count != 4 || (1900...2035).contains(Int(t) ?? 0) : t.count == 6 || t.count == 8 || t.count < 3 || (1900...2035).contains(Int(t) ?? 0)
    }
    private static func matches(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }
    private static func words(_ s: String) -> [String] { s.split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }.map(String.init) }
    /// "AppVersion", but not "McDonald", "DeVito" or "O'Neill".
    static func isCamelCase(_ w: String) -> Bool {
        let c = Array(w); guard c.count > 3, c.allSatisfy({ $0.isLetter || $0.isNumber }), !c.allSatisfy({ $0.isUppercase || $0.isNumber }) else { return false }
        let inner = c.indices.dropFirst().filter { c[$0].isUppercase && c[$0 - 1].isLowercase }; guard let first = inner.first else { return false }
        return !(inner.count == 1 && c[0].isUppercase && ["mc", "mac", "de", "di", "da", "du", "la", "le", "van", "von", "fitz", "st", "al", "el", "ben"].contains(String(c[..<first]).lowercased()))
    }
    /// "\(name)", "${NAME}", "{{name}}", "%s": filled in later.
    static func isTemplate(_ v: String) -> Bool { ["\\(", "${", "{{", "#{", "%@", "%s", "$(", "<%"].contains(where: v.contains) || v.hasPrefix("<") && v.hasSuffix(">") }
    /// In quotes or in a comment of a program, not in the program itself.
    static func isText(_ r: NSRange, _ text: NSString) -> Bool {
        let line = text.lineRange(for: NSRange(location: r.location, length: 0)), before = text.substring(with: NSRange(location: line.location, length: r.location - line.location))
        if before.range(of: "(?:^|\\s)(?://|#|--|/\\*|;|<!--|REM\\s)|^\\s*\\*", options: .regularExpression) != nil { return true }
        for q in ["\"", "'", "`"] where before.filter({ String($0) == q }).count % 2 == 1 { return true }
        // <p>Anna Falk</p>
        return before.contains(">") && text.substring(with: NSRange(location: NSMaxRange(r), length: max(0, NSMaxRange(line) - NSMaxRange(r)))).contains("<")
    }
    /// Between two `backticks` of the same line.
    private static func isQuotedCode(_ r: NSRange, _ text: NSString) -> Bool {
        let line = text.lineRange(for: NSRange(location: r.location, length: 0)); var ticks = 0
        for i in line.location..<r.location where text.character(at: i) == 0x60 { ticks += 1 }
        guard ticks % 2 == 1 else { return false }
        return NSMaxRange(r) < NSMaxRange(line) && (NSMaxRange(r)..<NSMaxRange(line)).contains { text.character(at: $0) == 0x60 }
    }
    private static func followsCode(_ r: NSRange, _ text: NSString) -> Bool {
        let before = r.location > 0 ? text.character(at: r.location - 1) : 0x20, after = NSMaxRange(r) < text.length ? text.character(at: NSMaxRange(r)) : 0x20
        let next = NSMaxRange(r) + 1 < text.length ? text.character(at: NSMaxRange(r) + 1) : 0x20
        return [0x2E, 0x3C, 0x5B, 0x5F, 0x40, 0x23].contains(before) || [0x28, 0x3C, 0x5F].contains(after) || after == 0x2E && next > 0x40
    }

    private static let declaration = try! NSRegularExpression(pattern: "\\b(?:class|struct|enum|protocol|interface|extension|actor|typealias|type|trait|impl|module|namespace|record|object|func|function|fn|def|let|var|val|const|import|package|using)\\s+([A-Za-z_][A-Za-z0-9_]{2,60})|(?:^|\\s)(@[A-Z][A-Za-z]{2,40})\\b")
    /// The names a program gives to its own parts.
    static func declared(in lines: some Sequence<TextUnit>) -> Set<String> {
        var out: Set<String> = []
        for u in lines where u.role == .code && u.text.utf16.count < 2000 {
            let ns = u.text as NSString
            declaration.enumerateMatches(in: u.text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
                guard let m else { return }; for g in 1...2 where m.range(at: g).location != NSNotFound { out.insert(ns.substring(with: m.range(at: g))) }
            }
        }
        return out
    }

    // MARK: Lists

    /// Files every project has, even when only one of them is opened.
    static func isProjectFile(_ name: String) -> Bool {
        let n = name.lowercased(), stem = (n as NSString).deletingPathExtension
        return ["readme", "changelog", "license", "licence", "copying", "notice", "contributing", "security", "code_of_conduct", "third_party_notices", "claude", "agents", "authors", "package", "manifest", "site", "app", "angular", "vercel", "netlify", "turbo", "nx", "lerna", "renovate", "deno", "jsconfig", "launch", "tasks", "settings", "extensions", "openapi", "swagger", "cargo", "gemfile", "podfile", "dockerfile", "makefile", "composer", "pyproject", "tsconfig"].contains(stem) || stem.hasPrefix("docker-compose") || stem.hasPrefix("license-")
    }

    /// What a package manager writes itself.
    static func isLockFile(_ name: String) -> Bool {
        let n = name.lowercased(); return ["package-lock.json", "npm-shrinkwrap.json", "pnpm-lock.yaml", "package.resolved", "packages.lock.json", "go.sum", "podfile.lock", "bun.lockb", "packages-lock.json"].contains(n) || n.hasSuffix(".lock") || n.hasSuffix(".tsbuildinfo")
    }
    static let noSecrets = list("""
    none null nil undefined true false on off yes no lax strict secure httponly samesite openssl getenv env environ required optional string number boolean any unknown self this files memory redis default auto secret secrets token tokens password passwort passwd pass pwd key keys api_key apikey credentials credential cookie session auth authorization bearer basic test testing example sample demo dummy placeholder todo changeme invalid wrong missing empty hidden redacted value inherit write read admin root user
    """)

    private static func list(_ s: String) -> Set<String> { Set(s.split(whereSeparator: \.isWhitespace).map(String.init)) }
    private static let licence = list("""
    copyright copyrights all rights right reserved mozilla public license licence licenses licences licensed secondary primary source code form forms of the a an and or in to by for with under new modified revised original version versions gnu general lesser library affero apache mit bsd isc
    sil ofl font fonts authors author project
    zlib boost creative commons attribution sharealike unlicense eclipse common development distribution artistic software foundation free open holder holders contributor contributors contributions licensor licensee warranty liability notice notices terms conditions permission executable covered larger work works exhibit
    """)
    private static let services = list("""
    discord.com discordapp.com discord.gg spotify.com scdn.co tidal.com slack.com telegram.org twitch.tv reddit.com openai.com anthropic.com claude.com claude.ai cdn-apple.com icloud.com stripe.com paypal.com nextjs.org vercel.com netlify.com turbo.build vitejs.dev vite.dev react.dev reactjs.org vuejs.org svelte.dev angular.dev angular.io tailwindcss.com eslint.org prettier.io typescriptlang.org babeljs.io jestjs.io vitest.dev playwright.dev expo.dev
    flutter.dev dart.dev pub.dev kotlinlang.org spring.io laravel.com php.net symfony.com djangoproject.com palletsprojects.com tiangolo.com docs.rs crates.io go.dev rubyonrails.org rubygems.org packagist.org nuget.org unity.com unity3d.com unrealengine.com godotengine.org khronos.org semver.org keepachangelog.com conventionalcommits.org sparkle-project.org shields.io fury.io circleci.com codecov.io sentry.io postgresql.org mysql.com sqlite.org redis.io mongodb.com nginx.org caddyserver.com
    frankenphp.dev mediamtx.org kubernetes.io helm.sh grafana.com prometheus.io opentelemetry.io letsencrypt.org sil.org unicode.org rfc-editor.org ecma-international.org tc39.es whatwg.org developer.twitter.com api.twitter.com graph.facebook.com huggingface.co astral.sh pnpm.io yarnpkg.com bun.sh deno.land deno.com electronjs.org tauri.app prisma.io graphql.org swagger.io openapis.org contributor-covenant.org choosealicense.com spdx.org fsf.org daemonology.net zlib.net openssl.org curl.se
    """)
    static let tools = list("""
    github gitlab bitbucket sponsors apple google microsoft amazon aws azure meta facebook mozilla docker kubernetes linux windows macos ios ipados watchos tvos visionos android unix ubuntu debian fedora alpine homebrew xcode swift swiftui uikit appkit foundation testflight swiftpm sparkle finder
    python java javascript typescript node nodejs npm pnpm yarn bun deno react vue angular svelte next nextjs nuxt vite webpack babel eslint prettier jest vitest playwright cypress rust cargo go golang ruby rails php laravel django flask fastapi spring kotlin gradle maven scala dart flutter unity unreal godot blender
    figma sketch photoshop postgres postgresql mysql mariadb sqlite redis mongodb elasticsearch kafka rabbitmq nginx caddy traefik cloudflare vercel netlify heroku railway supabase firebase stripe paypal discord slack telegram signal whatsapp instagram twitter youtube twitch reddit steam spotify openai anthropic claude gemini chatgpt codex copilot
    json yaml toml xml html css sql csv pdf http https rest graphql websocket oauth jwt api sdk cli gui ui ux url uri uuid utf ascii unicode cpu gpu ram ssd usb bluetooth wifi vpn dns tcp udp ssh ssl tls ftp smtp imap intel arm silicon mac macbook iphone ipad safari chrome firefox edge
    cursor agent agents desktop antigravity bot assistant copilot chat code studio visual system settings terminal server client chip config configuration pro ultra max mini air plus size width height length count value limit version build debug release test tests testing mock stub data file files folder image images png jpg jpeg gif svg webp ico mp3 mp4 wav woff ttf isrc obs nfc etag iso wcag aa aaa hud urp hdrp gpt llm ai ml ocr pantone
    travis hugo apollo athena hermes jenkins karma jasmine maven celery astro luna sentry gustav gerrit
    nvidia intel amd samsung sony tsmc qualcomm milestones milestone roadmap template templates pr prs mux uri uris
    actions workflow workflows runner runners pages releases release issues issue pull request requests markdown readme changelog semver semantic versioning team partner
    """)
    /// Packages are fetched from these addresses. They say what a program is made of, not who made it.
    private static let owners = list("""
    apple swiftlang swift-server sparkle-project pointfreeco vapor realm alamofire onevcat airbnb square kishikawakatsumi stephencelis groue sindresorhus nicklockwood siteline krzysztofzablocki kean sdwebimage reactivex firebase google googleapis google-gemini googlechrome googlecontainertools facebook facebookresearch facebookincubator meta-llama microsoft azure dotnet aspnet nuget
    github actions gitlab-org docker docker-library moby kubernetes kubernetes-sigs helm argoproj prometheus grafana hashicorp terraform-aws-modules aws aws-actions amzn aws-samples cloudflare vercel netlify supabase railwayapp heroku stripe twilio sendgrid slackapi discord discordjs openai anthropics huggingface langchain-ai ollama ggerganov ggml-org pytorch tensorflow keras-team scikit-learn numpy scipy pandas-dev matplotlib jupyter ipython
    nodejs npm yarnpkg pnpm oven-sh denoland babel webpack vitejs vitest-dev rollup evanw eslint typescript-eslint prettier jestjs mochajs cypress-io puppeteer vuejs nuxt angular sveltejs reactjs remix-run tanstack reduxjs pmndrs mui chakra-ui shadcn-ui radix-ui tailwindlabs twbs jquery lodash moment expressjs fastify nestjs honojs koajs socketio websockets prisma drizzle-team typeorm sequelize trpc colinhacks graphql apollographql axios postcss sass less
    electron electron-userland tauri-apps ionic-team expo react-native-community software-mansion flutter dart-lang python psf pypa pallets django encode tiangolo fastapi aio-libs celery sqlalchemy pydantic astral-sh python-poetry tox-dev pytest-dev rails ruby rubygems heartcombo jekyll laravel symfony composer php wordpress golang gin-gonic gorilla spf13 uber-go grpc protocolbuffers etcd-io containerd cncf
    rust-lang rust-lang-nursery tokio-rs serde-rs actix hyperium clap-rs bevyengine dtolnay burntsushi rayon-rs crossbeam-rs jetbrains kotlin gradle apache spring-projects square google-guava junit-team mockito projectlombok reactivex eclipse elastic mongodb redis mysql postgres sqlite mariadb cockroachdb clickhouse influxdata rabbitmq nginx caddyserver traefik envoyproxy haproxy openssl curl git git-lfs llvm gcc-mirror cmake ninja-build mesonbuild bazelbuild microsoftdocs vim neovim
    unity-technologies godotengine epicgames libsdl-org raysan5 ocornut glfw khronosgroup nothings opencv ffmpeg imagemagick blender homebrew macports ohmyzsh zsh-users mozilla mozilla-mobile servo chromium webkit w3c whatwg tc39 mdn linuxserver home-assistant ansible saltstack puppetlabs jenkinsci circleci travis-ci codecov sonarsource snyk dependabot renovatebot softprops peaceiris ruby-actions shivammathur gradle-actions release-drafter semantic-release conventional-changelog changesets commitizen pre-commit koalaman mvdan
    orgs features marketplace topics settings apps about sponsors login search explore your-org your-name your-username yourname yourusername username owner example someone somebody demo test sample foo bar acme myorg my-org org user any nonroot nobody publisher outsider postgres mysql www-data daemon service system bot anonymous status
    """)
    private static let attributes = Set(list("""
    user name map id unique updatedat db updated_at ignore schema enum relation fulltext handle mention
    param return returns media import override example deprecated see throws author since todo type property charset font-face keyframes here everyone channel available main state binding published observedobject stateobject environmentobject environment observable bindable observationtracked observationignored appstorage scenestorage focusstate gesturestate fetchrequest query model attribute relationship test suite tag mainactor globalactor sendable escaping autoclosure viewbuilder
    resultbuilder propertywrapper dynamicmemberlookup dynamiccallable discardableresult inlinable usablefrominline frozen unknown objc objcmembers nonobjc ibaction iboutlet ibdesignable ibinspectable nsmanaged nsapplicationmain uiapplicationmain testable preconcurrency unchecked retroactive convention warn_unqualified_access implementationonly tasklocal nonsending concurrent
    nullable nonnull notnull autowired component service repository controller restcontroller getmapping postmapping putmapping deletemapping requestmapping requestbody requestparam pathvariable bean configuration entity table column id generatedvalue data getter setter builder before after beforeeach aftereach beforeall afterall parameterizedtest disabled ignore rule mock injectmocks inject injectable module singleton provides composable preview suppress suppresswarnings functionalinterface safevarargs jvmstatic jvmfield parcelize serializable
    input output viewchild hostlistener directive pipe ngmodule staticmethod classmethod dataclass abstractmethod cached_property pytest fixture lru_cache app wraps internal private public protected readonly static final link linkplaceholder inheritdoc typedef callback template default defaultvalue description summary remarks file fileoverview license version copyright brief note warning code endcode details section page include layer apply tailwind supports container theme utility variant plugin config source reference extend mixin use forward function if else each while font-feature-values counter-style namespace viewport document
    """).map { "@" + $0.lowercased() })
}
