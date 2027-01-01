import Foundation
import Testing
@testable import AnonymizerCore

/// A copy is also there for working with the data: what could be read, counted, joined and checked before can be afterwards.
@Suite struct StructureTests {
    /// kind | value | what the replacement looks like; "=" means: the same kind of character in every place
    private static let table = #"""
    network|203.0.113.58|ip
    network|192.168.178.34|ip
    network|84.17.43.120:8080|^192\.0\.2\.\d+:8080$
    network|84.17.43.0/24|^192\.0\.2\.\d+/24$
    network|3c:22:fb:9a:10:7e|^02(:[0-9a-f]{2}){5}$
    network|3C-22-FB-9A-10-7E|^02(-[0-9A-F]{2}){5}$
    network|2a02:8108:1:2::5|^2001:db8::\w+$
    network|db01.nordwind.local|^host\d+\.local$
    secret|sk_live_9fK2mQ7xLr4TzW8bVn3P|^sk_live_X{15,}\d+$
    secret|gh\#("p")_Zk3TqW9xLr4TzW8bVn3Pm5Rd7Yf2Hc6Jb1Na|^ghp_X{30,}\d+$
    secret|8f14e45fceea167a5a36dedd4bea2543|^0{20,}[0-9a-f]{1,12}$
    secret|eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.dBjftJeZ4CVPmB92K27uhbUJU1p1r|^eyJX+\.X+\.X+\d+$
    secret|wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY|^X+/X+/X+\d+$
    secret|hunter2!|^REDACTED-\d+$
    coordinates|45.5152, -122.6784|^0\.\d{4}, 0\.\d{4}$
    coordinates|48.137154,11.576124|^0\.\d{6},0\.\d{6}$
    coordinates|48°08'14.2"N 11°34'34.4"E|=
    phone|+1 503 555 0114|=
    phone|+49 (0)421 987654-0|=
    phone|0151 23456789|=
    phone|(503) 555-0114|=
    phone|5035550114|=
    bank|DE89 3704 0044 0532 0130 00|=
    bank|DE89370400440532013000|=
    bank|GB29NWBK60161331926819|=
    bank|FR1420041010050500013M02606|=
    bank|4111-1111-1111-1111|=
    bank|378282246310005|=
    bank|0532013000|=
    bank|0x52908400098527886E0F7030069857D2E4169EE7|^0x[0-9a-f]{40}$
    bank|bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq|^bc1q[x0-9]{38}$
    idNumber|C-10482|^C-\d{5}$
    idNumber|ORD-2026-004417|^ORD-\d{4}-\d{6}$
    idNumber|123-45-6789|=
    idNumber|L01X00T471|=
    idNumber|INV/2026/0017|^INV/\d{4}/\d{4}$
    idNumber|1HGCM82633A004352|^[0-9X]{17}$
    idNumber|HRB 12345|^HRB \d{5}$
    idNumber|10482|^[1-9]\d{4}$
    device|7f8a2d14-5b0c-4e63-9a41-c2d6f0b7e915|uuid
    device|490154203237518|=
    device|C02XL0GTJGH5|=
    birthDate|1984-03-17|date yyyy-MM-dd
    birthDate|17.03.1984|date dd.MM.yyyy
    birthDate|3/7/84|date M/d/yy
    birthDate|3/17/84|date M/d/yy
    birthDate|17 March 1984|date d MMMM yyyy
    birthDate|1984-03-17T10:22:00Z|date yyyy-MM-dd'T'HH:mm:ss'Z'
    birthDate|19840317|date yyyyMMdd
    birthDate|March 1984|date MMMM yyyy
    date|2026-11-14|date yyyy-MM-dd
    date|14.11.26|date dd.MM.yy
    date|Nov 14, 2026|date MMM dd, yyyy
    email|clara.whitfield@brightfen.test|^[a-z]+\.[a-z]+@[a-z0-9]+\.example$
    email|c_whitfield+news@mail.brightfen.test|^\S+@[a-z0-9.]+\.example$
    username|clara.whitfield|^[a-z]+\.[a-z]+$
    username|cwhitfield84|^\w+$
    address|18 Alder Court|^\d+ \w+ Street$
    address|79104|=
    address|97214-1234|=
    address|18 Alder Court, Portland, OR 97214|^\d+ \w+ Street, \w+, OR \d{5}$
    link|https://brightfen.test/customers/10482?token=abc|^https://[a-z0-9]+\.example/\w+$
    person|Clara Whitfield|^[A-Z][a-z]+ [A-Z][a-z]+$
    person|WHITFIELD, CLARA|^[A-Z]+, [A-Z]+$
    person|李小龙|^[A-Z][a-z]+$
    organization|Brightfen Roofing LLC|LLC$
    plate|B-MW 1234|=
    plate|7ABC123|=
    """#
    private static func shape(_ s: String) -> String { String(s.map { $0.isNumber ? "0" : $0.isUppercase ? "X" : $0.isLowercase ? "x" : $0 }) }
    @Test func aStandInLooksLikeTheOriginal() {
        let rows = Self.table.split(separator: "\n").map { $0.split(separator: "|", maxSplits: 2).map(String.init) }
        let names = StandIns(style: .standIns, found: Set(rows.map { $0[1] }), names: [("clara", "whitfield")]); var seen: [String: String] = [:]
        for r in rows {
            let old = r[1], c = AnonymizerCore.Category(rawValue: r[0])!, new = names.replacement(for: old, category: c, owner: old)
            #expect(new != old); #expect(names.replacement(for: old, category: c, owner: old) == new, "\(old) has two stand-ins")
            if old != "Clara Whitfield", old != "WHITFIELD, CLARA", c != .date { #expect(seen.updateValue(old, forKey: new) == nil, "\(old) and another one became \(new)") }
            switch r[2] {
            case "=": #expect(Self.shape(new) == Self.shape(old), "\(old) → \(new)")
            case "ip": let p = new.split(separator: ".").compactMap { UInt8($0) }; #expect(p.count == 4, "\(old) → \(new)")
            case "uuid": #expect(UUID(uuidString: new) != nil, "\(old) → \(new)")
            case let f where f.hasPrefix("date "):
                let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = String(f.dropFirst(5)); d.isLenient = false; #expect(d.date(from: old) != nil && d.date(from: new) != nil, "\(old) → \(new)")
            default: #expect(new.range(of: r[2], options: .regularExpression) != nil, "\(old) → \(new)")
            }
            if c == .bank { #expect(Checks.iban(old) == Checks.iban(new) && Checks.card(old) == Checks.card(new), "\(old) → \(new): check digits") }
        }
        for (v, new) in ["45.5152", "-122.6784"].map({ ($0, names.replacement(for: $0, category: .coordinates, owner: $0, isNumber: true)) }) { #expect(Double(new) != nil && new.split(separator: ".").last?.count == 4, "\(v) → \(new)") }
    }

    private func made(_ values: [String], _ c: AnonymizerCore.Category, isNumber: Bool = false, names: [(String, String)] = [], other: [String] = []) -> [String] {
        let n = StandIns(style: .standIns, taken: Set((values + other).map { $0.lowercased() }), found: Set(values + other), names: names.map { (first: $0.0, last: $0.1) }); return values.map { n.replacement(for: $0, category: c, owner: $0, isNumber: isNumber) }
    }
    /// Two people, banks, cards or places must never become one.
    @Test func differentStaysDifferent() {
        func all(_ v: [String], _ c: AnonymizerCore.Category, isNumber: Bool = false, _ check: (String) -> Bool = { _ in true }) { let m = made(v, c, isNumber: isNumber); #expect(Set(m).count == v.count && (v[0].count < 3 ? !zip(m, v).contains(where: ==) : Set(m).isDisjoint(with: v)) && m.allSatisfy(check), "\(v.prefix(6)) → \(m.prefix(6))") }
        all((100...204).map(String.init), .secret, isNumber: true) { $0.count == 3 }; all((1...9).map(String.init), .idNumber, isNumber: true); all((10...99).map(String.init), .idNumber)
        all(["COBADEFFXXX", "DEUTDEFFXXX", "BYLADEM1", "SOLADEST"], .bank) { $0.hasPrefix("TES") && $0.dropFirst(4).hasPrefix("DE") }; let bic = made(["COBADEFF", "COBADEFFXXX"], .bank); #expect(bic[1] == bic[0] + "XXX")
        all(["MT84MALT011000012345MTLCAST001S", "MT31MALT011000012345MTLCAST002S"].map { v in let b = String(v.dropFirst(4)); return "MT" + String(format: "%02d", 98 - Checks.mod97(b + "MT00")) + b }, .bank, Checks.iban)
        all(["6011-1111-1111-1117", "2221000000000009", "3528000000000007", "4111 1111 1111 1111", "5555555555554444", "378282246310005", "30569309025904", "6221260000000000"].filter(Checks.card), .bank, Checks.card)
        all(["48°08'14.2\"N 11°34'34.4\"E", "52°31'12.0\"N 13°24'17.8\"E"], .coordinates); all(["TK", "AB", "MF", "TKA"], .person) { $0.allSatisfy(\.isUppercase) }
        all(["clara.whitfield@gmail.com", "clara.whitfield@yahoo.com"], .email); all(["https://mail.brightfen.test/", "https://api.brightfen.test/", "https://kiel.brightfen.test/", "https://ulm.brightfen.test/"], .link) { $0.contains(".company1.example/") }
        #expect(made(["AF"], .person, names: [("anna", "falk")])[0].count == 2)
        all(["250 €", "251 €", "100 €", "1.250,50 €", "$1,250.75", "CHF 980.-", "12,99 €", "0,50 €"], .money) { $0.range(of: "^(?:\\$|CHF )?[\\d.,]+-?(?: €)?$", options: .regularExpression) != nil }
        all(["250", "871.89", "-250.5", "99999"], .money, isNumber: true) { Double($0) != nil }; let sums = made(["250 €", "250,00 €", "250"], .money); #expect(sums[0].dropLast(2) == sums[2] && sums[1] == sums[2] + ",00 €", "\(sums)")
    }
    /// The same number in a number field, in a text field and in an address of the web.
    @Test func theSameStaysTheSame() {
        let n = StandIns(style: .standIns); func new(_ s: String, _ c: AnonymizerCore.Category, _ isNumber: Bool = false) -> String { n.replacement(for: s, category: c, owner: s, isNumber: isNumber) }
        for (v, c) in [("10484", AnonymizerCore.Category.idNumber), ("490154203237518", .device), ("5035550114", .phone), ("4111111111111111", .bank), ("79104", .address)] { _ = new("10482", c); #expect(new(v, c, true) == new(v, c), "\(v)") }
        #expect(Checks.luhn(new("490154203237518", .device, true)) && Checks.card(new("4111111111111111", .bank, true)))
        let ip = new("84.17.43.120", .network); #expect(new("http://84.17.43.120/admin", .link).hasPrefix("http://\(ip)/") && new("http://84.17.43.120:8080/", .link) == "http://\(ip):8080/")
        #expect(new("2a02:8108:1:2::5/64", .network) == new("2a02:8108:1:2::5", .network) + "/64")
        let domain = new("brightfen.test", .network); #expect(new("info@mail.brightfen.test", .email) == "info@mail." + domain && new("https://brightfen.test/", .link) == "https://\(domain)/")
    }
    /// A copy that is anonymized once more: what is made up already is replaced by something else that looks the same.
    @Test func aSecondTime() {
        let c = made(["0.0002", "0.0001"], .coordinates, isNumber: true); #expect(Set(c).isDisjoint(with: ["0.0002", "0.0001"]) && Set(c).count == 2, "\(c)")
        #expect(made(["2001:db8::1"], .network)[0].hasPrefix("2001:db8::")); #expect(made(["http://192.0.2.1/page1"], .link)[0].hasPrefix("http://192.0.2."))
    }
    @Test func datesInManyForms() {
        for (old, form, other) in [("05/08/1984", "dd/MM/yyyy", "12/345/67890"), ("Nov. 14 1984", "MMM. d yyyy", ""), ("1984-03", "yyyy-MM", ""), ("03/1984", "MM/yyyy", ""), ("3.1984", "M.yyyy", ""), ("1984-03-17 02:30 PM", "yyyy-MM-dd hh:mm a", ""), ("1984-03-17 14:30", "yyyy-MM-dd HH:mm", ""), ("May 14 1984", "MMMM d yyyy", ""), ("May 14 1984", "MMM d yyyy", "Nov 3 1990")] {
            let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = form; d.isLenient = false; #expect(d.date(from: old) != nil)
            for _ in 0..<20 { let new = made([old], .birthDate, other: [other, "25/12/1990"])[0]; #expect(d.date(from: new) != nil, "\(old) → \(new)"); if form.hasPrefix("MMM") { #expect(new.prefix { $0.isLetter }.count <= 3 || form.hasPrefix("MMMM")) } }
        }
        #expect(made(["14. Nov. 1984"], .birthDate)[0].range(of: "^\\d+\\. (?:Jan|Feb|Mär|Apr|Mai|Jun|Jul|Aug|Sep|Okt|Nov|Dez)\\. \\d{4}$", options: .regularExpression) != nil)
        #expect(!made(["1984-03-17-99999999999999999999"], .birthDate)[0].contains("1984"))
    }
    /// Of a password nobody learns how long it is; of a key everybody knows it.
    @Test func keysAndPasswords() {
        #expect(made(["My-Super-Secret-Pass-2026!", "My-Super-Secret-Pass-2026"], .secret).allSatisfy { $0.hasPrefix("REDACTED") }); #expect(made(["sk_\("live")_AbCdEfGhIjKlMnOpQrStUvWx"], .secret)[0].range(of: "^sk_live_X{15,}\\d$", options: .regularExpression) != nil)
    }

    /// The example of the README: a table, an order and a log of the same people.
    @Test func threeFilesStillBelongTogether() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        let table = "customer_id,name,email,birth_date,zip,iban,fee\nC-10482,Clara Whitfield,clara.whitfield@brightfen.test,1984-03-17,97214,DE89370400440532013000,49.90\nC-10483,Tom Okafor,tom.okafor@brightfen.test,1991-10-05,97209,GB29NWBK60161331926819,9.90\n"
        let order = #"{"customer": {"id": "C-10482", "name": "Clara Whitfield"}, "amount": 129.5, "device": {"ip": "203.0.113.58", "location": [45.5152, -122.6784]}, "apiKey": "sk_live_9fK2mQ7xLr4TzW8bVn3P"}"#
        let log = "2026-11-14 08:14:09 INFO login user=clara.whitfield ip=203.0.113.58 session=8f14e45fceea167a5a36dedd4bea2543\n2026-11-14 08:16:02 ERROR payment failed for C-10482 (Clara Whitfield)\n"
        let urls = try [("customers.csv", table), ("order.json", order), ("server.log", log)].map { n, t in let u = folder.appendingPathComponent(n); try Data(t.utf8).write(to: u); return u }
        var o = Options(); o.usesLanguageModel = false; let job = Job(urls: urls, options: o); try await job.read(); await job.find(); let r = try await job.save(); #expect(r.isClean)
        let out = try r.urls.sorted { $0.path < $1.path }.map { try String(contentsOf: $0, encoding: .utf8) }; try #require(out.count == 3)
        for s in ["Clara", "Whitfield", "whitfield", "Okafor", "10482", "10483", "97214", "3704", "203.0.113", "45.51", "122.67", "9fK2", "8f14e4", "1984-03-17"] { #expect(!out.joined().contains(s), "\(s) is left") }
        let rows = out[0].split(separator: "\n").map { $0.components(separatedBy: ",") }; #expect(rows.count == 3 && rows.allSatisfy { $0.count == 7 }); #expect(rows[1][6] == "49.90" && rows[2][6] == "9.90"); #expect(Checks.iban(rows[1][5]) && Checks.iban(rows[2][5]))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(out[1].utf8)) as? [String: Any]), c = try #require(json["customer"] as? [String: String]), d = try #require(json["device"] as? [String: Any]), place = try #require(d["location"] as? [Double])
        #expect(c["id"] == rows[1][0] && c["name"] == rows[1][1]); #expect(json["amount"] as? Double == 129.5); #expect(place.count == 2 && place[0] != place[1])
        #expect(out[2].contains("payment failed for \(rows[1][0]) (\(rows[1][1]))")); #expect(out[2].contains("ip=\(d["ip"] as? String ?? "?") session=0000")); #expect(out[2].hasPrefix("2026-11-14 08:14:09 INFO login user=\(rows[1][1].lowercased().replacingOccurrences(of: " ", with: ".")) "))
    }
}
