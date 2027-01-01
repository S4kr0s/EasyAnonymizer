import Foundation

/// Invents the replacements. The same original always gets the same stand-in within one job, so tables still
/// join and texts still make sense. Nothing is derived from the original, so it can't be worked out backwards.
public final class StandIns: @unchecked Sendable {
    public let style: Style
    private let lock = NSRecursiveLock()
    private var made: [String: String] = [:]
    private var used: Set<String> = []
    private var counters: [String: Int] = [:]
    private var numbers: [String: Int] = [:]              // label numbers by finding
    private var nameTokens: [String: String] = [:]
    private var pools: [String: [String]] = [:]
    private var domains: [String: String] = [:]
    /// Words that occur in the files: a stand-in must not be one of them.
    private let taken: Set<String>
    /// Found values with a number in them. A file that was anonymized before is full of "+1 555 000 0001": the next number must be one it doesn't have.
    private let found: Needles; private let foundCount: Int; private var hopeless: Set<Category> = []
    private let mix = Int.random(in: 0..<1000)
    /// All dates move by the same number of days, so that the time between them stays.
    private var dateShift = Int.random(in: 40...320) * (Bool.random() ? 1 : -1)
    /// "3/7/84": a file that also has a "3/17/84" writes the month first.
    private let monthFirst: Bool
    /// "May" is a whole name, or a short one where the others are "Nov" and "Dec".
    private let writesShortMonths: Bool
    /// The first names known for a surname, and whether a word is a surname, all in lower case.
    private var firstNames: [String: [String]] = [:], isFamily: [String: Bool] = [:]
    /// What user names look like: "annafalk", "afalk", "falka", "annaf", "falkanna".
    private var userNames: [String: (first: String, last: String, form: Int)] = [:]

    /// - Parameter names: first and last names that belong together; one of them can be empty.
    /// - Parameter dates: the dates that will be moved; days in a spreadsheet as their number.
    public init(style: Style, taken: Set<String> = [], found: Set<String> = [], names: [(first: String, last: String)] = [], dates: Set<String> = []) {
        self.style = style; self.taken = taken; let parts = found.union(found.filter { $0.contains("@") }.flatMap { $0.components(separatedBy: "@") }.filter { $0.contains(where: \.isNumber) })
        self.found = Needles(parts.map { Array($0.utf8) }); foundCount = parts.count
        let slashes = found.compactMap { v -> (Int, Int)? in let p = v.split(separator: "/"); guard p.count == 3, p[0].count < 3, p[1].count < 3, [2, 4].contains(p[2].count), let a = Int(p[0]), let b = Int(p[1]), a < 32, b < 32, Int(p[2]) != nil else { return nil }; return (a, b) }
        writesShortMonths = found.contains { $0.range(of: "\\b(?:jan|feb|mar|apr|jun|jul|aug|sep|oct|okt|nov|dec|dez)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        monthFirst = slashes.contains { $0.1 > 12 } || Locale.current.region?.identifier == "US" && !slashes.contains { $0.0 > 12 }; var seen: Set<String> = []
        for (a, b) in names where seen.insert(a + "|" + b).inserted {
            if !a.isEmpty, isFamily[a] == nil { isFamily[a] = false }; if !b.isEmpty, isFamily[b] == nil { isFamily[b] = true }
            guard !a.isEmpty, !b.isEmpty else { continue }
            // "B." tells nobody the first name.
            if a.filter(\.isLetter).count > 1 { firstNames[b, default: []].append(a) }; guard a.count > 1, b.count > 1 else { continue }
            for (form, u) in [a + b, a.prefix(1) + b, b + a.prefix(1), a + b.prefix(1), b + a].enumerated() where userNames[u] == nil { userNames[u] = (a, b, form) }
        }
        // In a list of every day, a day moved by 40 is another day of the list, and nobody could tell the copy from the original. Then they move further.
        let days = Set(dates.compactMap { Self.day($0, monthFirst: monthFirst) }), months = Set(dates.compactMap(Self.month)), years = Set(dates.compactMap { $0.count == 4 ? Int($0) : nil })
        search: for reach in [320, 1_000, 4_000, 12_000, 36_000] { for _ in 0..<60 {
            let s = Int.random(in: reach / 8...reach) * (reach > 1_000 || Bool.random() ? -1 : 1)
            if days.contains(where: { days.contains($0 + s) }) || months.contains(where: { m in [s / 31, s / 30, s / 30 + s.signum()].contains { months.contains(m + $0) } }) || years.contains(where: { years.contains($0 + s.signum() * max(1, abs(s) / 365)) }) { continue }
            dateShift = s; break search
        } }
    }
    /// Days since 1970, near enough to compare dates with each other.
    private static func day(_ s: String, monthFirst: Bool) -> Int? {
        let n = s.split(whereSeparator: { !$0.isASCII || !$0.isNumber }).map(String.init); if n.count == 1, let v = Int(s), v > 1000, v < 80000, s.count == 5 { return v - 25569 }
        if s.count == 8, n.count == 1, let v = Int(s) { return number(v / 10000, v / 100 % 100, v % 100) }
        if let m = monthName(s) { guard n.count >= 2, let a = Int(n[0]), let b = Int(n[1]) else { return nil }; return a > 31 ? number(a, m, b) : number(b, m, a) }
        guard n.count >= 3, let a = Int(n[0]), let b = Int(n[1]), let c = Int(n[2]), a < 3000, b < 32, c < 3000 else { return nil }
        if n[0].count == 4 { return number(a, b, c) }; return b > 12 || s.contains("/") && monthFirst ? number(c, a, b) : number(c, b, a)
    }
    /// Months since year 0 for "1984-03", "03/1984" and "March 1984".
    private static func month(_ s: String) -> Int? {
        let n = s.split(whereSeparator: { !$0.isASCII || !$0.isNumber }).map(String.init)
        if let m = monthName(s) { return n.count == 1 && n[0].count == 4 ? Int(n[0])! * 12 + m : nil }
        guard n.count == 2, let a = Int(n[0]), let b = Int(n[1]) else { return nil }; return n[0].count == 4 ? a * 12 + b : n[1].count == 4 ? b * 12 + a : nil
    }
    private static func monthName(_ s: String) -> Int? { guard s.contains(where: \.isLetter) else { return nil }; let low = s.lowercased(); for list in monthNames { if let i = list.firstIndex(where: { low.contains($0.lowercased().prefix(3)) }) { return i + 1 } }; return nil }
    private static func number(_ year: Int, _ month: Int, _ day: Int) -> Int { let full = year > 99 ? year : year > 30 ? 1900 + year : 2000 + year, y = month <= 2 ? full - 1 : full; return 365 * y + y / 4 - y / 100 + y / 400 + (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 719_469 }

    /// - Parameter owner: the finding the text belongs to; labels are numbered by it.
    public func replacement(for original: String, category: Category, owner: String, isNumber: Bool = false, isSerial: Bool = false, role: TextUnit.Role = .prose) -> String {
        lock.lock(); defer { lock.unlock() }
        if isSerial, let d = Double(original), abs(d) < 1e9 { return "\(Int(d) + (category == .date ? dateShift : birthShift(original)))" }
        if isNumber {
            if category == .coordinates { return coordinate(original) }
            if category == .birthDate || category == .date, let d = shifted(original, by: category == .date ? dateShift : birthShift(original)) { return d }
            if category == .money { return standIn(original, category) }
            // The same number in a number field, in a text field and in a sentence stays the same, so that files still join.
            return Self.isBare(original) ? standIn(original, category) : number(original, category)
        }
        switch style {
        case .blackout: return role == .identifier || role == .fileName ? "hidden\(labelNumber(category, owner))" : "█████"
        case .labels:
            let n = labelNumber(category, owner)
            return role == .identifier || role == .fileName ? "\(category.label.replacingOccurrences(of: " ", with: "-"))-\(n)" : "[\(category.label) \(n)]"
        case .standIns:
            var s = standIn(original, category)
            if role == .identifier || role == .fileName { s = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") }
            return s
        }
    }

    public func labelNumber(_ c: Category, _ owner: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        let key = "\(c.rawValue)|\(owner)"; if let n = numbers[key] { return n }
        counters["label" + c.rawValue, default: 0] += 1; numbers[key] = counters["label" + c.rawValue]!; return numbers[key]!
    }

    // MARK: Made-up values

    private func standIn(_ s: String, _ c: Category) -> String {
        let key = "\(c.rawValue)|\(s)"; if let m = made[key] { return m }
        var out = invented(s, c), tries = 0
        while foundCount > 0, !hopeless.contains(c), !found.found(in: Array(out.utf8)).isEmpty {
            tries += 1; if c == .birthDate { birthShifts[s.filter(\.isNumber)] = nil }; let other = invented(s, c); if other == out { break }; out = other; if tries > foundCount + 2 { hopeless.insert(c) }
        }
        for _ in 0..<3 where out == s { out = invented(s, c) }
        if out == s { out = masked(s, c.rawValue + "x") }
        made[key] = out; return out
    }
    private func invented(_ s: String, _ c: Category) -> String {
        let out: String
        if Self.isBare(s), ![.birthDate, .date, .money, .coordinates].contains(c), !(c == .bank && Checks.card(s)) { return number(s, c) }
        switch c {
        case .person: out = person(s)
        case .email: out = email(s)
        case .username: out = login(s)
        case .phone: out = phone(s)
        case .address: out = address(s)
        case .place: out = town(s)
        case .organization: out = organization(s)
        case .birthDate: out = shifted(s, by: birthShift(s)) ?? masked(s, "date")
        case .date: out = shifted(s, by: dateShift) ?? masked(s, "date")
        case .bank: out = bank(s)
        case .idNumber, .plate: out = masked(s, c.rawValue)
        case .device: out = device(s)
        case .network: out = network(s)
        case .link: out = link(s)
        case .secret: out = secret(s)
        case .coordinates: out = coordinates(s)
        case .money: out = money(s)
        case .custom: out = "\(L("Term", "Begriff"))\(next("custom"))"
        case .face, .code, .metadata, .voice: out = "[\(c.label)]"
        }
        return out
    }

    /// Only digits, as in a number field.
    private static func isBare(_ s: String) -> Bool { s.first != "0" && s.allSatisfy { $0.isASCII && $0.isNumber } && !s.isEmpty }

    private func next(_ name: String) -> Int { counters[name, default: 0] += 1; return counters[name]! }

    // Names keep their parts apart: "Anna Falk", "Frau Falk", "A. Falk" and "anna.falk" stay the same person.
    private static let givenPool = "Alex Robin Kim Sam Charlie Jamie Toni Luca Noa Mika Sascha Nico Jona Casey Riley Quinn Avery Rowan Emery Skyler Finley Marlin Sage Reese Ariel Eden Jules Remy Shay Ellis Lou Kit Blair Dana Lane Nikita Elia Janne Kaya Bente Eike Friedel Gerrit Helge Heike Inge Juno Kerry Lenny Maris Neo Ola Pim Rene Sidney Tomke Ulli Vanja Wren Yael Zion".split(separator: " ").map(String.init)
    private static let familyPool = "Winter Sommer Berg Birke Amsel Brook Marsh Rivers Fields Linden Ahorn Stein Kiefer Reiher Falter Sperling Distel Moor Heide Tanne Ulme Weiher Hafer Mohn Rabe Dachs Luchs Specht Fink Kranich Forelle Quelle Nebel Sturm Regen Frost Mond Stern Komet Orion Vega Lyra Harper Hollis Archer Fletcher Cooper Mercer Porter Sawyer Thatcher Wainwright Ashby Colby Denby Farnham Granby Hadley Kirby Langley Milby Norby Oakley Penrose Ridley Selby Thornby Upton Varley Whitby Yardley Barlow Calder Drayton Elmsworth".split(separator: " ").map(String.init)
    private static let firmPool = "Nordstern Orbit Lumen Quarz Zenit Delphin Vela Kobalt Pinie Granit Saphir Komet Albatros Horizont Kompass Leuchtturm Morgentau Polaris Rubin Seerose Topas Ultramarin Windrad Xenon Zeder Bernstein Citrin Dahlie Enzian Fjord Gletscher Hibiskus Indigo Jaspis Koralle Lavendel Magnolie Nautilus Opal Pegasus Quelle Romantik Smaragd Turmalin Umbra Violett Wacholder Zirkon".split(separator: " ").map(String.init)
    private static let townPool: [String] = AppLanguage.isGerman
        ? "Musterstadt Beispielhausen Probedorf Testheim Neumusterberg Altbeispiel Demotal Musterbach Beispielfurt Probenau Testkirchen Musterau Demohofen Beispielwald Probstmuster".split(separator: " ").map(String.init)
        : "Sampleton Exampleville Testford Demobury Placeholm Mockfield Sampleham Exampleton Testbridge Demowick Sampleford Mockhaven Examplemouth Testwell Demoton".split(separator: " ").map(String.init)

    private func draw(_ pool: [String], _ name: String) -> String {
        if pools[name] == nil { pools[name] = pool.shuffled() }
        while let p = pools[name]!.popLast() { if !taken.contains(p.lowercased()), used.insert(p.lowercased()).inserted { return p } }
        // Large tables: pronounceable names without end.
        let a = ["Ba", "Be", "Bi", "Da", "De", "Do", "Fa", "Fe", "Ga", "Go", "Ha", "He", "Jo", "Ka", "Ke", "Ko", "La", "Le", "Li", "Lo", "Ma", "Me", "Mi", "Mo", "Na", "Ne", "No", "Pa", "Pe", "Ra", "Re", "Ro", "Sa", "Se", "So", "Ta", "Te", "To", "Va", "Vi", "Wa", "We", "Za", "Zo"], b = ["ba", "be", "da", "den", "del", "fa", "gor", "ka", "la", "len", "li", "ma", "mer", "na", "ner", "nis", "ra", "ren", "ri", "sa", "sen", "ta", "ten", "ti", "va", "vin", "wa", "zo"], c = ["nd", "n", "r", "s", "l", "ck", "rt", "mann", "berg", "sen", "ner", "ow", "in", "o", "a", "ell"]
        while true { var s = a.randomElement()! + b.randomElement()!; if used.count > 800 { s += b.randomElement()! }; s += c.randomElement()!; if !taken.contains(s.lowercased()), used.insert(s.lowercased()).inserted { return s } }
    }

    private static let particles: Set<String> = ["von", "van", "de", "der", "den", "zu", "zum", "di", "del", "della", "la", "le", "da", "dos", "al", "el", "ten", "ter", "und", "and", "dr", "prof", "med", "phil", "rer", "nat", "jur", "dipl", "ing", "herr", "herrn", "frau", "mr", "mrs", "ms", "miss", "jr", "sr", "mba", "msc", "bsc", "familie", "family", "geb"]

    private func nameToken(_ t: String, family: Bool) -> String {
        let low = t.lowercased(); if let m = nameTokens[low] { return m }; let family = isFamily[low] ?? family
        let m = draw(family ? Self.familyPool : Self.givenPool, family ? "family" : "given"); nameTokens[low] = m; return m
    }
    private func styled(_ new: String, like old: String) -> String {
        if old.count > 1, old == old.uppercased(), old != old.lowercased() { return new.uppercased() }
        return old == old.lowercased() && old != old.uppercased() ? new.lowercased() : new
    }

    private func person(_ s: String) -> String {
        // Initials such as "TK" in comments stay initials.
        if s.count <= 3, s.count > 1, s.allSatisfy({ $0.isUppercase }), isFamily[s.lowercased()] == nil, nameTokens[s.lowercased()] == nil { return initials(s) }
        // Learn the full names first, so "Falk" alone is known to be a surname.
        var tokens: [(text: String, isWord: Bool)] = [], word = ""
        for ch in s { if ch.isLetter || ch == "'" || ch == "’" { word.append(ch) } else { if !word.isEmpty { tokens.append((word, true)); word = "" }; tokens.append((String(ch), false)) } }
        if !word.isEmpty { tokens.append((word, true)) }
        let at = tokens.indices.filter { tokens[$0].isWord }
        func isDot(_ i: Int) -> Bool { i + 1 < tokens.count && tokens[i + 1].text == "." }
        let real = at.filter { i in
            let w = tokens[i].text, low = w.lowercased(); guard w.count > 1 else { return false }; guard Self.particles.contains(low) else { return true }
            // "Phil Falk" and "Anna Le": here the small word is the name itself.
            return !isDot(i) && w.first!.isUppercase && at.count > 1 && (i == at.first && ["phil", "al", "nat", "le"].contains(low) || i == at.last && Self.link.contains(low))
        }
        let inverted = s.contains(","), familyAt = inverted ? real.first : real.last
        var out = ""
        for (i, t) in tokens.enumerated() {
            guard t.isWord else { out += t.text; continue }
            if real.contains(i) {
                let single = real.count == 1
                let family = single ? !Names.given.contains(t.text.lowercased()) : i == familyAt || (t.text != tokens[familyAt!].text && i > 0 && tokens[i - 1].text == "-" && familyAt == real.last && i > (real.last ?? 0) - 3 && real.count > 2)
                out += styled(nameToken(t.text, family: family), like: t.text)
            } else if t.text.count == 1, t.text == t.text.uppercased() || isDot(i) || i == at.first || i == at.last {
                // "A. Falk" keeps the first letter of Anna's stand-in, if Anna is known.
                let surname = familyAt.map { tokens[$0].text.lowercased() } ?? ""
                let known = firstNames[surname]?.first { $0.hasPrefix(t.text.lowercased()) }
                out += styled(known.map { String(nameToken($0, family: false).prefix(1)) } ?? letter(t.text, next: surname), like: t.text)
            } else { out += t.text }
        }
        return out
    }
    private func initials(_ s: String) -> String {
        if let m = made["initials|" + s] { return m }; let low = s.lowercased(); var out = ""
        // Somebody we know: those of the stand-in.
        let people = low.count == 2 ? firstNames.filter { $0.key.hasPrefix(low.suffix(1)) }.flatMap { last, firsts in Set(firsts).filter { $0.hasPrefix(low.prefix(1)) }.map { ($0, last) } } : []
        if people.count == 1 { out = (nameToken(people[0].0, family: false).prefix(1) + nameToken(people[0].1, family: true).prefix(1)).uppercased() }
        let letters = Array("YZXWVQUKJHGFDCBAEILMNOPRST")
        for _ in 0..<2_000 where out.isEmpty || out == s || taken.contains(out.lowercased()) && people.count != 1 || used.contains("initials|" + out) { var n = next("initials\(s.count)") - 1; out = s.count == 2 ? "X" : "XY"; out.append(letters[n % 26]); n /= 26; if n > 0 { out = String(letters[(n + 2) % 26]) + out.dropFirst() } }
        used.insert("initials|" + out); made["initials|" + s] = out; return out
    }
    /// The small words inside a name.
    private static let link: Set<String> = ["von", "van", "de", "der", "den", "zu", "di", "del", "la", "le", "da", "dos", "al", "el", "ten"]
    /// "B. Lindemann" and "C. Lindemann" stay two people, even when nobody knows what B and C stand for.
    private func letter(_ old: String, next name: String) -> String {
        let old = old.uppercased(), key = "letter|\(old)|\(name)"; if let m = made[key] { return m }
        let pool = "XYZWVUQKJHGFDCBAEILMNOPRST".map(String.init).filter { $0 != old }, m = pool.first { letters[name]?.contains($0) != true } ?? pool[0]; letters[name, default: []].insert(m); made[key] = m; return m
    }

    private var letters: [String: Set<String>] = [:]

    private var logins: [String: String] = [:]
    /// Two accounts never become the same one: a table may allow every name only once.
    private func login(_ s: String) -> String {
        let base = user(s); var out = base, n = 2, low = s.lowercased(); if low.hasPrefix("@") { low.removeFirst() }
        while let other = logins[out.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@"))], other != low { out = "\(base)\(n)"; n += 1 }
        logins[out.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@"))] = low; return out
    }

    private func user(_ s: String) -> String {
        let low = s.lowercased()
        // Made of a name we know: rebuild it from the stand-ins.
        if let u = userNames[low] {
            let x = nameToken(u.first, family: false).lowercased(), y = nameToken(u.last, family: true).lowercased()
            return [x + y, x.prefix(1) + y, y + x.prefix(1), x + y.prefix(1), y + x][u.form]
        }
        let words = low.split(whereSeparator: { !$0.isLetter }).map(String.init)
        // "h.obermoser" gets the first letter of Henrike's stand-in, not her own.
        func initial(_ w: String) -> String {
            if let first = words.lazy.compactMap({ self.firstNames[$0]?.first { $0.hasPrefix(w.lowercased()) } }).first { return String(nameToken(first, family: false).prefix(1)) }
            // "anna.o"
            if let last = words.lazy.compactMap({ first in self.firstNames.first { $0.key.hasPrefix(w.lowercased()) && $0.value.contains(first) }?.key }).first { return String(nameToken(last, family: true).prefix(1)) }
            return letter(w, next: words.first { $0.count > 1 } ?? "")
        }
        var out = "", word = "", hit = false, unknown = false
        func flush() { guard !word.isEmpty else { return }; let low = word.lowercased(); if let m = nameTokens[low] ?? isFamily[low].map({ nameToken(low, family: $0) }) { out += styled(m, like: word); hit = true } else if word.count == 1 { out += styled(initial(word), like: word) } else { unknown = true }; word = "" }
        for ch in s { if ch.isLetter { word.append(ch) } else { flush(); if !ch.isNumber { out.append(ch) } } }
        flush()
        return hit && !unknown ? out : "\(s.hasPrefix("@") ? "@" : "")user\(next("user"))"
    }

    /// Names of machines that say nothing about whose they are.
    private static let commonHosts: Set<String> = ["www", "www2", "mail", "smtp", "imap", "pop", "pop3", "mx", "mx1", "mx2", "webmail", "ftp", "sftp", "api", "app", "apps", "web", "cdn", "static", "assets", "img", "images", "media", "docs", "help", "support", "status", "blog", "shop", "store", "news", "dev", "test", "staging", "stage", "prod", "demo", "beta", "admin", "portal", "login", "auth", "sso", "m", "ns", "ns1", "ns2", "vpn", "git", "db", "monitoring", "autodiscover"]
    private func domain(_ d: String) -> String {
        let low = d.lowercased(); if let m = domains[low] { return m }
        // Everybody has an address at these; "clara@" at two of them stays two addresses.
        if Detector.mailHosts.contains(low) { let n = next("mail"), m = n < 4 ? "example.\(["com", "net", "org"][n - 1])" : "mail\(n).example"; domains[low] = m; return m }
        // Subdomains stay below their domain, and two of them stay two.
        let parts = low.split(separator: ".").map(String.init), own = parts.count > 2 && parts.last!.count == 2 && ["co", "com", "org", "ac", "gov", "net", "edu", "or", "ne", "gv"].contains(parts[parts.count - 2]) ? 3 : 2
        if parts.count > own, !low.contains(":") {
            let parent = domain(parts.suffix(own).joined(separator: ".")), sub = parts.dropLast(own).joined(separator: ".")
            let m = (parts.dropLast(own).allSatisfy(Self.commonHosts.contains) ? sub : "sub\(next("sub|" + parent))") + "." + parent; domains[low] = m; return m
        }
        var m = "company\(next("domain")).example"; for _ in 0..<foundCount where !found.found(in: Array(m.utf8)).isEmpty { m = "company\(next("domain")).example" }; domains[low] = m; return m
    }

    private func email(_ s: String) -> String {
        let parts = s.components(separatedBy: CharacterSet(charactersIn: "@")); guard parts.count == 2 else { return "user\(next("user"))@example.com" }
        let local = parts[0]
        if ["info", "contact", "kontakt", "support", "office", "service", "sales", "hello", "noreply", "no-reply", "billing", "rechnung", "webmaster"].contains(local.lowercased()) { return "\(local)@\(domain(parts[1]))" }
        for sep in [".", "_", "-"] { let p = local.components(separatedBy: sep); if p.count == 2 { let a = p[0].lowercased(), b = p[1].lowercased(); if firstNames[b]?.contains(a) == true { _ = nameToken(a, family: false); _ = nameToken(b, family: true) } } }
        return "\(standIn(local, .username))@\(domain(parts[1]))"
    }

    private func phone(_ s: String) -> String {
        var chars = Array(s); let digits = chars.indices.filter { chars[$0].isNumber }; guard !digits.isEmpty else { return masked(s, "phone") }
        var keep = 0; let d = digits.map { chars[$0] }
        if s.trimmingCharacters(in: .whitespaces).hasPrefix("+") || s.hasPrefix("00") {
            let start = s.hasPrefix("00") ? 2 : 0, rest = d.dropFirst(start)
            keep = start + (rest.first == "1" || rest.first == "7" ? 1 : ["35", "37", "38", "42", "21", "22", "23", "24", "25", "26", "29", "50", "59", "67", "68", "69", "80", "85", "87", "88", "96", "97", "99"].contains(String(rest.prefix(2))) ? 3 : 2)
        } else if d.first == "0" { keep = 1 }
        if s.contains("(0)") { keep += 1 }
        let n = d.count - keep; guard n > 0 else { return masked(s, "phone") }
        let count = String(next("phone")), fill = n > 5 ? "555" : ""
        let body = String((fill + String(repeating: "0", count: max(0, n - fill.count - count.count)) + count).suffix(n))
        for (i, ch) in Swift.zip(digits.dropFirst(keep), body) { chars[i] = ch }
        return String(chars)
    }

    private static let zip = try! NSRegularExpression(pattern: "\\b(?:[A-Z]{1,2}-)?\\d{4,5}(?:-\\d{4})?\\b(?!\\s?[a-z]?$)|\\b[A-Z]{1,2}\\d[A-Z\\d]?\\s?\\d[A-Z]{2}\\b|^\\d{4,5}$")
    private func zipCode(_ s: String) -> String { Self.isBare(s) ? number(s, .address) : masked(s, "zip") }
    private func address(_ s: String) -> String {
        let n = next("address"), t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.allSatisfy({ $0.isNumber || $0 == "-" || $0 == " " }) || t.count < 8 && t.contains(where: \.isNumber) && !t.contains(where: { $0.isLowercase && $0 != t.last }) { return zipCode(s) }
        var out: [String] = []; let german = !(t.first?.isNumber ?? false)
        // Work piece by piece, keeping commas and line breaks.
        let pieces = s.split(omittingEmptySubsequences: false) { $0 == "," || $0 == "\n" }.map(String.init)
        for (i, piece) in pieces.enumerated() {
            let p = piece.trimmingCharacters(in: .whitespaces), lead = String(piece.prefix { $0 == " " }); if p.isEmpty { out.append(piece); continue }
            let ns = p as NSString
            // "418 Juniper Street, Apt 3C": a flat stays a flat.
            if i > 0, let m = p.range(of: "^(?:Apt\\.?|Apartment|Unit|Suite|Ste\\.?|Flat|Floor|Room|Wohnung|Whg\\.?|App\\.?|Zimmer|Haus|Etage|Stock)(?=[ ]?#?\\d)|^#(?=\\d)", options: .regularExpression), !p.contains(",") { out.append(lead + p[m] + (p.hasPrefix("#") ? "1" : " 1")); continue }
            // "Lake Park, CA 90210": the town stands before the state.
            if !p.contains(where: \.isNumber), i + 1 < pieces.count, pieces[i + 1].range(of: "^\\s*[A-Z]{2}\\s+\\d{5}(?:-\\d{4})?\\s*$", options: .regularExpression) != nil { out.append(lead + town(p)); continue }
            if p.range(of: "^[A-Z]{2}\\s+\\d{5}(?:-\\d{4})?$", options: .regularExpression) != nil { out.append(lead + p.prefix(2) + " " + zipCode(String(p.dropFirst(2)).trimmingCharacters(in: .whitespaces))); continue }
            // "Lewisham SE13 7QX"
            if let m = p.range(of: "[A-Z]{1,2}\\d[A-Z\\d]?\\s\\d[A-Z]{2}$", options: .regularExpression), i > 0 || m.lowerBound > p.startIndex { let t = p[..<m.lowerBound].trimmingCharacters(in: .whitespaces); out.append(lead + (t.isEmpty ? "" : town(t) + " ") + zipCode(String(p[m]))); continue }
            if let m = Self.zip.firstMatch(in: p, range: NSRange(location: 0, length: ns.length)), pieces.count > 1 || m.range.location == 0 || ns.length - m.range.length - m.range.location > 3 {
                let code = zipCode(ns.substring(with: m.range)), before = ns.substring(to: m.range.location).trimmingCharacters(in: .whitespaces), after = ns.substring(from: m.range.location + m.range.length).trimmingCharacters(in: .whitespaces)
                var parts: [String] = []
                if !before.isEmpty { parts.append(before.contains(where: \.isNumber) ? L("Sample Street \(n)", "Musterstraße \(n)") : before.count == 2 ? before : town(before)) }
                parts.append(code); if !after.isEmpty { parts.append(town(after)) }
                out.append(lead + parts.joined(separator: " "))
            } else if p.contains(where: \.isNumber) || i == 0 { out.append(lead + (p.contains(where: \.isNumber) ? (german ? L("Sample Street \(n)", "Musterstraße \(n)") : "\(n) \(L("Sample Street", "Musterstraße"))") : L("Sample Street", "Musterstraße"))) }
            else { out.append(lead + (p.count == 2 && p == p.uppercased() ? p : town(p))) }
        }
        var result = "", at = 0
        for ch in s where ch == "," || ch == "\n" { result += out[at] + String(ch); at += 1 }
        return result + out[at]
    }

    private func town(_ s: String) -> String {
        let key = "town|\(s.lowercased())"; if let m = made[key] { return styled(m, like: s) }
        let m = draw(Self.townPool, "town"); made[key] = m; return styled(m, like: s)
    }

    private static let firmKind = try! NSRegularExpression(pattern: "(Grundschule|Realschule|Gesamtschule|Schule|Gymnasium|Klinik|Klinikum|Krankenhaus|Universität|Hochschule|Stiftung|Apotheke|Praxis|Kanzlei|Autohaus|Verein|University|College|Hospital|Infirmary|Clinic|High School|Elementary School|Academy|Institute|Bank|Sparkasse|Volksbank|Amtsgericht|Finanzamt|Stadtwerke|Kindergarten|Kita)", options: [])
    private func organization(_ s: String) -> String {
        let ns = s as NSString, whole = NSRange(location: 0, length: ns.length)
        let form = Detector.legalForm.firstMatch(in: s, range: whole).map { ns.substring(with: $0.range) } ?? ""
        let core = (form.isEmpty ? s : String(s.dropLast(form.count))).trimmingCharacters(in: .whitespaces), key = "firm|\(core.lowercased())"
        var base = made[key] ?? ""; if base.isEmpty { base = draw(Self.firmPool, "firm"); made[key] = base }
        if let m = Self.firmKind.firstMatch(in: core, range: NSRange(location: 0, length: (core as NSString).length)) {
            let kind = (core as NSString).substring(with: m.range); base = m.range.location == 0 ? "\(kind) \(base)" : core.contains("-" + kind) ? "\(base)-\(kind)" : "\(base) \(kind)"
        }
        return styled(base, like: core) + form
    }

    // MARK: Dates

    private var birthShifts: [String: Int] = [:]
    private func birthShift(_ s: String) -> Int { let k = s.filter(\.isNumber); if let b = birthShifts[k] { return b }; let b = Int.random(in: 90...1100) * (Bool.random() ? 1 : -1); birthShifts[k] = b; return b }
    private static let monthNames: [[String]] = [["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"], ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"], ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"], ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]]
    private static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

    private func shifted(_ s: String, by days: Int) -> String? {
        func has(_ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
        // "19840317", "1984" and "1984-03-17T00:00:00Z"
        if has("^(?:19|20)\\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\\d|3[01])$") { return shifted("\(s.prefix(4))-\(s.dropFirst(4).prefix(2))-\(s.suffix(2))", by: days)?.replacingOccurrences(of: "-", with: "") }
        if has("^(?:19|20)\\d{2}$") { return "\(Int(s)! + days.signum() * max(1, abs(days) / 365))" }
        if let time = s.range(of: "(?<=\\d)[T ]\\d{1,2}:\\d{2}.*$", options: .regularExpression) {
            // Midnight; with AM or PM that is 12:00.
            var t = s[time].map { $0.isNumber ? "0" : String($0) }.joined(); if t.range(of: "\\d\\s?[ap]\\.?m\\b", options: [.regularExpression, .caseInsensitive]) != nil { t = t.replacingOccurrences(of: "^(.)0{1,2}", with: "$112", options: .regularExpression) }
            return shifted(String(s[..<time.lowerBound]), by: days).map { $0 + t }
        }
        // "1984-03" and "03/1984"
        if has("^(?:19|20)\\d{2}[-/.](?:0[1-9]|1[0-2])$") { return shifted(s + s.dropFirst(4).prefix(1) + "15", by: days).map { String($0.dropLast(3)) } }
        if has("^(?:0?[1-9]|1[0-2])[-/.](?:19|20)\\d{2}$") { let m = s.dropLast(5); return shifted("\(s.suffix(4))-\(m)-15", by: days).map { let p = $0.split(separator: "-"); return String(p[1]) + String(s.dropLast(4).suffix(1)) + String(p[0]) } }
        // Longer ones are no dates, whatever the column says.
        guard !has("\\d{9}") else { return nil }
        // Numbers and month names with their positions.
        let ns = s as NSString; var numbers: [(Int, NSRange)] = []
        try! NSRegularExpression(pattern: "\\d+").enumerateMatches(in: s, range: NSRange(location: 0, length: ns.length)) { m, _, _ in if let m { numbers.append((Int(ns.substring(with: m.range))!, m.range)) } }
        var month: (Int, NSRange, [String], Bool)?
        for list in Self.monthNames { for (i, name) in list.enumerated() {
            for (candidate, short) in name.count == 3 ? [(name, writesShortMonths)] : [(name, false), (String(name.prefix(3)), true)] {
                // "Nov. 14, 2026" is English, "14. Nov. 2026" is German.
                let r = ns.range(of: candidate, options: [.caseInsensitive]); if r.location != NSNotFound, month == nil || r.length > month!.1.length || r.length == month!.1.length && list[0] == "January" && !has("\\d\\.") { month = (i + 1, r, list, short) }
            }
        } }
        var y: (Int, NSRange), m: (Int, NSRange)?, d: (Int, NSRange)
        if let month, numbers.count == 1, numbers[0].1.length == 4 {
            // "March 1984"
            guard let date = Self.calendar.date(from: DateComponents(year: numbers[0].0, month: month.0, day: 15)), let new = Self.calendar.date(byAdding: .day, value: days, to: date) else { return nil }
            let c = Self.calendar.dateComponents([.year, .month], from: new), name = month.2[c.month! - 1], out = ns.mutableCopy() as! NSMutableString
            for (r, t) in [(numbers[0].1, "\(c.year!)"), (month.1, styled(month.3 && month.1.length == 3 ? String(name.prefix(3)) : name, like: ns.substring(with: month.1)))].sorted(by: { $0.0.location > $1.0.location }) { out.replaceCharacters(in: r, with: t) }; return out as String
        }
        if let month { guard numbers.count == 2 else { return nil }; let yi = numbers[0].0 > 31 ? 0 : 1; y = numbers[yi]; d = numbers[1 - yi]; m = (month.0, month.1) }
        else {
            guard numbers.count == 3 else { return nil }
            if numbers[0].1.length == 4 { y = numbers[0]; m = numbers[1]; d = numbers[2] }
            else { y = numbers[2]; let us = s.contains("/") && numbers[0].0 <= 12 && (numbers[1].0 > 12 || monthFirst); m = us ? numbers[0] : numbers[1]; d = us ? numbers[1] : numbers[0] }
        }
        guard let mm = m else { return nil }
        let short = y.1.length == 2, year = short ? (y.0 > 30 ? 1900 : 2000) + y.0 : y.0
        guard let date = Self.calendar.date(from: DateComponents(year: year, month: mm.0, day: d.0)), let new = Self.calendar.date(byAdding: .day, value: days, to: date) else { return nil }
        let c = Self.calendar.dateComponents([.year, .month, .day], from: new)
        func pad(_ v: Int, _ r: NSRange, _ old: Int) -> String { r.length == 2 && (old < 10 || v < 10) ? String(format: "%02d", v) : "\(v)" }
        var edits: [(NSRange, String)] = [(y.1, short ? String(format: "%02d", c.year! % 100) : "\(c.year!)"), (d.1, d.1.length == 1 ? "\(c.day!)" : pad(c.day!, d.1, d.0))]
        if let month { let name = month.2[c.month! - 1]; edits.append((month.1, styled(month.3 && month.1.length == 3 ? String(name.prefix(3)) : name, like: ns.substring(with: month.1)))) }
        else { edits.append((mm.1, mm.1.length == 1 ? "\(c.month!)" : pad(c.month!, mm.1, mm.0))) }
        let out = ns.mutableCopy() as! NSMutableString
        for (r, t) in edits.sorted(by: { $0.0.location > $1.0.location }) { out.replaceCharacters(in: r, with: t) }
        return out as String
    }

    // MARK: Numbers with a shape

    /// "0x52908400…" and "8f14e45f…" stay numbers in hexadecimal.
    private func hex(_ s: String, _ counter: String) -> String? {
        let head = s.hasPrefix("0x") ? 2 : 0, body = s.dropFirst(head); guard body.count >= 16, body.allSatisfy(\.isHexDigit), body.contains(where: \.isLetter) else { return nil }
        let n = String(next(counter), radix: 16); return s.prefix(head) + String(repeating: "0", count: body.count - n.count) + n
    }
    /// Zeros with a counter at the end; short letter groups in front stay ("KD-884213" → "KD-000001").
    private func masked(_ s: String, _ counter: String) -> String {
        for _ in 0..<1000 {
            let n = String(next(counter)); var chars = Array(s); let digits = chars.indices.filter { chars[$0].isNumber }
            let prefixEnd = chars.firstIndex(where: { !$0.isLetter }) ?? chars.count
            let keepsPrefix = prefixEnd <= 4 && prefixEnd < chars.count && !(chars[prefixEnd].isNumber && prefixEnd == 1) && counter != Category.plate.rawValue
            for i in chars.indices where chars[i].isLetter && !(keepsPrefix && i < prefixEnd) { chars[i] = chars[i].isUppercase ? "X" : "x" }
            let body = String((String(repeating: "0", count: max(0, digits.count - n.count)) + n).suffix(max(digits.count, 1)))
            for (i, c) in Swift.zip(digits, body) { chars[i] = c }
            // A bare number stays one: 4711 becomes 1001, not 0001.
            if digits.count == chars.count || counter == "zip", chars[0] == "0", !s.hasPrefix("0") { chars[0] = "1" }
            if chars.count == 17, Checks.vin(s), let c = Array("0123456789X").first(where: { var v = chars; v[8] = $0; return Checks.vin(String(v)) }) { chars[8] = c }
            var out = String(chars); if digits.isEmpty { out = "\(String(out.prefix(12)))\(n)" }
            if out != s, !taken.contains(out), used.insert("\(counter)|\(out)").inserted { return out }
        }
        var n = next(counter); while taken.contains(String(n)) { n = next(counter) }
        return "\(s.map { $0.isLetter ? "X" : $0.isNumber ? "0" : $0 }.map(String.init).joined())-\(n)"
    }
    private func number(_ s: String, _ c: Category) -> String {
        let key = "num|\(c.rawValue)|\(s)"; if let m = made[key] { return m }
        if c == .device, s.count == 15, Self.isBare(s), Checks.luhn(s) { let head = number(String(s.dropLast()), c), m = head + String((0...9).first { Checks.luhn(head + "\($0)") } ?? 0); made[key] = m; return m }
        // Same number of digits, no zero in front: 884213 → 100001. Never a number that is in the file: it would be somebody else's, or the same again.
        // 129.5 stays a number with one decimal: 100.1.
        let digits = max(1, min(s.filter(\.isNumber).count, 18)), least = digits == 1 ? 0 : Int(pow(10, Double(digits - 1))), space = digits == 1 ? 10 : least * 9
        func laidOut(_ v: Int) -> String { var it = String(v).makeIterator(); return s.contains("e") || s.contains("E") ? String(v) : String(s.map { $0.isNumber ? it.next() ?? "0" : $0 }) }
        for mayBeTaken in [false, true] {
            for _ in 0..<min(space, 20_000) {
                let n = next("num\(digits)\(mayBeTaken)"), out = laidOut(least + (mayBeTaken ? n * 7 + mix : n) % space)
                if out != s, mayBeTaken || digits < 3 || !taken.contains(out), used.insert("num\(c.rawValue)|\(out)").inserted { made[key] = out; return out }
            }
        }
        // More different numbers than there are with so few digits: then it gets longer.
        let out = "\(least * 10 + next("num+" + c.rawValue))"; made[key] = out; return out
    }
    /// A point in the sea where nobody lives, another one for every place: 45.5152 → 0.0001.
    private func coordinate(_ s: String) -> String {
        let key = "coordinate|\(s)"; if let m = made[key] { return m }
        let decimals = min(s.split(separator: ".").dropFirst().first?.prefix { $0.isNumber }.count ?? 0, 15), scale = Int(pow(10, Double(decimals))); var out = s
        // In a file that was anonymized before, 0.0001 is somebody's place already.
        for _ in 0..<min(80 * scale, foundCount + 20) { let n = next("coordinate\(decimals)") % (80 * scale); out = decimals == 0 ? "\(n)" : "\(n / scale)." + String(String(scale + n % scale).dropFirst()); if out != s, !taken.contains(out), found.found(in: Array(out.utf8)).isEmpty { break } }
        made[key] = out; return out
    }
    private func coordinates(_ s: String) -> String {
        if s.contains("°") || !s.contains(".") {
            // 48°08'14.2"N → 00°00'00.1"N: counted up from the seconds, so that two places stay two.
            var c = Array(s), n = next("degrees"), groups: [Range<Int>] = []
            for i in c.indices where c[i].isNumber { if let l = groups.last, l.upperBound == i { groups[groups.count - 1] = l.lowerBound..<i + 1 } else { groups.append(i..<i + 1) } }
            for g in groups.reversed() { let most = Int(pow(10, Double(min(g.count, 6)))), cap = g.lowerBound > 0 && c[g.lowerBound - 1] == "." ? most : min(most, 60); let t = Array(String(repeating: "0", count: g.count) + String(n % cap)).suffix(g.count); n /= cap; for (i, d) in Swift.zip(g, t) { c[i] = d } }
            return String(c)
        }
        var out = "", number = ""; func flush() { if number.contains(where: \.isNumber) { out += coordinate(number) } else { out += number }; number = "" }
        for c in s { if c.isNumber || c == "." || (c == "-" || c == "+") && number.isEmpty { number.append(c) } else { flush(); out.append(c) } }; flush(); return out
    }
    /// Every amount gets another one with as many digits: "250 €" → "101 €", "1.250,50 €" → "1.001,50 €". The same amount stays the same, however it is written, and no new one is in the file.
    private func money(_ s: String) -> String {
        if s.contains("e") || s.contains("E"), Double(s) != nil { return number(s, .money) }
        let c = Array(s), digits = c.indices.filter { c[$0].isNumber }; guard let first = digits.first else { return masked(s, "money") }
        // Cents: one or two digits behind the last mark; in a number field as many as there are.
        let mark = c.indices.last { (c[$0] == "." || c[$0] == ",") && $0 > first && $0 + 1 < c.count && c[$0 + 1].isNumber }, tail = mark.map { m in digits.filter { $0 > m } } ?? [], isPlain = Double(s) != nil
        let cents = (1...2).contains(tail.count) || isPlain ? tail : [], whole = digits.filter { !cents.contains($0) }, hasCents = cents.contains { c[$0] != "0" }
        let size = String(whole.map { c[$0] }.drop { $0 == "0" }).count, least = size < 2 ? 0 : Int(pow(10, Double(min(size, 17) - 1)))
        let value = String(whole.map { c[$0] }.drop { $0 == "0" }) + "." + String(String(cents.map { c[$0] }).reversed().drop { $0 == "0" }.reversed())
        func laidOut(_ n: Int) -> String {
            var new = Array(String(n)); let extra = max(0, new.count - whole.count); new = Array(repeating: "0", count: max(0, whole.count - new.count)) + new
            var out = c; for (k, i) in cents.enumerated() { out[i] = hasCents && k == 0 ? "5" : "0" }
            for (k, i) in whole.enumerated() { out[i] = new[k + extra] }; if extra > 0 { out.insert(contentsOf: new.prefix(extra), at: first) }; return String(out)
        }
        func isFree(_ t: String) -> Bool { t != s && !taken.contains(t) && (foundCount == 0 || found.found(in: Array(t.utf8)).isEmpty) }
        if let n = numbers["amount|" + value], isFree(laidOut(n)) { return laidOut(n) }
        for _ in 0..<(foundCount + 20) { let n = least + next("amount\(size)"); if isFree(laidOut(n)) { numbers["amount|" + value] = n; return laidOut(n) } }
        return laidOut(least + next("amount\(size)"))
    }

    private func bank(_ s: String) -> String {
        let compact = s.filter { $0.isLetter || $0.isNumber }
        func relaid(_ new: String) -> String { var it = new.makeIterator(); return String(s.map { ($0.isLetter || $0.isNumber) ? it.next() ?? "0" : $0 }) }
        if Checks.iban(s) {
            let country = String(compact.prefix(2)).uppercased(), body = compact.dropFirst(4), n = String(next("iban"))
            let test = Array("TEST"); var li = 0
            var chars = body.map { c -> Character in if c.isLetter { defer { li += 1 }; return test[li % 4] }; return "0" }
            for (at, ch) in Swift.zip(chars.indices.reversed().filter { chars[$0].isNumber }, n.reversed()) { chars[at] = ch }
            let new = String(chars), check = 98 - Checks.mod97(new + country + "00")
            return relaid(country + String(format: "%02d", check) + new)
        }
        if Checks.card(s) {
            let n = String(next("card")), len = compact.count
            // What kind of card it is stays: one digit for Visa, four for some others.
            for kept in [1, 2, 4] {
                let start = String(compact.prefix(kept)), head = start + String(repeating: "0", count: max(0, len - 1 - start.count - n.count)) + n
                let new = head + String((0...9).first { Checks.luhn(head + "\($0)") } ?? 0); if Checks.card(new) { return relaid(new) }
            }
        }
        if compact.count == 8 || compact.count == 11, compact.prefix(6).allSatisfy(\.isLetter) {
            // "COBADEFF" and "COBADEFFXXX" are the same bank.
            let key = "bic|" + compact.prefix(8).uppercased(); var head = made[key] ?? ""
            if head.isEmpty { let n = next("bic"), a = Array("TUVWXYZABCDEFGHIJKLMNOPQRS"), two = String(n % 1296, radix: 36, uppercase: true); head = "TES\(a[n / 1296 % 26])" + compact.dropFirst(4).prefix(2).uppercased() + (two.count < 2 ? "0" : "") + two; made[key] = head }
            let branch = compact.dropFirst(8).uppercased(); return relaid(head + (branch.isEmpty || branch == "XXX" ? branch : String(String(1000 + next("branch") % 1000).suffix(3))))
        }
        if s.hasPrefix("bc1"), s.count > 20 { let n = String(next("bitcoin")); return "bc1q" + String(repeating: "x", count: s.count - 4 - n.count) + n }
        return hex(s, "bank") ?? masked(s, "bank")
    }

    private func device(_ s: String) -> String {
        if s.count == 36, s.filter({ $0 == "-" }).count == 4 {
            let u = String(format: "00000000-0000-4000-8000-%012x", next("uuid")); return s == s.uppercased() && s.contains(where: \.isLetter) ? u.uppercased() : u
        }
        return hex(s, "device") ?? masked(s, "device")
    }

    private func network(_ s: String) -> String {
        // An address stays an address, also one of the made-up kind, and keeps its port or the size of its network.
        if let m = s.range(of: "^\\d{1,3}(?:\\.\\d{1,3}){3}(?=[:/]\\d+$)", options: .regularExpression) { return standIn(String(s[m]), .network) + s[m.upperBound...] }
        if s.range(of: "^\\d{1,3}(?:\\.\\d{1,3}){3}$", options: .regularExpression) != nil {
            if s.range(of: "^(?:10\\.|192\\.168\\.|172\\.(?:1[6-9]|2\\d|3[01])\\.|100\\.(?:6[4-9]|[7-9]\\d|1[01]\\d|12[0-7])\\.|169\\.254\\.)", options: .regularExpression) != nil { let n = next("lan"); return "10.0.\(n / 250).\(n % 250 + 1)" }
            let n = next("ip") - 1, nets = ["192.0.2", "198.51.100", "203.0.113"]; return n < 750 ? "\(nets[n / 250]).\(n % 250 + 1)" : "10.\(n / 62500 % 200 + 20).\(n / 250 % 250).\(n % 250 + 1)"
        }
        if s.contains("::") || s.filter({ $0 == ":" }).count > 5, let slash = s.range(of: "/\\d{1,3}$", options: .regularExpression) { return standIn(String(s[..<slash.lowerBound]), .network) + s[slash] }
        var six = in6_addr(); if s.contains(":"), inet_pton(AF_INET6, String(s.prefix { $0 != "%" }), &six) == 1 { return "2001:db8::\(String(next("ip6"), radix: 16))" }
        let hex = s.filter(\.isHexDigit)
        if hex.count == 12, s.count == 17 { let n = next("mac"), sep = String(s[s.index(s.startIndex, offsetBy: 2)]); let m = ["02", "00", "00", String(format: "%02x", n >> 16 & 255), String(format: "%02x", n >> 8 & 255), String(format: "%02x", n & 255)].joined(separator: sep); return s == s.uppercased() ? m.uppercased() : m }
        if s.hasPrefix("\\\\") { return "\\\\server\(next("host"))" }
        if let dot = s.lastIndex(of: "."), !s.contains("@"), s[dot...].count > 3 { let suffix = [".local", ".lan", ".internal", ".intranet", ".corp", ".fritz.box", ".home.arpa", ".localdomain"].first { s.lowercased().hasSuffix($0) }; return suffix.map { "host\(next("host"))\($0)" } ?? domain(s) }
        return "host\(next("host"))"
    }

    private func link(_ s: String) -> String {
        guard let host = Patterns.host(of: s) else { return "https://example.com/\(next("link"))" }
        let isIP = host.range(of: "^\\d{1,3}(?:\\.\\d{1,3}){3}$", options: .regularExpression) != nil
        let scheme = s.range(of: "://").map { String(s[..<$0.upperBound]) } ?? ""
        var rest = Substring(s); if let r = s.range(of: "://") { rest = s[r.upperBound...] }
        // The port says which program answers there.
        let port = rest.range(of: "^[^/?#]*?:\\d{2,5}(?=[/?#]|$)", options: .regularExpression).map { String(rest[$0].split(separator: ":").last!) }, new = (isIP ? standIn(host, .network) : domain(host)) + (port.map { ":" + $0 } ?? "")
        let hasPath = rest.contains("/") && rest.last != "/" || rest.contains("?")
        if scheme.isEmpty, !hasPath { return (s.lowercased().hasPrefix("www.") ? "www." : "") + new }
        return "\(scheme)\(new)\(hasPath ? "/page\(next("link"))" : rest.last == "/" ? "/" : "")"
    }

    /// What everybody knows about a key: who made it.
    private static let keyKinds = ["sk_live_", "sk_test_", "pk_live_", "pk_test_", "rk_live_", "rk_test_", "sk-ant-", "sk-proj-", "sk-", "github_pat_", "ghp_", "gho_", "ghu_", "ghs_", "ghr_", "glpat-", "xoxb-", "xoxp-", "xoxa-", "xoxs-", "AKIA", "ASIA", "AIza", "ya29.", "SG.", "npm_", "pypi-", "whsec_", "eyJ", "$2a$", "$2b$", "$2y$"]
    private func secret(_ s: String) -> String {
        if s.hasPrefix("-----BEGIN"), let end = s.range(of: "-----", range: s.index(s.startIndex, offsetBy: 6)..<s.endIndex) {
            let head = String(s[..<end.upperBound]); return "\(head)\nREDACTED\n\(head.replacingOccurrences(of: "BEGIN", with: "END"))"
        }
        if s.contains(":"), !s.contains(" "), !s.contains("/"), s.count < 80 { return "user\(next("user")):REDACTED" }
        if s.hasPrefix("https://") { return "https://example.com/webhook\(next("secret"))" }
        if s.allSatisfy(\.isNumber) { return masked(s, "pin") }
        if let h = hex(s, "secret") { return h }
        // A long key keeps its kind, its length and its dots. Of a password even the length would be a hint: in keys letters and digits are mixed.
        let head = Self.keyKinds.first { s.hasPrefix($0) } ?? "", letters = s.filter { $0.isLetter || $0.isNumber }, changes = Swift.zip(letters, letters.dropFirst()).count { $0.isNumber != $1.isNumber }
        if s.count >= 20, !head.isEmpty || changes > 2 || s.count > 31 && changes > 0 && s.contains(where: { "+/=".contains($0) }), s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-.+/=$~:".contains($0)) }) {
            let n = String(next("secret")); var c = Array(s); for i in c.indices.dropFirst(head.count) where c[i].isLetter || c[i].isNumber { c[i] = "X" }
            for (i, d) in Swift.zip(c.indices.reversed().filter { c[$0] == "X" && $0 >= head.count }, n.reversed()) { c[i] = d }; return String(c)
        }
        return "REDACTED-\(next("secret"))"
    }
}
