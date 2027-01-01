import Foundation

/// What a plain-language wish means. Shown to the user as chips, so a misunderstanding is visible.
public struct Plan: Sendable, Equatable {
    public var hide: Set<Category> = []
    public var keep: Set<Category> = []
    public var hideWords: [String] = []
    public var keepWords: [String] = []
    /// Descriptions the language model looks for, such as "diagnoses".
    public var wishes: [String] = []
    /// "Only remove the names": everything not mentioned stays.
    public var only = false
    public init() {}
    public var isEmpty: Bool { self == Plan() }

    public func categories(from base: Set<Category>) -> Set<Category> {
        var out = only ? hide : base.union(hide)
        if !wishes.isEmpty || !hideWords.isEmpty { out.insert(.custom) }
        return out.subtracting(keep.subtracting(hide))
    }

    // MARK: Reading a wish without a language model

    static let words: [(Category, [String])] = [
        (.person, ["names", "name", "namen", "people", "persons", "person", "personen", "personennamen", "leute", "menschen"]),
        (.face, ["faces", "face", "gesichter", "gesicht", "eyes", "augen"]),
        (.email, ["emails", "email", "e-mail", "e-mails", "mail", "mails", "mailadressen", "e-mail-adressen", "emailadressen", "email addresses", "e-mail addresses", "mail addresses"]),
        (.phone, ["phones", "phone", "phone numbers", "telephone numbers", "telefonnummern", "telefonnummer", "telefon", "handynummern", "rufnummern", "fax"]),
        (.address, ["addresses", "address", "adressen", "adresse", "anschriften", "anschrift", "postal addresses", "street addresses", "home addresses", "straßen", "streets"]),
        (.birthDate, ["birthdays", "birthday", "birth dates", "birthdates", "dates of birth", "date of birth", "geburtsdaten", "geburtstage", "geburtsdatum", "geburtstag"]),
        (.username, ["usernames", "user names", "username", "benutzernamen", "handles", "logins", "accounts", "nutzernamen"]),
        (.organization, ["companies", "company", "company names", "organizations", "organisations", "organization names", "firmen", "firma", "firmennamen", "firmenname", "unternehmen", "organisationen", "employers", "schools", "schulen", "company name"]),
        (.place, ["places", "place", "place names", "cities", "city", "locations", "location", "orte", "ort", "ortsnamen", "städte", "stadt", "standorte", "towns"]),
        (.plate, ["plates", "license plates", "licence plates", "number plates", "car plates", "kennzeichen", "nummernschilder", "autokennzeichen", "plate"]),
        (.voice, ["voices", "voice", "sound", "audio", "stimmen", "stimme", "ton", "tonspur"]),
        (.idNumber, ["ids", "id numbers", "customer numbers", "invoice numbers", "ausweisnummern", "kundennummern", "rechnungsnummern", "nummern", "customer ids", "steuernummern", "tax ids", "vertragsnummern", "kundennummer", "id-nummern"]),
        (.bank, ["bank details", "bank data", "ibans", "iban", "bank accounts", "account numbers", "card numbers", "credit cards", "bankdaten", "kontodaten", "kontonummern", "bankverbindungen", "kreditkarten", "credit card numbers", "bankverbindung"]),
        (.secret, ["passwords", "password", "passwörter", "passwort", "keys", "api keys", "secrets", "tokens", "schlüssel", "api-keys", "zugangsdaten", "credentials"]),
        (.network, ["ips", "ip addresses", "ip address", "ip-adressen", "hostnames", "mac addresses", "netzwerkadressen", "network addresses", "server names", "servernamen", "hostnamen"]),
        (.link, ["links", "urls", "link", "url", "websites", "web addresses", "webseiten", "webadressen"]),
        (.device, ["device ids", "serial numbers", "seriennummern", "uuids", "geräte-ids", "gerätenummern"]),
        (.coordinates, ["coordinates", "gps", "koordinaten", "gps data", "gps-daten", "standortdaten", "location data"]),
        (.code, ["qr codes", "qr-codes", "barcodes", "qr code", "strichcodes", "bar codes"]),
        (.metadata, ["metadata", "metadaten", "hidden details", "file details", "exif", "author", "autor", "dateidetails"]),
        (.date, ["dates", "date", "daten", "datumsangaben", "all dates", "datum", "other dates"]),
        (.money, ["amounts", "prices", "money", "salaries", "beträge", "preise", "gehälter", "geldbeträge", "sums", "summen", "amounts of money", "gehalt", "salary", "prices and amounts"]),
    ]
    private static let keepWordsList: Set<String> = ["keep", "leave", "except", "don't", "dont", "not", "without", "behalte", "behalten", "lass", "lasse", "nicht", "außer", "ausser", "ohne", "stehen", "stehenlassen", "drin", "preserve", "ignore", "ignoriere", "bis", "retain", "show", "but", "never", "nie", "sichtbar", "visible", "bleiben", "bleibt", "stay"]
    private static let hideWordsList: Set<String> = ["hide", "remove", "delete", "anonymize", "anonymise", "redact", "black", "blacken", "censor", "strip", "mask", "replace", "entferne", "entfernen", "lösche", "löschen", "anonymisiere", "anonymisieren", "schwärze", "schwärzen", "verstecke", "verbirg", "ersetze", "ersetzen", "unkenntlich", "also", "auch", "zensiere", "raus", "weg", "erase", "obscure", "cover"]
    private static let filler: Set<String> = Set("the a an all any every everything please and or of in on from to for with my our their is are be it this that these those out as well too only just really file document text original real actual untouched alone intact der die das den dem des ein eine einen alle alles jede jeden jeder bitte und oder von im in am auf aus mit für mein meine unser unsere ist sind sein es dies diese dieser nur sowie zu was wie noch dass datei dokument komplett vollständig completely personal private data persönliche persönlichen private privaten sensitive personenbezogene names' unverändert original so".split(separator: " ").map(String.init))
    private static let everything: Set<String> = ["everything", "alles", "all", "alle"]

    /// Returns the plan and whether every word was understood.
    public static func read(_ wish: String) -> (Plan, complete: Bool) {
        var plan = Plan(), rest = wish, complete = true
        // Quoted words are meant literally.
        var quoted: [(String, String)] = []
        let quotes = try! NSRegularExpression(pattern: "[\"“„»«'‘‚]([^\"“”„»«'’‘]{2,80})[\"”“«»'’‘](?![\\p{L}])")
        for m in quotes.matches(in: wish, range: NSRange(wish.startIndex..., in: wish)).reversed() {
            guard let whole = Range(m.range, in: rest), let inner = Range(m.range(at: 1), in: wish) else { continue }
            let token = "quoted\(quoted.count)quoted"; quoted.append((token, String(wish[inner]))); rest.replaceSubrange(whole, with: token)
        }
        let table = words.flatMap { c, list in list.map { ($0, c) } }.sorted { $0.0.count > $1.0.count }
        var clause = rest.lowercased()
        for sep in [" but ", " aber ", " except ", " außer ", " ausser ", " bis auf ", " sondern ", " without ", " ohne "] { clause = clause.replacingOccurrences(of: sep, with: " ;\(sep)") }
        var mode: Bool? = nil     // true: hide
        for clause in clause.components(separatedBy: CharacterSet(charactersIn: ".;!\n")) {
            struct Part { var found: [Category] = [], literal: [String] = [], left: [String] = [], hides: Bool?, startsWithVerb = false }
            var parts: [Part] = []
            for piece in clause.replacingOccurrences(of: "(?<![\\p{L}])(?:and|und|sowie)(?![\\p{L}])|&", with: ",", options: .regularExpression).components(separatedBy: ",") {
                var s = " " + piece + " ", part = Part(); let first = piece.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init).first { keepWordsList.contains($0) || hideWordsList.contains($0) || !filler.contains($0) }
                part.startsWithVerb = first.map { keepWordsList.contains($0) || hideWordsList.contains($0) } ?? false
                for (word, c) in table {
                    while let r = s.range(of: "(?<![\\p{L}\\d-])\(NSRegularExpression.escapedPattern(for: word))(?![\\p{L}\\d-])", options: .regularExpression) { s.replaceSubrange(r, with: " "); part.found.append(c) }
                }
                for (token, text) in quoted where s.contains(token) { s = s.replacingOccurrences(of: token, with: " "); part.literal.append(text) }
                part.left = s.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "-" && !$0.isNumber }).map(String.init)
                // "Don't remove the dates": both words, and it means keep.
                if part.left.contains(where: keepWordsList.contains) { part.hides = false } else if part.left.contains(where: hideWordsList.contains) { part.hides = true }
                if !part.left.isEmpty || !part.found.isEmpty || !part.literal.isEmpty { parts.append(part) }
            }
            for (i, part) in parts.enumerated() {
                // A part without a verb shares one: "remove names, dates" looks back, "Namen, Preise entfernen" looks ahead.
                let before = parts[..<i].last { $0.hides != nil }, after = parts[i...].first { $0.hides != nil }
                let own = part.hides ?? (before?.startsWithVerb == true ? before?.hides : after?.startsWithVerb == false ? after?.hides : before?.hides ?? nil); if let own { mode = own }
                let hide = own ?? mode ?? true, left = part.left
                if left.contains(where: { ["only", "nur", "just", "ausschließlich", "nothing"].contains($0) }), hide, !part.found.isEmpty || !part.literal.isEmpty || i + 1 < parts.count { plan.only = true }
                if left.contains(where: everything.contains), hide, part.found.isEmpty { plan.only = false }
                if left.contains(where: { !filler.contains($0) && !keepWordsList.contains($0) && !hideWordsList.contains($0) && !everything.contains($0) && !["on", "aus", "wie", "used", "called", "named", "namens", "word", "words", "wort", "wörter", "term", "begriff", "project", "projekt"].contains($0) }) { complete = false }
                if hide { plan.hide.formUnion(part.found); plan.hideWords += part.literal } else { plan.keep.formUnion(part.found); plan.keepWords += part.literal }
            }
        }
        plan.keep.subtract(plan.hide)
        return (plan, complete)
    }
}
