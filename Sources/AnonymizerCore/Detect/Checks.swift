import Foundation

/// Check digits. They keep ordinary numbers from being mistaken for card or account numbers.
enum Checks {
    static func digits(_ s: String) -> [Int] { s.compactMap(\.wholeNumberValue) }

    /// The number on a German health insurance card: a letter, eight digits and a check digit.
    static func healthInsurance(_ s: String) -> Bool {
        guard s.count == 10, let a = s.unicodeScalars.first?.value, (65...90).contains(a) else { return false }; let n = Int(a) - 64, d = [n / 10, n % 10] + digits(String(s.dropFirst())); guard d.count == 11 else { return false }
        return d.dropLast().enumerated().reduce(0) { let x = $1.element * ($1.offset % 2 == 0 ? 1 : 2); return $0 + (x > 9 ? x - 9 : x) } % 10 == d[10]
    }

    static func luhn(_ s: String) -> Bool {
        let d = digits(s); guard d.count > 1 else { return false }
        var sum = 0
        for (i, x) in d.reversed().enumerated() { sum += i % 2 == 0 ? x : (x * 2 > 9 ? x * 2 - 9 : x * 2) }
        return sum % 10 == 0
    }

    static func mod97(_ s: String) -> Int {
        var r = 0
        for ch in s.uppercased() {
            if let n = ch.wholeNumberValue { r = (r * 10 + n) % 97 }
            else if let a = ch.asciiValue, a >= 65, a <= 90 { r = (r * 100 + Int(a) - 55) % 97 }
        }
        return r
    }
    static let ibanLengths: [String: Int] = ["AD": 24, "AE": 23, "AL": 28, "AT": 20, "AZ": 28, "BA": 20, "BE": 16, "BG": 22, "BH": 22, "BR": 29, "BY": 28, "CH": 21, "CR": 22, "CY": 28, "CZ": 24, "DE": 22, "DK": 18, "DO": 28, "EE": 20, "EG": 29, "ES": 24, "FI": 18, "FO": 18, "FR": 27, "GB": 22, "GE": 22, "GI": 23, "GL": 18, "GR": 27, "GT": 28, "HR": 21, "HU": 28, "IE": 22, "IL": 23, "IS": 26, "IT": 27, "JO": 30, "KW": 30, "KZ": 20, "LB": 28, "LI": 21, "LT": 20, "LU": 20, "LV": 21, "MC": 27, "MD": 24, "ME": 22, "MK": 19, "MR": 27, "MT": 31, "MU": 30, "NL": 18, "NO": 15, "PK": 24, "PL": 28, "PS": 29, "PT": 25, "QA": 29, "RO": 24, "RS": 22, "SA": 24, "SE": 24, "SI": 19, "SK": 24, "SM": 27, "TN": 24, "TR": 26, "UA": 29, "VG": 24, "XK": 20]
    static func iban(_ s: String) -> Bool {
        let c = s.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard c.count >= 15, let len = ibanLengths[String(c.prefix(2))], c.count == len else { return false }
        return mod97(String(c.dropFirst(4) + c.prefix(4))) == 1
    }
    static func card(_ s: String) -> Bool {
        let d = s.filter(\.isNumber); guard (13...19).contains(d.count), Set(d).count > 1, luhn(d) else { return false }
        let two = Int(d.prefix(2))!, four = Int(d.prefix(4))!
        return d.first == "4" && [13, 16, 19].contains(d.count) || (51...55).contains(two) && d.count == 16 || (2221...2720).contains(four) && d.count == 16 || (two == 34 || two == 37) && d.count == 15 || (four == 6011 || two == 65 || (644...649).contains(four / 10)) && d.count >= 16 || (two == 36 || two == 38 || two == 30) && d.count == 14 || (3528...3589).contains(four) && d.count == 16 || two == 62 && d.count >= 16
    }
    /// German tax ID, ISO 7064 mod 11,10; one digit appears two or three times.
    static func germanTaxID(_ s: String) -> Bool {
        let d = digits(s); guard d.count == 11, d[0] != 0 else { return false }
        let counts = Dictionary(grouping: d.prefix(10), by: { $0 }).mapValues(\.count); guard (counts.values.max() ?? 0) >= 2, (counts.values.max() ?? 0) <= 3 else { return false }
        var p = 10; for x in d.prefix(10) { var s = (x + p) % 10; if s == 0 { s = 10 }; p = (s * 2) % 11 }
        return (11 - p) % 10 == d[10]
    }
    static func spanishID(_ s: String) -> Bool {
        let letters = Array("TRWAGMYFPDXBNJZSQVHLCKE"); var t = s.uppercased(); guard t.count == 9, let last = t.popLast() else { return false }
        if let f = t.first, let i = "XYZ".firstIndex(of: f) { t = "\("XYZ".distance(from: "XYZ".startIndex, to: i))" + t.dropFirst() }
        return Int(t).map { letters[$0 % 23] == last } ?? false
    }
    static func vin(_ s: String) -> Bool {
        let v = Array(s.uppercased()); guard v.count == 17, !v.contains(where: { "IOQ".contains($0) }) else { return false }
        let map: [Character: Int] = ["A": 1, "B": 2, "C": 3, "D": 4, "E": 5, "F": 6, "G": 7, "H": 8, "J": 1, "K": 2, "L": 3, "M": 4, "N": 5, "P": 7, "R": 9, "S": 2, "T": 3, "U": 4, "V": 5, "W": 6, "X": 7, "Y": 8, "Z": 9]
        let w = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2]
        let sum = zip(v, w).reduce(0) { $0 + ($1.0.wholeNumberValue ?? map[$1.0] ?? 0) * $1.1 }, r = sum % 11
        return v[8] == (r == 10 ? "X" : Character("\(r)"))
    }
    static func ipv4(_ s: String) -> Bool {
        let p = s.split(separator: ".", omittingEmptySubsequences: false); guard p.count == 4 else { return false }
        guard p.allSatisfy({ $0.count <= 3 && Int($0).map { $0 <= 255 } ?? false && !($0.count > 1 && $0.first == "0") }) else { return false }
        return !(s.hasPrefix("127.") || s.hasPrefix("0.") || s.hasPrefix("255.") || s == "8.8.8.8" || s == "1.1.1.1" || s.hasPrefix("224.") || s.hasPrefix("192.0.2.") || s.hasPrefix("198.51.100.") || s.hasPrefix("203.0.113."))
    }
    static func ipv6(_ s: String) -> Bool {
        let a = s.split(separator: "%")[0]; var buf = in6_addr()
        guard a.contains(":"), a.filter({ $0 == ":" }).count >= 2, a != "::1", a != "::", inet_pton(AF_INET6, String(a), &buf) == 1 else { return false }
        return a.count > 6 && a.contains(where: { $0.isNumber }) && !a.lowercased().hasPrefix("2001:db8")
    }
    /// "scram-sha-256-plus", "org.apache.catalina.session.StandardSession1", "usr/lib/python3": words with a number behind them are no key.
    static func isWordy(_ s: String) -> Bool { s.split(whereSeparator: { "._-/+=~".contains($0) }).allSatisfy { p in p.count < 25 && p.range(of: "^(?:[A-Za-z]*\\d{0,4}|v?\\d{1,4})$", options: .regularExpression) != nil } }
    /// 45.5152 and -122.6784 in either order.
    static func isPoint(_ s: String) -> Bool {
        let n = s.split(whereSeparator: { !($0.isNumber || ".+-".contains($0)) }).compactMap { Double($0) }; return n.count == 2 && abs(n[0]) <= 180 && abs(n[1]) <= 180 && min(abs(n[0]), abs(n[1])) <= 90
    }
    /// Looks random enough to be a key: many different characters of several kinds.
    static func looksRandom(_ s: String) -> Bool {
        guard s.count >= 16 else { return false }
        var counts: [Character: Int] = [:]; for c in s { counts[c, default: 0] += 1 }
        let n = Double(s.count), entropy = -counts.values.reduce(0.0) { $0 + Double($1) / n * log2(Double($1) / n) }
        return entropy > 3.3 && s.contains(where: \.isNumber) && s.contains(where: \.isLetter)
    }
}
