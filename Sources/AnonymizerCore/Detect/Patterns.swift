import Foundation

/// A stretch of one unit that should be hidden.
struct Span {
    var range: NSRange
    var category: Category
    var source: Finding.Source
    var isUnsure = false
    /// Higher wins when two spans overlap.
    var rank: Int
}

/// Things with a recognisable shape.
enum Patterns {
    struct Needs: OptionSet { let rawValue: Int; static let digit = Needs(rawValue: 1), at = Needs(rawValue: 2), colon = Needs(rawValue: 4), slash = Needs(rawValue: 8), dash = Needs(rawValue: 16), dot = Needs(rawValue: 32), long = Needs(rawValue: 64), letter = Needs(rawValue: 128), backslash = Needs(rawValue: 256) }
    enum Scope { case all, prose, proseAndValues }
    struct Rule {
        let category: Category, regex: NSRegularExpression, group: Int, needs: Needs, scope: Scope, rank: Int, unsure: Bool
        let check: ((String) -> Bool)?
    }

    private static func rule(_ c: Category, _ pattern: String, group: Int = 0, needs: Needs = [], scope: Scope = .all, rank: Int = 50, unsure: Bool = false, caseless: Bool = false, check: ((String) -> Bool)? = nil) -> Rule {
        Rule(category: c, regex: try! NSRegularExpression(pattern: pattern, options: caseless ? [.caseInsensitive] : []), group: group, needs: needs, scope: scope, rank: rank, unsure: unsure, check: check)
    }

    static let months = "Jan(?:uar|uary|\\.)?|Jänner|Feb(?:ruar|ruary|\\.)?|M[aä]r(?:z|ch|\\.)?|Apr(?:il|\\.)?|Ma[iy]|Jun[ie]?\\.?|Jul[iy]?\\.?|Aug(?:ust|\\.)?|Sep(?:t|tember)?\\.?|O[kc]t(?:ober|\\.)?|Nov(?:ember|\\.)?|De[zc](?:ember|\\.)?|janvier|février|mars|avril|mai|juin|juillet|août|septembre|octobre|novembre|décembre|enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|octubre|noviembre|diciembre"
    static let datePattern = "(?:\\b(?:19|20)\\d{2}[-/.](?:0?[1-9]|1[0-2])[-/.](?:0[1-9]|[12]\\d|3[01]|[1-9])(?=\\b|T\\d\\d:)|\\b(?:0?[1-9]|[12]\\d|3[01])[./-](?:0?[1-9]|1[0-2])[./-](?:(?:19|20)\\d{2}|\\d{2})\\b|\\b(?:0?[1-9]|1[0-2])/(?:0?[1-9]|[12]\\d|3[01])/(?:(?:19|20)\\d{2}|\\d{2})\\b|\\b(?:0?[1-9]|[12]\\d|3[01])\\.?(?:st|nd|rd|th)?\\s(?:of\\s)?(?:\(months))\\.?,?\\s(?:19|20)\\d{2}\\b|\\b(?:\(months))\\.?\\s(?:0?[1-9]|[12]\\d|3[01])(?:st|nd|rd|th)?,?\\s(?:19|20)\\d{2}\\b)"

    private static let systemUsers: Set<String> = ["root", "admin", "administrator", "system", "guest", "test", "user", "username", "nobody", "daemon", "www-data", "postgres", "mysql", "git", "anonymous", "default", "public", "service", "ubuntu", "docker", "nginx", "apache", "jenkins", "runner"]
    static let rules: [Rule] = [
        // Secrets first: they may contain anything.
        rule(.secret, "-----BEGIN [A-Z0-9 ]*(?:PRIVATE KEY|CERTIFICATE)[A-Z ]*-----[\\s\\S]*?(?:-----END [A-Z0-9 ]*-----|\\z)", needs: [.dash], rank: 100),
        rule(.secret, "\\beyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}(?:\\.[A-Za-z0-9_-]*)?", needs: [.dot], rank: 99),
        rule(.secret, "\\b(?:AKIA|ASIA|AGPA|AROA|AIDA)[0-9A-Z]{16}\\b|\\bgh[pousr]_[A-Za-z0-9]{30,}|\\bgithub_pat_[A-Za-z0-9_]{30,}|\\bglpat-[A-Za-z0-9_-]{18,}|\\bsk-[A-Za-z0-9_-]{20,}|\\b[srp]k_(?:live|test)_[A-Za-z0-9]{16,}|\\bwhsec_[A-Za-z0-9]{16,}|\\bxox[abeoprs]-[A-Za-z0-9-]{10,}|\\bAIza[0-9A-Za-z_-]{35}|\\bya29\\.[0-9A-Za-z_-]{20,}|\\bSG\\.[A-Za-z0-9_-]{16,}\\.[A-Za-z0-9_-]{16,}|\\bnpm_[A-Za-z0-9]{30,}|\\bpypi-[A-Za-z0-9_-]{30,}|\\bhf_[A-Za-z0-9]{30,}|\\bdop_v1_[a-f0-9]{60,}|\\bdckr_pat_[A-Za-z0-9_-]{20,}|\\bAGE-SECRET-KEY-1[A-Z0-9]{50,}|\\bshp(?:at|ss|ca|pa)_[a-fA-F0-9]{32}|\\b\\d{8,10}:AA[A-Za-z0-9_-]{32,}|\\b[MNO][A-Za-z0-9_-]{23,27}\\.[A-Za-z0-9_-]{6}\\.[A-Za-z0-9_-]{27,40}", needs: [.long], rank: 98),
        rule(.secret, "https://(?:hooks\\.slack\\.com/services/|(?:ptb\\.|canary\\.)?discord(?:app)?\\.com/api/webhooks/|[a-z0-9.-]*\\.?webhook\\.office\\.com/)[^\\s\"'<>)]+", needs: [.slash], rank: 98),
        rule(.secret, "(?<=://)[^\\s/:@\"'<>]+:[^\\s/@\"'<>]+(?=@)", needs: [.at, .colon], rank: 97),
        rule(.secret, "\\b(?:Bearer|Basic|Token)\\s+([A-Za-z0-9._~+/=-]{12,})", group: 1, needs: [.long], rank: 96, caseless: true) { Checks.looksRandom($0) || $0.count > 24 },
        rule(.secret, "\\b[A-Za-z0-9_.-]{0,60}(?:password|passwort|passwd|passphrase|kennwort|\\bpwd|secret|api[_-]?key|access[_-]?key|auth[_-]?token|access[_-]?token|refresh[_-]?token|account[_-]?key|private[_-]?key|sharedaccesskey)[\"']?\\s*(?:[:=]|=>|:=|lautet|ist|is)\\s*[\"'`]?([^\\s\"'`,;<>(){}]{4,})", group: 1, rank: 95, caseless: true) { s in
            !["true", "false", "null", "none", "nil", "undefined", "required", "string", "optional", "self", "this"].contains(s.lowercased()) && !s.hasPrefix("$") && !s.hasPrefix("%") && !s.hasPrefix("process.") && !s.hasPrefix("os.") && !s.hasPrefix("env.") && !s.hasPrefix("config.") && !s.allSatisfy { "*x•.".contains($0) } && !(s.contains(".") && s.contains("(")) },
        rule(.secret, "\\b(?:W-?LAN|WiFi|Wi-Fi)[- ]?(?:Passwort|Password|Kennwort|Schlüssel|Key|Code|PW)\\s*(?:[:=]|ist|is|lautet|heißt)?\\s*[\"'„“‚]?([^\\s\"'„“”‚‘]{6,})", group: 1, rank: 95, caseless: true) { s in s.contains(where: \.isNumber) || !Names.isEveryday(s.trimmingCharacters(in: .punctuationCharacters)) },
        rule(.secret, "\\b(?:geheim|streng geheim|vertraulich|confidential|PW|Passw\\.?|Pass|Zugang|Zugangsdaten|Zugangscode|Login|Kennung|credentials?|passcode)\\s*[:=]\\s*[\"'`]?([^\\s\"'`,;<>(){}]{6,})", group: 1, needs: [.digit], rank: 94, caseless: true) { s in
            s.contains(where: \.isNumber) && s.contains(where: \.isLetter) && (s.contains(where: \.isUppercase) && s.contains(where: \.isLowercase) || s.contains { "!$%&#*+?§^~".contains($0) }) },
        rule(.secret, "\\b(?:PIN|PUK|TAN)(?:[- ]?(?:Code|Nummer|number))?\\s*(?::|=|lautet|is|ist)\\s*(\\d{4,8})\\b", group: 1, needs: [.digit], rank: 94),
        // "Türcode ist 4711#", "door code: 4711"
        rule(.secret, "\\b(?:(?:Haus|Eingangs)?tür-?code|Torcode|Alarm(?:anlagen)?code|Schlüsseltresor(?:-?Code)?|Tresorcode|(?:door|gate|alarm|entry|lockbox|safe) ?code|Keypad)\\s*(?::|=|lautet|is|ist)?\\s*([#*]?\\d{3,8}[#*]?)", group: 1, needs: [.digit], rank: 94, caseless: true),
        // "creds: deploy / hunter2-Summer!"
        rule(.secret, "\\b(?:creds?|credentials|Zugang(?:sdaten)?|Login(?:daten)?)\\b[^\\n:]{0,20}:\\s*[^\\s/]{2,40}\\s+/\\s+(\\S{6,})", group: 1, needs: [.colon, .slash], rank: 94, caseless: true) { s in s.contains(where: \.isNumber) && s.contains(where: \.isLetter) },
        rule(.secret, "\\b(?:sid|session[_-]?id|jsessionid|phpsessid|sessid|csrf[_-]?token|xsrf[_-]?token)[\"']?\\s*[:=]\\s*[\"']?([A-Za-z0-9_-]{10,})", group: 1, needs: [.digit], rank: 90, caseless: true) { s in s.contains(where: \.isNumber) && s.contains(where: \.isLetter) },
        // "login user=anna session=8f14e45fceea167a" in a log
        rule(.secret, "\\b(?:session|sess|token|auth|ticket)[\"']?\\s{0,2}[:=]\\s{0,2}[\"']?([A-Za-z0-9_.~+/=-]{16,}+)(?!\\()", group: 1, needs: [.digit, .long], rank: 90, caseless: true) { s in Checks.looksRandom(s) && !Checks.isWordy(s) || s.allSatisfy(\.isHexDigit) && s.contains(where: \.isLetter) && s.contains(where: \.isNumber) },
        rule(.secret, "\\bssh-(?:rsa|ed25519|dss|ecdsa)[a-z0-9-]*\\s+AAAA[A-Za-z0-9+/=]{20,}(?:\\s+[^\\s\"']+)?", needs: [.long], rank: 97),

        // Contact
        // Cut off at the edge of a photo: "by email to h.ober".
        rule(.email, "\\be-?mail(?:adresse|address)?(?: an| to| at| unter)?:?\\s+(\\p{L}[\\p{L}\\d-]*[._][\\p{L}\\d][\\p{L}\\d._-]*)(?=[ \\t]*(?:\\n|$))", group: 1, needs: [.dot], rank: 80, caseless: true),
        // The quote in o'neill@… belongs to the address, the one in 'anna@…' doesn't.
        rule(.email, "(?:[\\p{L}0-9._%+-]|(?:(?<=\\b[odl])|(?<=\\p{L}{2}))'(?=\\p{L})){0,64}[\\p{L}0-9_%+-](?:@|\\s?(?:\\[at\\]|\\(at\\))\\s?)(?:[\\p{L}0-9-]+(?:\\.|\\s?(?:\\[dot\\]|\\(dot\\)|\\[punkt\\]|\\(punkt\\))\\s?))+(?!(?:txt|pdf|html?|docx?|xlsx?|pptx?|csv|json|xml|eml|png|jpe?g|webp|svg|js)(?![\\p{L}\\d]))\\p{L}{2,24}", needs: [.at], rank: 90, caseless: true) { s in
            let l = s.lowercased(); return !l.hasPrefix("git@git") && !l.hasSuffix(".png") && !l.hasSuffix(".jpg") && !l.hasSuffix(".jpeg") && !l.hasSuffix(".webp") && !l.hasSuffix(".svg") && !l.hasSuffix("@example.com") && !l.hasSuffix("@example.org") && !l.hasSuffix(".js") && !l.contains("noreply@github") },
        rule(.phone, "(?<![\\p{L}\\d.,+/=_-])(?:\\+|00)[1-9]\\d{0,2}(?:[\\s\\-./]?\\(0?\\d{0,5}\\))?(?:[\\s\\-./]{0,3}\\d){6,13}(?![\\d\\p{L}])", needs: [.digit], rank: 72) { let n = $0.filter(\.isNumber).count; return n >= 8 && n <= 17 },
        rule(.phone, "(?<![\\p{L}\\d.,+/=_#-])\\(?0[1-9]\\d{1,4}\\)?\\s?[-/–\\s]\\s?\\d{2,}(?:[\\s\\-/]?\\d+){0,5}(?![\\d\\p{L}.,]\\d|\\d)", needs: [.digit], scope: .proseAndValues, rank: 60) { let n = $0.filter(\.isNumber).count; return n >= 7 && n <= 14 && !looksLikeDate($0) },
        // German mobile numbers, also without a gap.
        rule(.phone, "(?<![\\p{L}\\d.,+/=_#-])01[567]\\d{8,9}(?![\\d\\p{L}.,])", needs: [.digit], scope: .proseAndValues, rank: 60),
        rule(.phone, "(?<![\\p{L}\\d.,+/=_-])(?:\\+?1[-.\\s]?)?(?:\\([2-9]\\d{2}\\)\\s?|[2-9]\\d{2}[-.\\s])[2-9]\\d{2}[-.\\s]\\d{4}(?![\\d\\p{L}])", needs: [.digit], scope: .proseAndValues, rank: 61),
        rule(.phone, "\\b(?:Tel(?:efon|\\.)?|Phone|Fon|Mobil(?:e|funk)?|Handy|Fax|Telefax|Cell|Ruf|Durchwahl|DW|ext\\.?|extension|Whatsapp|Rückruf(?:nummer)?|call me at|Rufnummer|Telefonnummer|Handynummer)\\s*(?:-?Nr\\.?|number|nummer)?\\s*[:.]?\\s*(\\+?[\\d(][\\d\\s\\-/().]{1,22}\\d)", group: 1, needs: [.digit], rank: 73, caseless: true) { $0.filter(\.isNumber).count >= 3 && !looksLikeDate($0) },

        // Money and IDs
        rule(.bank, "(?<![\\p{L}\\d])[A-Z]{2}\\d{2}(?:[ -]?[A-Z0-9]){11,30}(?![\\p{L}\\d])", needs: [.digit, .letter], rank: 93, caseless: true) { Checks.iban($0) },
        // Mistyped or misread, but still an account number.
        rule(.bank, "(?<![\\p{L}\\d])(?:DE|AT|CH|FR|NL|ES|IT|BE|PL|LU|GB)\\s?[\\dOIl]{2}(?:[ -]?[\\dOIl]{4}){3,6}(?:[ -]?[\\dOIl]{1,3})?(?![\\p{L}\\d])", needs: [.digit, .letter], rank: 92),
        rule(.bank, "(?<![\\d.\\p{L}])(?:\\d[ -]?){12,18}\\d(?![\\d\\p{L}]|\\.\\d)", needs: [.digit], rank: 92) { Checks.card($0) },
        rule(.bank, "\\b(?:BIC|SWIFT(?:[- ]?Code)?)\\s*(?:/\\s*SWIFT)?\\s*[:.]?\\s*([A-Z]{6}[A-Z0-9]{2}(?:[A-Z0-9]{3})?)\\b", group: 1, rank: 91),
        rule(.bank, "\\b(?:Konto(?:nummer|-?Nr\\.?)|Kto\\.?(?:-?Nr\\.?)?|BLZ|Bankleitzahl|Account (?:number|no\\.?)|Routing (?:number|no\\.?)|Sort code|CVV|CVC|Kartenprüfnummer)\\s*[:.#]?\\s*(\\d[\\d\\s-]{1,20}\\d)", group: 1, needs: [.digit], rank: 91, caseless: true),
        rule(.bank, "\\b(?:bc1[a-z0-9]{25,60}|0x[a-fA-F0-9]{40})\\b", needs: [.long], rank: 80),
        rule(.idNumber, "(?<![\\d-])(?!000|666|9\\d\\d)\\d{3}-(?!00)\\d{2}-(?!0000)\\d{4}(?![\\d-])", needs: [.digit, .dash], rank: 85),
        rule(.idNumber, "(?<![\\d.,/-])\\d{2}[ ]?\\d{3}[ ]?\\d{3}[ ]?\\d{3}(?![\\d.,/-])", needs: [.digit], rank: 74) { Checks.germanTaxID($0) },
        rule(.idNumber, "\\b(?:DE\\s?\\d{3}\\s?\\d{3}\\s?\\d{3}|ATU\\d{8}|BE\\s?0\\d{3}\\.?\\d{3}\\.?\\d{3}|FR\\s?[A-Z0-9]{2}\\s?\\d{9}|IT\\d{11}|NL\\d{9}B\\d{2}|PL\\d{10}|DK\\d{8}|SE\\d{12}|CHE[- ]?\\d{3}\\.\\d{3}\\.\\d{3}|GB\\s?\\d{3}\\s?\\d{4}\\s?\\d{2})\\b", needs: [.digit, .letter], rank: 84),
        rule(.idNumber, "\\b(?:HRB|HRA|GnR|VR|PR)\\s?\\d{2,7}(?:\\s?[A-Z]{1,2})?\\b", needs: [.digit, .letter], rank: 83),
        rule(.idNumber, "(?<![\\d/])\\d{2,3}/\\d{3}/\\d{4,5}(?![\\d/])", needs: [.digit, .slash], rank: 82),
        rule(.idNumber, "\\b\\d{2}\\s?[0-3]\\d[01]\\d\\d{2}\\s?[A-Z]\\s?\\d{3}\\b", needs: [.digit, .letter], rank: 82),
        rule(.idNumber, "\\b756\\.\\d{4}\\.\\d{4}\\.\\d{2}\\b", needs: [.digit, .dot], rank: 84),
        rule(.idNumber, "\\b(?:\\d{8}|[XYZ]\\d{7})[A-HJ-NP-TV-Z]\\b", needs: [.digit, .letter], rank: 80) { Checks.spanishID($0) },
        rule(.idNumber, "\\b[A-Z]{6}\\d{2}[A-EHLMPRST]\\d{2}[A-Z]\\d{3}[A-Z]\\b", needs: [.digit, .letter], rank: 84),
        rule(.idNumber, "\\b(?!BG|GB|NK|KN|TN|NT|ZZ)[A-CEGHJ-PR-TW-Z][A-CEGHJ-NPR-TW-Z]\\s?\\d{2}\\s?\\d{2}\\s?\\d{2}\\s?[A-D]\\b", needs: [.digit, .letter], rank: 80),
        rule(.idNumber, "\\b[A-HJ-NPR-Z0-9]{17}\\b", needs: [.digit, .letter], rank: 81) { Checks.vin($0) },
        rule(.idNumber, "[PIACV][A-Z<][A-Z]{1,3}<*[A-Z0-9<]{20,44}(?:\\s*[A-Z0-9<]{28,44}){0,2}", needs: [.long], rank: 96) { $0.contains("<<") },
        // "VIN 4S4BSANC5K3261234", also mistyped
        rule(.idNumber, "\\b(?:VIN|FIN|Fahrgestell(?:nummer|-?Nr\\.?)|Fahrzeug-?Ident(?:ifi(?:kations|zierungs))?-?(?:nummer|Nr\\.?)|chassis (?:number|no\\.?))\\s*[:#.]?\\s*([A-HJ-NPR-Z0-9]{11,17})\\b", group: 1, needs: [.digit], rank: 81) { $0.filter(\.isNumber).count > 3 },
        // "SSN (last four): 6621", "card ending in 4471"
        rule(.idNumber, "\\b(?:SSN|social security(?: number| no\\.?)?)\\b[^\\d\\n]{0,24}(\\d{4})(?!\\d|[-/.]\\d)", group: 1, needs: [.digit], rank: 79, caseless: true),
        rule(.idNumber, "\\b(?:last (?:four|4)(?: digits)?|ending in|letzten? (?:vier|4) (?:Ziffern|Stellen)|end(?:et|end) (?:auf|mit)|Endziffern)\\b[^\\d\\n]{0,12}(?!(?:19|20)\\d\\d)(\\d{4})(?!\\d|[-/.]\\d)", group: 1, needs: [.digit], rank: 79, caseless: true),
        rule(.bank, "\\b(?:routing|ABA)(?:[ ](?:number|no\\.?|nr\\.?))?\\s*[:#]?\\s*(\\d{9})(?!\\d)", group: 1, needs: [.digit], rank: 91, caseless: true),
        // "DL# WDL7K2M91QB3"
        rule(.idNumber, "\\b(?:DL|OLN|driver'?s? licen[cs]e)\\s?(?:#|no\\.?|number)\\s*:?\\s*((?=[A-Z0-9-]*\\d)[A-Z0-9][A-Z0-9-]{5,17})\\b", group: 1, needs: [.digit], rank: 79, caseless: true),
        // Doctors and the people they treat
        rule(.idNumber, "\\b(?:MRN|NHS(?: ?(?:number|no\\.?))?|Hospital (?:number|no\\.?))\\b[^\\d\\n]{0,8}(\\d[\\d -]{3,14}\\d)", group: 1, needs: [.digit], rank: 80, caseless: true),
        rule(.idNumber, "\\b(?:BSNR|LANR|KVNR|EFN|VSNR|RVNR|IK(?:-?Nr\\.?)?|Vers(?:icherten)?\\.?-?\\s?Nr\\.?|(?:KV|SV|RV)-?\\s?(?:Nr\\.?|Nummer))\\s*[:.]?\\s*([A-Z]?\\d[\\dA-Z ]{5,14}\\d)(?![\\dA-Za-z])", group: 1, needs: [.digit], rank: 80) { $0.filter(\.isNumber).count > 6 },
        rule(.idNumber, "\\b[A-Z]\\d{9}\\b", needs: [.digit, .letter], rank: 74) { Checks.healthInsurance($0) },
        rule(.idNumber, "\\b(?:Rechnung|Gutschrift|Vertrag|Bestellung|Auftrag|Angebot|Beleg|Kunde|Mitglied(?:schafts?)?|Akte|Police|Quittung|Mahnung|Lieferung|Sendung|Konto|Fall)\\h(?:Nummer|Nr\\.?)\\h*:?\\h*((?=[A-Z0-9./-]*\\d)[A-Z0-9][A-Z0-9./-]{2,})", group: 1, needs: [.digit], rank: 78, caseless: true) { s in s.filter(\.isNumber).count >= 3 && !looksLikeDate(s) },
        rule(.idNumber, "\\b(?:Kunden|Kd|Rechnungs|Re|Vertrags|Bestell|Auftrags|Mitglieds|Personal|Mitarbeiter|Versicherungs|Versicherten|Policen|Patienten|Matrikel|Ausweis|Personalausweis|Reisepass|Pass|Führerschein|Steuer|Akten|Vorgangs|Sozialversicherungs|Rentenversicherungs|Referenz|Buchungs|Zähler|Lizenz|Serien|Geräte|Mandats|Fall|Beleg|Angebots|Lieferschein|Sendungs|Ticket|Schüler|Betriebs|IK|Gläubiger)[ -]?(?:nummern?|nr\\.?|no\\.?|ID|IDs|IdNr\\.?|zeichen|referenz|kennung)?(?!\\p{L})\\s*(?:[:#.]|lautet|ist|war)?\\s*((?=[A-Z0-9./-]*\\d)[A-Z0-9][A-Z0-9./-]{2,}(?:\\s\\d[\\d ]{1,14}\\d)?)", group: 1, needs: [.digit], rank: 78, caseless: true) { s in s.filter(\.isNumber).count >= 3 && !looksLikeDate(s) },
        rule(.idNumber, "\\b(?:customer|client|account|acct|invoice|order|member(?:ship)?|employee|staff|policy|case|claim|patient|passport|contract|reference|ref|licen[cs]e|serial|tracking|student|booking|confirmation|ticket|driver'?s? licen[cs]e|badge|tax|national|social security|medical record|insurance|receipt|record)\\s*(?:number|num|no\\.?|nr\\.?|#|id)?(?!\\p{L})\\s*(?:[:#=]|is|was)?\\s*#?((?=[A-Z0-9./-]*\\d)[A-Z0-9][A-Z0-9./-]{2,}[A-Z0-9](?:\\s\\d[\\d ]{1,14}\\d)?)", group: 1, needs: [.digit], rank: 77, caseless: true) { s in s.filter(\.isNumber).count >= 3 && !looksLikeDate(s) },
        rule(.idNumber, "\\b(?:Az\\.?|Aktenzeichen|Gz\\.?|Geschäftszeichen|Unser Zeichen|Ihr Zeichen|Docket|File no\\.?)\\s*[:.]?\\s*([A-Z0-9][A-Z0-9 ./-]{2,24}\\d)", group: 1, needs: [.digit], rank: 77),

        // Birth dates and other dates
        // "Ihr Geburtsdatum in unseren Unterlagen: 14.03.1987"
        rule(.birthDate, "(?:(?:geburtsdat|geburtstag|geboren|birth|\\bborn\\b|\\bDOB\\b)[^\\n\\d]{0,60}|\\bgeb\\.[^\\n\\d)]{0,40})(\(datePattern))", group: 1, needs: [.digit], rank: 87, caseless: true),
        rule(.birthDate, "\\b(?:geb\\.?|geboren(?: am)?|Geburtsdatum|Geburtstag|geb\\.-Datum|born(?: on)?|DOB|D\\.O\\.B\\.|date of birth|birth ?date|birthday|née? le|nacid[oa] el|nat[oa] il|\\*)\\s*[:.]?\\s*(?:am |on |the )?(\(datePattern))", group: 1, needs: [.digit], rank: 88, caseless: true),
        rule(.date, datePattern, needs: [.digit], rank: 40, caseless: true),
        // "$1178.64" as a whole, not "$117". Groups of three with a mark between them, or digits without one.
        rule(.money, "(?:€|\\$|£|CHF|EUR|USD|GBP)\\s?(?:\\d{1,3}(?:[.,'’ \\u00A0\\u202F]\\d{3})+(?:[.,]\\d{1,2})?|\\d{1,18}(?:[.,]\\d{1,18})?)(?!\\d)|(?<!\\d)(?<!\\d[.,])(?:\\d{1,3}(?:[.,'’ \\u00A0\\u202F]\\d{3})+(?:[.,](?:\\d{1,2}|-))?|\\d{1,18}(?:[.,](?:\\d{1,18}|-))?)\\s?(?:€|EUR\\b|Euro\\b|USD\\b|GBP\\b|CHF\\b|£|\\$)", needs: [.digit], rank: 38),

        // Network and devices
        // postgres://user:password@db.company.com:5432/…
        rule(.network, "(?<=://[^\\s/@\"'<>]{1,200}@)[\\p{L}\\d-]+(?:\\.[\\p{L}\\d-]+)*\\.\\p{L}{2,24}(?![\\p{L}\\d.-]*@)", needs: [.at, .colon], rank: 96),
        rule(.network, "(?<![\\d.\\p{L}])(?<!v|version |version[\"' ]{0,3}[:=][ ]{0,2}[\"'])\\d{1,3}(?:\\.\\d{1,3}){3}(?![\\d.]*\\d|\\p{L})", needs: [.digit, .dot], rank: 70) { Checks.ipv4($0) },
        rule(.network, "(?<![:.\\w])(?:[0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4}(?:%[a-z0-9]+)?(?![:.\\w])", needs: [.colon], rank: 70) { Checks.ipv6($0) },
        rule(.network, "(?<![0-9A-Fa-f:-])(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f:-])", needs: [.digit], rank: 75) { Set($0).count > 2 && $0.lowercased() != "ff:ff:ff:ff:ff:ff" },
        rule(.network, "(?<![\\w.@-])[A-Za-z0-9][\\w-]*(?:\\.[\\w-]+)*\\.(?:local|lan|internal|intranet|corp|localdomain|home\\.arpa|fritz\\.box|ts\\.net|dyndns\\.org|ddns\\.net|myfritz\\.net)\\b", needs: [.dot], rank: 69) { !$0.lowercased().hasPrefix("host.docker") && !$0.lowercased().hasPrefix("docker.") },
        rule(.network, "\\\\\\\\[A-Za-z0-9][\\w.-]+(?=\\\\)", needs: [.backslash], rank: 68),
        rule(.network, "(?<![\\w-])[\\p{L}0-9]+(?:s|’s|'s)?-(?:MacBook|iMac|Mac|MBP|MBA|iPhone|iPad|PC|Laptop|Notebook|Desktop)(?:-[\\w-]+)?\\b|\\b(?:DESKTOP|LAPTOP|WIN|PC)-[A-Z0-9]{6,12}\\b", needs: [.dash], rank: 67) { !["android-pc", "apple-mac"].contains($0.lowercased()) },
        rule(.device, "\\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\\b", needs: [.dash, .long], rank: 76) { Set($0).count > 3 && !$0.hasPrefix("00000000-0000-4000-8000") },
        rule(.device, "\\b(?:IMEI|IMSI|ICCID|UDID|S/?N|Serial(?: ?(?:number|no\\.?))?|Seriennummer|Serien-?Nr\\.?)\\s*[:#.]?\\s*((?=[A-Z0-9-]*\\d)[A-Z0-9][A-Z0-9-]{5,})", group: 1, needs: [.digit], rank: 79, caseless: true),
        rule(.coordinates, "(?<![\\d.])[-+]?\\d{1,3}\\.\\d{4,}\\s*,\\s*[-+]?\\d{1,3}\\.\\d{4,}(?![\\d.]*\\d)", needs: [.digit, .dot], rank: 71) { Checks.isPoint($0) },
        // "location=48.137,11.576" in a log, "POINT(11.576 48.137)" in a database
        rule(.coordinates, "\\b(?:location|loc|coords?|coordinates|position|latlo?ng?|lonlat|gps|geo|standort|koordinaten)[\"']?\\s{0,2}[:=]\\s{0,2}[\"'\\[(]{0,2}([-+]?\\d{1,3}\\.\\d{3,}\\s{0,2}[,;/]\\s{0,2}[-+]?\\d{1,3}\\.\\d{3,})(?![\\d.]*\\d)", group: 1, needs: [.digit, .dot], rank: 72, caseless: true) { Checks.isPoint($0) },
        rule(.coordinates, "\\bPOINT\\s?Z?\\s?\\(\\s?([-+]?\\d{1,3}\\.\\d{2,}\\s[-+]?\\d{1,3}\\.\\d{2,})", group: 1, needs: [.digit, .dot], rank: 72, caseless: true) { Checks.isPoint($0) },
        rule(.coordinates, "\\b(?:lat|latitude|lon|lng|longitude|breitengrad|längengrad)[\"']?\\s{0,2}[:=]\\s{0,2}[\"']?([-+]?\\d{1,3}\\.\\d{2,})(?![\\d.]*\\d)", group: 1, needs: [.digit, .dot], rank: 72, caseless: true) { abs(Double($0) ?? 999) <= 180 },
        rule(.coordinates, "\\d{1,3}\\s?°\\s?\\d{1,2}\\s?['’′]\\s?(?:\\d{1,2}(?:[.,]\\d+)?\\s?[\"”″]?)?\\s?[NSns]\\W{1,4}\\d{1,3}\\s?°\\s?\\d{1,2}\\s?['’′]\\s?(?:\\d{1,2}(?:[.,]\\d+)?\\s?[\"”″]?)?\\s?[EWOewo]", needs: [.digit], rank: 71),

        // User names in paths and profiles
        rule(.username, "(?:/Users/|/home/|\\b[A-Za-z]:\\\\{1,2}(?:Users|Benutzer|Dokumente und Einstellungen|Documents and Settings)\\\\{1,2})([^/\\\\\\s\"'<>:|*?]+(?: [\\p{L}]+(?=[/\\\\]))?)", group: 1, rank: 74) { !["shared", "public", "default", "runner", "root", "admin", "administrator", "user", "username", "you", "me", "ubuntu", "node", "app", "vscode", "docker", "all", "user1", "user2", "<user>", "guest"].contains($0.lowercased()) },
        rule(.username, "(?:github|gitlab|bitbucket|codeberg)\\.(?:com|org)[/:]([A-Za-z0-9][A-Za-z0-9-]{0,38})(?=/|\\b)", group: 1, needs: [.dot], rank: 73) { !["orgs", "features", "marketplace", "topics", "settings", "apps", "about", "sponsors", "login", "search", "explore", "apple", "microsoft", "google", "facebook", "actions", "docker", "nodejs", "python", "swiftlang", "rust-lang", "golang", "vercel"].contains($0.lowercased()) },
        rule(.username, "(?:linkedin\\.com/(?:in|pub)|xing\\.com/profile|facebook\\.com|instagram\\.com|twitter\\.com|x\\.com|tiktok\\.com|t\\.me|twitch\\.tv|reddit\\.com/u(?:ser)?|threads\\.net|medium\\.com|youtube\\.com/(?:c|user)|steamcommunity\\.com/(?:id|profiles)|paypal\\.me|ko-fi\\.com|patreon\\.com|soundcloud\\.com|open\\.spotify\\.com/user|bsky\\.app/profile)/@?([\\w.%-]{2,60})", group: 1, needs: [.slash], rank: 73, caseless: true) { !["share", "sharer", "intent", "home", "watch", "p", "explore", "hashtag", "login", "groups", "events", "pages"].contains($0.lowercased()) },
        rule(.username, "(?<![\\w@/.:-])@[A-Za-z_][A-Za-z0-9_.]{2,30}[A-Za-z0-9_](?![\\w@/(])", needs: [.at], scope: .prose, rank: 45, unsure: false) { !["@param", "@return", "@returns", "@media", "@import", "@override", "@example", "@deprecated", "@see", "@throws", "@author", "@since", "@todo", "@type", "@property", "@charset", "@font-face", "@keyframes", "@here", "@everyone", "@channel", "@available", "@main", "@state"].contains($0.lowercased()) },
        rule(.username, "\\b[a-z][a-z0-9._-]{1,30}(?=@[A-Za-z0-9-]+(?::|\\s?[~$#]))", needs: [.at], rank: 66),
        // "failed login for user 'alund' from", "invalid user alund"
        rule(.username, "\\b(?:user|login|account|benutzer|nutzer)\\s[\"'„“‚]([\\w.@-]{3,40})[\"'“”‘]", group: 1, rank: 65, caseless: true) { s in !Names.isEveryday(s) && !systemUsers.contains(s.lowercased()) },
        rule(.username, "\\bfor\\s(?:invalid\\s)?user\\s([a-z][\\w.-]{2,30})(?=\\s(?:from|on|at|via)\\b|$)", group: 1, rank: 65) { s in !Names.isEveryday(s) && !systemUsers.contains(s) },
        // "TODO(eckart): …"
        rule(.username, "\\b(?:TODO|FIXME|HACK|XXX|NOTE)\\(@?([a-z][\\w.-]{2,30})\\)", group: 1, rank: 65) { s in !Names.isEveryday(s) && !systemUsers.contains(s) },
        // "My login sodwyer stopped working"
        rule(.username, "\\b(?:my|mein|your|dein|ihr|his|her|our|unser)e?\\s(?:login|user ?name|benutzername|nutzername|account|kennung)\\s(?:(?:is|ist|lautet|heißt)\\s)?[\"'„“‚]?([a-z0-9][\\w.-]{3,30}\\w)", group: 1, rank: 64, caseless: true) { s in s.contains(where: \.isLetter) && (s.contains(where: \.isNumber) || !Names.isEveryday(s) && !s.contains("-")) },
        rule(.username, "\\b(?:User(?:name)?|Login|Benutzer(?:name)?|Nutzername|Account|Handle|Nickname|Discord|Steam|Instagram|Telegram|Skype|Xbox|PSN)\\s*:\\s*@?([\\w.#-]{3,40})", group: 1, needs: [.colon], rank: 65, caseless: true) { !["true", "false", "null", "none", "nil", "string"].contains($0.lowercased()) },

        rule(.idNumber, "(?:AUSWEIS|IDENTITY CARD|PASSPORT|REISEPASS|FÜHRERSCHEIN|DRIVING LICEN[CS]E)[^\\p{L}\\d]*(?:N[ro]\\.?\\s*)?([A-Z]{0,2}\\d[A-Z0-9]{5,})", group: 1, needs: [.digit], rank: 77),
        // "Ort, Datum: Bonn, 03.11.2026"
        rule(.place, "\\b(?:Ort, ?Datum|Ort und Datum|Place(?:,| and) ?date)\\s*:?\\s*(\\p{Lu}[\\p{L} .-]{1,40}?)(?=,|\\s+(?:den\\s)?\\d)", group: 1, needs: [.digit], rank: 72, caseless: false),
        // "wohnt in Karlsruhe", "born in Leeds"
        rule(.place, "\\b(?:wohn(?:t|en|haft|e)?|leb(?:t|en|e)|geboren|umgezogen|zieht|lives?|living|born|based|resident|resides?|grew up|moved|located|ansässig|habite|vive|nat[oa]|née?)\\s+(?:in|nach|to|from|aus|at|à|en|a)\\s+(\\p{Lu}[\\p{L}.-]+(?:\\s(?:am|an der|ob der|im|bei|upon|on|de|la)?\\s?\\p{Lu}[\\p{L}-]+)?)", group: 1, needs: [.letter], rank: 53),

        // Links
        rule(.link, "\\b(?:https?|ftp|sftp|smb|afp)://[^\\s\"'<>\\]})]+[^\\s\"'<>\\]}).,;:!?]|\\bwww\\.[\\p{L}0-9-]+(?:\\.[\\p{L}0-9-]+)+(?:/[^\\s\"'<>)]*)?", needs: [.dot], rank: 78, caseless: true) { !isPublicLink($0) },
        // "nordwind-energie.de" without www
        rule(.link, "(?<![\\w@/.-])(?:[\\p{L}0-9](?:[\\p{L}0-9-]{0,61}[\\p{L}0-9])?\\.){0,3}[\\p{L}0-9][\\p{L}0-9-]{1,61}[\\p{L}0-9]\\.(?:de|com|net|org|at|ch|eu|dev|io|fr|nl|se|dk|pl|info|biz|shop|online|berlin|hamburg|koeln|cologne|bayern|swiss|co\\.uk|org\\.uk|com\\.au)(?:/[^\\s\"'<>)`]*[^\\s\"'<>)`.,;:!?])?(?![\\w-]|\\.\\w|\\()", needs: [.dot, .letter], scope: .proseAndValues, rank: 38) { s in
            guard !isPublicLink("https://" + s), let host = host(of: s), !Detector.mailHosts.contains(host) else { return false }
            let parts = host.split(separator: ".").map(String.init); return !famous.contains(parts[max(0, parts.count - 2)]) && !["socket.io", "asp.net", "ado.net", "vb.net", "paint.net", "draw.io"].contains(host) && parts.contains { $0.contains(where: \.isLetter) && $0.count > 2 }
        },

        // Addresses
        rule(.address, "(?:\\b\\p{Lu}[\\p{L}.'’-]*[ -]){0,3}\\p{Lu}?[\\p{L}'’-]*(?i:stra(?:ß|ss)e|str\\.|weg|allee|platz|gasse|gässchen|damm|ufer|chaussee|steig|pfad|promenade|siedlung|graben|markt|hof|berg|ring|wall|feld|garten|winkel|stieg|twiete|kamp|bogen|zeile|stiege|laan|straat|gracht|plein|kade|vej|gatan|gade)\\s?\\d{1,4}\\s?[a-zA-Z]?(?:\\s?[-–/]\\s?\\d{1,4}\\s?[a-zA-Z]?)?(?![\\d\\p{L}])(?:(?:\\s*[,|·]\\s*|\\s*\\n\\s*|\\s{1,3})(?:[A-Z]{1,2}[- ])?\\d{4,5}\\s?(?:[A-Z]{2}\\s)?[ ]\\p{Lu}[\\p{L}./()-]+(?:[ -](?:an der|am|im|ob der|bei|in|vor der|a\\.|v\\.|d\\.)?[ ]?\\p{Lu}[\\p{L}./-]+){0,3})?", needs: [.digit], rank: 86) { s in s.first?.isUppercase == true && !["Seite ", "Artikel ", "Bild "].contains(where: s.hasPrefix) },
        rule(.address, "\\b(?:(?:Am|An der|An den|Im|In der|In den|Auf der|Auf dem|Zum|Zur|Unter den|Unterm|Hinter der|Vor dem|Alter|Alte|Neuer|Neue|Großer|Große)\\s\\p{Lu}[\\p{L}-]+(?:\\s\\p{Lu}[\\p{L}-]+)?)\\s\\d{1,4}\\s?[a-z]?(?=\\s*[,\\n]\\s*(?:D-)?\\d{4,5}\\s)", needs: [.digit], rank: 86),
        rule(.address, "(?:\\b(?:D|A|CH|DE|AT)[- ]?|(?<![\\w.,/]|\\w-))(?<!\\d)\\d{5}\\h\\p{Lu}[\\p{L}ß.-]+(?:[ -](?:an der|am|im|ob der|bei|in|vor der|a\\.|v\\.|d\\.)?[ ]?\\p{Lu}[\\p{L}.()-]+){0,2}(?<![.(-])", needs: [.digit], scope: .proseAndValues, rank: 64) { s in
            let words = s.split(separator: " ").map(String.init); guard let i = words.firstIndex(where: { $0.contains(where: \.isNumber) }), i + 1 < words.count else { return false }
return !words[i + 1].hasPrefix("USt") && !counted.contains(words[i + 1].lowercased().trimmingCharacters(in: .punctuationCharacters)) },
        rule(.address, "\\b\\d{1,6}[A-Za-z]?\\h(?:(?:N|S|E|W|NE|NW|SE|SW|North|South|East|West)\\.?\\h)?(?:[A-Z0-9][\\w.'’-]*\\h){1,4}(?:Street|St|Avenue|Ave|Road|Rd|Lane|Ln|Drive|Dr|Boulevard|Blvd|Court|Ct|Place|Pl|Square|Sq|Way|Terrace|Close|Crescent|Parkway|Pkwy|Highway|Hwy|Circle|Cir|Trail|Mews|Grove|Gardens|Hill|Row|Walk)\\b\\.?(?:,?\\s(?:Apt|Apartment|Suite|Ste|Unit|Floor|Fl|#)\\.?\\s?[\\w-]+)?(?:(?:,\\s*|\\s*\\n\\s*)[A-Z][\\p{L}.'’-]+(?:\\s[A-Z][\\p{L}.'’-]+){0,3})?(?:,?\\s*\\n?\\s*(?:[A-Z]{2}\\s\\d{5}(?:-\\d{4})?|[A-Z]{1,2}\\d[A-Z\\d]?\\s?\\d[A-Z]{2}))?", needs: [.digit], rank: 86),
        rule(.address, "\\b(?!(?:Call|Visit|From|In|At|To|Near|Of|And|Or|The|Born|Lives|Living|Moved|Located|Office|Address|City|Location)\\h)\\p{Lu}[\\p{L}.'’-]{1,20}(?:\\h[\\p{L}.'’-]{1,20}){0,2},\\s(?:AL|AK|AZ|AR|CA|CO|CT|DE|FL|GA|HI|ID|IL|IN|IA|KS|KY|LA|ME|MD|MA|MI|MN|MS|MO|MT|NE|NV|NH|NJ|NM|NY|NC|ND|OH|OK|OR|PA|RI|SC|SD|TN|TX|UT|VT|VA|WA|WV|WI|WY|DC)\\s\\d{5}(?:-\\d{4})?\\b", needs: [.digit], rank: 63),
        rule(.address, "\\b(?:GIR ?0AA|[A-PR-UWYZ](?:\\d{1,2}|[A-HK-Y]\\d|[A-HK-Y]\\d\\d|\\d[A-HJKSTUW]|[A-HK-Y]\\d[ABEHMNPRV-Y])\\s\\d[ABD-HJLNP-UW-Z]{2})\\b", needs: [.digit, .letter], scope: .proseAndValues, rank: 58),
        rule(.address, "\\b\\d{1,4}(?:\\s?(?:bis|ter))?,?\\s(?:rue|avenue|av\\.|boulevard|bd|place|chemin|allée|impasse|quai|route|cours)\\s(?:de la |de l'|du |des |de |d')?[\\p{L}'’-]+(?:\\s\\p{Lu}[\\p{L}'’-]+){0,3}(?:,?\\s*\\n?\\s*\\d{5}\\s\\p{Lu}[\\p{L}-]+(?:[ -]\\p{Lu}?[\\p{L}-]+){0,3})?", needs: [.digit], rank: 86, caseless: false),
        rule(.address, "\\b(?:Calle|C/|Avenida|Avda\\.?|Plaza|Paseo|Via|Viale|Piazza|Corso|Largo|Vicolo|Rua|Praça|ul\\.|Ulica|al\\.)\\s(?:de la |de los |del |de |della |dei |delle |da |do )?\\p{Lu}[\\p{L}.'’ -]{2,40}?,?\\s(?:n[º°.]\\s?)?\\d{1,4}[a-zA-Z]?\\b(?:,?\\s*\\n?\\s*\\d{2}-?\\d{3}\\s\\p{Lu}[\\p{L}-]+(?:\\s\\p{Lu}[\\p{L}-]+){0,2})?", needs: [.digit], rank: 86),
        rule(.address, "\\b(?:Postfach|P\\.? ?O\\.? Box|Apartado|Casella postale|BP)\\s\\d[\\d ]{1,8}\\d\\b(?!\\s?/)", needs: [.digit], rank: 62),
        rule(.address, "\\b\\d{4}\\s?[A-Z]{2}\\s{1,2}\\p{Lu}[\\p{L}'’-]+(?:\\s\\p{Lu}[\\p{L}'’-]+)?\\b", needs: [.digit, .letter], scope: .proseAndValues, rank: 55),

        // Plates: only with a hint in text; pictures use a plate detector.
        rule(.plate, "\\b(?:Kennzeichen|Kfz-Kz\\.?|Nummernschild|amtl\\. Kennzeichen|licen[cs]e plate|number plate|plate(?: number)?|registration|Reg\\.? ?No\\.?|plaque|matrícula|targa)\\s*(?:number|no\\.?|nr\\.?)?\\s*(?::|lautet|ist|is|war|was)?\\s*((?=[A-ZÄÖÜ0-9 -]*\\d)[A-ZÄÖÜ0-9][A-ZÄÖÜ0-9]{0,3}[ -]?[A-ZÄÖÜ0-9]{1,4}(?:[ -]?[A-ZÄÖÜ0-9]{1,5})?)\\b", group: 1, needs: [.digit], rank: 79),
        rule(.plate, "(?<![\\p{L}\\d-])[A-ZÄÖÜ]{1,3}[- ][A-Z]{1,2}[ -]?[1-9]\\d{0,3}[EH]?(?![\\p{L}\\d-])", needs: [.digit, .letter], rank: 56) { germanPlate($0) },
    ]

    static func looksLikeDate(_ s: String) -> Bool { dateOnly.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }
    private static let dateOnly = try! NSRegularExpression(pattern: "^\\s*(?:\(datePattern))\\s*$", options: .caseInsensitive)

    /// Real German district codes. "DIN EN 12" and "A 4" aren't plates.
    private static let districts: Set<String> = Set("A AA AB ABG ABI AC AE AH AIB AIC AK ALF ALZ AM AN ANA ANG ANK AP APD AR ARN ART AS ASL ASZ AT AU AUR AW AZ AZE B BA BAD BAR BB BBG BBL BC BCH BD BED BER BF BGD BGL BH BI BID BIN BIR BIT BIW BK BKS BL BLB BLK BM BN BNA BO BÖ BOG BOH BOR BOT BRA BRB BRG BRK BRL BRV BS BSB BSK BT BTF BÜD BUL BÜR BÜS BÜZ BZ BZA C CA CAS CB CE CHA CLP CLZ CO COC COE CR CUX CW D DA DAH DAN DAU DBR DD DE DEG DEL DGF DH DI DIL DIN DIZ DKB DL DLG DM DN DO DON DU DUD DÜW DW DZ E EA EB EBE EBN EBS ECK ED EE EF EG EH EI EIC EIL EIN EIS EL EM EMD EMS EN ER ERB ERH ERK ERZ ES ESB ESW EU EW F FB FD FDB FDS FEU FF FFB FG FI FKB FL FLÖ FN FO FOR FR FRG FRI FRW FS FT FTL FÜ FÜS FW FZ G GA GAN GAP GC GD GDB GE GEL GEM GEO GER GF GG GHA GHC GI GK GL GLA GM GMN GN GNT GÖ GOA GOH GP GR GRA GRH GRI GRM GRZ GS GT GTH GÜ GUB GUN GVM GW GZ H HA HAL HAM HAS HB HBN HBS HC HCH HD HDH HDL HE HEB HEF HEI HEL HER HET HF HG HGN HGW HH HHM HI HIG HIP HK HL HM HMÜ HN HO HOG HOH HOL HOM HOR HÖS HOT HP HR HRO HS HSK HST HU HUS HV HVL HWI HX HY HZ IGB IK IL ILL IN IZ J JE JL JÜL K KA KB KC KE KEH KEL KEM KF KG KH KI KIB KK KL KLE KLZ KM KN KO KÖN KÖT KÖZ KR KRU KS KT KU KÜN KUS KY KYF L LA LAU LB LBS LBZ LC LD LDK LDS LEO LER LEV LG LI LIB LIF LIP LL LM LN LÖ LÖB LOS LP LR LRO LSA LSN LSZ LU LÜN LUP LWL M MA MAB MAI MAK MAL MB MC MD ME MED MEG MEI MEK MEL MER MET MG MGH MGN MH MHL MI MIL MK MKK ML MM MN MO MOD MOL MON MOS MQ MR MS MSE MSH MSP MST MTK MTL MÜ MÜB MÜR MW MY MYK MZ MZG N NAB NAI NAU NB ND NDH NE NEA NEB NEC NEN NES NEW NF NH NI NK NL NM NMB NMS NÖ NOH NOL NOM NOR NP NR NRW NT NU NVP NW NWM NY NZ OA OAL OB OBG OC OCH OD OE OF OG OH OHA ÖHR OHV OHZ OK OL OP OPR OR OS OSL OVI OVL OVP OZ P PA PAF PAN PAR PB PCH PE PEG PF PI PIR PL PLÖ PM PN PR PRÜ PS PW PZ QFT QLB R RA RC RD RDG RE REG REH REI RG RH RI RID RIE RL RM RO ROD ROF ROK ROL ROS ROT ROW RS RSL RT RU RÜD RÜG RV RW RZ S SAB SAD SAN SAW SB SBG SBK SC SCZ SDH SDL SDT SE SEB SEE SEF SEL SFB SFT SG SGH SH SHA SHG SHK SHL SI SIG SIM SK SL SLE SLF SLK SLN SLS SLÜ SLZ SM SN SO SOB SOG SOK SÖM SON SP SPB SPN SR SRB SRO ST STA STB STD STE STL SU SUL SÜW SW SWA SZ SZB TBB TDO TE TET TF TG THL THW TIR TO TÖL TP TR TS TT TÜ TUT UE UEM UFF UH UL UM UN USI V VAI VB VEC VER VG VIB VIE VIT VK VOH VR VS W WA WAF WAK WAN WAT WB WBS WDA WE WEL WEN WER WES WF WG WHV WI WIL WIS WIT WIZ WK WL WLG WM WMS WN WND WO WOB WOH WOL WOR WOS WR WRN WS WSF WST WSW WT WTL WTM WÜ WUG WÜM WUN WUR WW WZ WZL X Y Z ZE ZEL ZI ZIG ZP ZR ZW ZZ".split(separator: " ").map(String.init))
    static func germanPlate(_ s: String) -> Bool {
        // The usual written form has a hyphen or two separate groups: "B-AB 1234".
        let parts = s.split(whereSeparator: { $0 == "-" || $0 == " " }).map(String.init)
        guard parts.count >= 2, districts.contains(parts[0]), !(parts[0] == "DIN" || parts[0] == "IN" || parts[0] == "EN" || parts[0] == "AM" || parts[0] == "PDF") else { return false }
        return s.contains("-") && s.filter(\.isNumber).count >= 2 || parts.count == 3 && s.filter(\.isNumber).count >= 3
    }

    private static let publicHosts: Set<String> = ["w3.org", "schema.org", "openxmlformats.org", "openxps.org", "xfa.org", "purl.org", "xmlsoap.org", "microsoft.com", "apple.com", "google.com", "googleapis.com", "gstatic.com", "cloudflare.com", "jsdelivr.net", "unpkg.com", "jquery.com", "bootstrapcdn.com", "fontawesome.com", "wikipedia.org", "wikimedia.org", "mozilla.org", "github.com", "githubusercontent.com", "npmjs.com", "npmjs.org", "pypi.org", "python.org", "swift.org", "rust-lang.org", "golang.org", "nodejs.org", "docker.com", "docker.io", "apache.org", "gnu.org", "opensource.org", "creativecommons.org", "json-schema.org", "json.org", "yaml.org", "iana.org", "ietf.org", "iso.org", "ns.adobe.com", "adobe.com", "inkscape.org", "sodipodi.sourceforge.net", "topografix.com", "opengis.net", "openstreetmap.org", "xml.org", "oasis-open.org", "example.com", "example.org", "example.net", "localhost", "stackoverflow.com", "youtube.com", "youtu.be", "vimeo.com", "npm.pkg.github.com", "debian.org", "ubuntu.com", "homebrew.sh", "gradle.org", "maven.org", "android.com", "jetbrains.com", "openoffice.org", "libreoffice.org", "documentfoundation.org", "idpf.org", "dublincore.org", "garmin.com", "xmlns.com", "ogp.me", "drupal.org", "wordpress.org"]
    /// "10080 Minuten" is no postcode with a town.
    private static let counted: Set<String> = Set("""
    euro eur usd chf cent dollar franken mark pfund stück personen menschen leute einwohner mitarbeiter mitarbeitende beschäftigte kunden kundinnen nutzer nutzerinnen teilnehmer besucher zuschauer fans follower abonnenten mitglieder studierende studenten schüler haushalte familien fahrzeuge autos wohnungen arbeitsplätze tote verletzte soldaten
    sekunden minuten stunden tage nächte wochen monate jahre mal meter kilometer zentimeter millimeter meilen hektar quadratmeter quadratkilometer kubikmeter liter tonnen kilogramm kilo gramm watt kilowatt kilowattstunden volt ampere ps hertz grad kalorien kilokalorien rpm pixel
    punkte zeilen zeichen wörter seiten dateien bilder fotos videos einträge datensätze artikel bücher exemplare fälle einheiten aufrufe schritte stimmen prozent token tokens items users rows bytes kb mb gb tb views steps people seconds minutes hours days weeks months years lines words pages files images entries records requests customers employees members points miles feet meters times percent
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// Everybody is a customer of these.
    private static let famous: Set<String> = ["amazon", "ebay", "google", "apple", "microsoft", "paypal", "netflix", "spotify", "facebook", "instagram", "twitter", "youtube", "linkedin", "xing", "whatsapp", "telegram", "tiktok", "bahn", "dhl", "dpd", "ups", "fedex", "wikipedia", "booking", "airbnb", "otto", "zalando", "ikea", "github", "openai", "anthropic", "discord", "reddit", "twitch", "slack", "zoom", "dropbox", "adobe"]
    static func isPublicLink(_ link: String) -> Bool {
        guard let host = host(of: link) else { return false }
        if Checks.ipv4(host) { return false }
        if host == "127.0.0.1" || host == "0.0.0.0" || !host.contains(".") { return true }
        let parts = host.split(separator: "."); return publicHosts.contains(host) || (2...max(2, parts.count)).contains { publicHosts.contains(parts.suffix($0).joined(separator: ".")) }
    }
    static func host(of link: String) -> String? {
        var s = Substring(link.lowercased()); if let r = s.range(of: "://") { s = s[r.upperBound...] }
        s = s.prefix { !"/?#".contains($0) }; if let at = s.lastIndex(of: "@") { s = s[s.index(after: at)...] }
        s = s.prefix { $0 != ":" }; if s.hasPrefix("www.") { s = s.dropFirst(4) }
        return s.isEmpty ? nil : String(s)
    }

    static func features(_ s: NSString) -> Needs {
        var f: Needs = []; let n = s.length; var run = 0
        var buf = [unichar](repeating: 0, count: min(n, 4096)), at = 0
        while at < n {
            let c = min(4096, n - at); s.getCharacters(&buf, range: NSRange(location: at, length: c))
            for i in 0..<c {
                let u = buf[i]
                switch u {
                case 0x30...0x39: f.insert(.digit); run += 1
                case 0x40: f.insert(.at)
                case 0x28, 0x5B: if n < 1_000_000 { f.insert(.at) }; run = 0     // "(at)", "[at]"
                case 0x3A: f.insert(.colon); run = 0
                case 0x2F: f.insert(.slash)
                case 0x2D: f.insert(.dash); run += 1
                case 0x2E: f.insert(.dot); run += 1
                case 0x5C: f.insert(.backslash); run = 0
                case 0x20, 0x09, 0x0A, 0x0D: run = 0
                default: f.insert(.letter); run += 1
                }
                if run >= 16 { f.insert(.long) }
            }
            at += c
        }
        return f
    }

    private static let cookieHeader = try! NSRegularExpression(pattern: "\\bcookie[\"']?\\s{0,3}[:=]\\s{0,3}[\"']?([^\\n\"']{3,8000})", options: .caseInsensitive)
    private static let cookiePair = try! NSRegularExpression(pattern: "(?:^|;)\\s*([^=;\\s]{1,100})=([^;\\s]{1,4000})")
    /// "Cookie: sessionid=…; lang=de": whoever has the value is logged in.
    static func cookies(in text: String) -> [Span] {
        guard text.range(of: "cookie", options: .caseInsensitive) != nil else { return [] }; let ns = text as NSString; var out: [Span] = []
        for h in cookieHeader.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let at = h.range(at: 1); for p in cookiePair.matches(in: ns.substring(with: at), range: NSRange(location: 0, length: at.length)) {
                let r = NSRange(location: at.location + p.range(at: 2).location, length: p.range(at: 2).length), name = ns.substring(with: NSRange(location: at.location + p.range(at: 1).location, length: p.range(at: 1).length)).lowercased()
                guard !["path", "domain", "expires", "max-age", "samesite", "priority", "version"].contains(name), r.length >= 6 || ["sess", "sid", "token", "auth", "user", "uid", "id"].contains(where: { name.contains($0) }) else { continue }
                out.append(Span(range: r, category: .secret, source: .pattern, rank: 88))
            }
        }
        return out
    }

    static func find(in text: String, role: TextUnit.Role) -> [Span] {
        let ns = text as NSString; guard ns.length >= 3 else { return [] }
        let have = features(ns); var out: [Span] = have.contains(.colon) || have.contains(.long) ? cookies(in: text) : []; let whole = NSRange(location: 0, length: ns.length)
        guard !have.isDisjoint(with: [.digit, .at, .colon, .slash, .dash, .long, .dot]) || have.contains(.letter) else { return [] }
        for r in rules where have.isSuperset(of: r.needs) {
            if r.scope == .prose, role != .prose { continue }
            if r.scope == .proseAndValues, role == .code || role == .identifier { continue }
            r.regex.enumerateMatches(in: text, range: whole) { m, _, _ in
                guard let m, m.range(at: r.group).location != NSNotFound else { return }
                var range = m.range(at: r.group); guard range.length > 0 else { return }
                while range.length > 0, let u = UnicodeScalar(ns.character(at: range.location + range.length - 1)), CharacterSet.whitespacesAndNewlines.contains(u) { range.length -= 1 }
                guard range.length > 0 else { return }
                if let check = r.check, !check(ns.substring(with: range)) { return }
                if r.category == .address, r.rank == 86 { range = Names.street(range, in: ns) }
                out.append(Span(range: range, category: r.category, source: .pattern, isUnsure: r.unsure, rank: r.rank))
            }
        }
        // "22 Marlowe Close, Lewisham SE13 7QX": the street already takes the "SE" of the postcode.
        for i in out.indices where out[i].category == .address && out[i].rank == 86 { if let j = out.firstIndex(where: { $0.category == .address && $0.rank == 58 && NSIntersectionRange($0.range, out[i].range).length > 0 || $0.category == .address && $0.rank == 58 && $0.range.location == NSMaxRange(out[i].range) + 1 }) { out[i].range = NSUnionRange(out[i].range, out[j].range) } }
        // "…:password@host.com" in a web address looks like an email.
        let logins = out.filter { $0.category == .secret && $0.rank == 97 }
        if !logins.isEmpty { out.removeAll { e in e.category == .email && logins.contains { NSIntersectionRange($0.range, e.range).length > 0 } } }
        return out
    }
}
