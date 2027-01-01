import Foundation

/// Decides from a field name ("Vorname", customer.email, date_of_birth) what its value is.
enum FieldNames {
    private static let table: [(Category, [String])] = [
        (.person, ["mitglied", "mitglieder", "mitgliedsname", "member", "member name", "kunde", "kundin", "customer", "client", "mandant", "mandantin", "spieler", "spielerin", "player", "trainer", "trainerin", "coach", "betreuer", "betreuerin", "spender", "spenderin", "donor", "auftraggeber", "auftragnehmer", "begünstigter", "begünstigte", "zahlungsempfänger", "zahlungspflichtiger", "bewerber", "bewerberin", "candidate", "schülerin", "lehrerin", "ärztin", "klassenlehrer", "klassenlehrerin", "erziehungsberechtigte", "erziehungsberechtigter", "parent", "guardian", "next of kin", "kind", "ehemann", "ehefrau", "husband", "wife", "erstellt von", "geändert von", "bearbeitet von", "unterschrieben von", "vertreten durch", "vertreter", "officer", "complainant", "tenant", "name", "vorname", "nachname", "familienname", "geburtsname", "rufname", "firstname", "first name", "last name", "lastname", "surname", "given name", "givenname", "family name", "familyname", "middle name", "full name", "fullname", "display name", "displayname", "customer name", "contact name", "real name", "maiden name", "nom", "prenom", "prénom", "nombre", "apellido", "apellidos", "cognome", "voornaam", "achternaam", "imie", "nazwisko", "naam", "ansprechpartner", "kontaktperson", "caller", "anrufer", "anruferin", "requester", "requested by", "reported by", "submitted by", "opened by", "assigned to", "signed by", "spoke to", "melder", "antragsteller", "antragstellerin", "ansprechpartnerin", "witness", "zeuge", "victim", "claimant", "applicant", "beneficiary", "payee", "payer", "passenger", "guest", "gast", "bearbeiter", "sachbearbeiter", "sachbearbeiterin", "contact person", "author", "authors", "creator", "autor", "auteur", "verfasser", "owner", "besitzer", "inhaber", "kontoinhaber", "account holder", "karteninhaber", "cardholder", "card holder", "manager", "supervisor", "vorgesetzter", "employee", "mitarbeiter", "mitarbeiterin", "patient", "patientin", "client name", "kundenname", "mieter", "mieterin", "tenant name", "vermieter", "landlord", "geschäftsführer", "last modified by", "lastmodifiedby", "modified by", "created by", "createdby", "updated by", "assignee", "reporter", "reviewer", "approver", "sender", "absender", "empfänger", "empfaenger", "recipient", "receiver", "initials", "signature", "unterschrift", "unterzeichner", "versicherter", "versicherungsnehmer", "policy holder", "policyholder", "doctor", "arzt", "hausarzt", "teacher", "lehrer", "student", "schüler", "schueler", "teilnehmer", "participant", "attendee", "organizer", "geburtsort name", "mother", "father", "mutter", "vater", "spouse", "ehepartner", "emergency contact", "notfallkontakt", "driver", "fahrer", "halter", "passagier", "passenger", "guest", "gast", "zimmergast", "cn", "sn", "gn", "ship name", "bill name", "attn", "z.hd.", "zu händen", "sales rep", "salesperson", "verkäufer", "verkaeufer", "käufer", "kaeufer", "buyer", "seller"]),
        (.email, ["email", "e-mail", "e mail", "mail", "email address", "emailaddress", "e-mail-adresse", "emailadresse", "mailadresse", "correo", "courriel", "reply to", "replyto", "mail address"]),
        (.phone, ["phone", "telefon", "tel", "tel.", "telefonnummer", "telephone", "phone number", "phonenumber", "mobile", "mobil", "handy", "handynummer", "mobilnummer", "cell", "cellphone", "fax", "faxnummer", "telefax", "festnetz", "téléphone", "telefono", "teléfono", "telefoon", "rufnummer", "durchwahl", "extension", "whatsapp", "msisdn", "signal"]),
        (.address, ["address", "adresse", "anschrift", "street", "straße", "strasse", "str", "str.", "hausnummer", "house number", "housenumber", "street address", "address line", "addressline", "address1", "address2", "adresszeile", "zip", "zipcode", "zip code", "postal code", "postalcode", "postcode", "post code", "plz", "postleitzahl", "wohnort", "lieferadresse", "rechnungsadresse", "shipping address", "billing address", "delivery address", "adresse postale", "dirección", "direccion", "indirizzo", "adres", "rue", "calle", "via", "home address", "postanschrift", "residence"]),
        (.birthDate, ["birthday", "birthdate", "birth date", "date of birth", "dateofbirth", "dob", "geburtsdatum", "geburtstag", "geb", "geb.", "geb.-datum", "geboren", "geboren am", "date de naissance", "fecha de nacimiento", "data di nascita", "geboortedatum", "born", "bday", "sterbedatum", "date of death"]),
        (.username, ["user", "username", "user name", "login", "loginname", "login name", "benutzer", "benutzername", "nutzername", "nickname", "nick", "handle", "screen name", "screenname", "account name", "accountname", "gamertag", "user id", "userid", "uid", "twitter", "instagram", "discord", "skype", "telegram", "github", "linkedin", "facebook", "mastodon", "samaccountname", "upn", "userprincipalname", "steam id", "steamid", "discord id", "player name", "playername", "home directory", "homedir"]),
        (.organization, ["company", "firma", "firmenname", "company name", "companyname", "unternehmen", "organization", "organisation", "organization name", "org", "employer", "arbeitgeber", "institution", "kunde", "customer", "client", "mandant", "supplier", "lieferant", "vendor", "société", "societe", "empresa", "azienda", "bedrijf", "publisher", "verlag", "school", "schule", "university", "universität", "hochschule", "krankenkasse", "insurance", "versicherung", "klinik", "hospital", "department name", "account"]),
        (.place, ["city", "stadt", "ort", "town", "gemeinde", "location", "standort", "place", "birthplace", "place of birth", "geburtsort", "county", "landkreis", "region", "ville", "ciudad", "città", "plaats", "venue", "district", "stadtteil", "bezirk"]),
        (.plate, ["license plate", "licence plate", "licenseplate", "plate", "plate number", "kennzeichen", "kfz-kennzeichen", "kfz kennzeichen", "nummernschild", "amtliches kennzeichen", "registration number", "number plate", "numberplate"]),
        (.idNumber, ["mrn", "nhs no", "nhs number", "bsnr", "lanr", "kvnr", "vin", "fin", "fahrgestellnummer", "matrikelnummer", "customer id", "customerid", "customer number", "customer no", "kundennummer", "kundennr", "kunden-nr", "kundennr.", "kunden-nr.", "kdnr", "kd-nr", "kd-nr.", "kunden id", "employee id", "employeeid", "employee number", "personalnummer", "mitarbeiternummer", "personal-nr", "personalnr", "invoice number", "invoice no", "invoice id", "rechnungsnummer", "rechnungsnr", "rechnungs-nr", "rechnungs-nr.", "order number", "order id", "orderid", "order no", "bestellnummer", "bestell-nr", "auftragsnummer", "contract number", "contract id", "vertragsnummer", "vertragskonto", "policy number", "policennummer", "versicherungsnummer", "versichertennummer", "versicherten-nr", "krankenversichertennummer", "sozialversicherungsnummer", "rentenversicherungsnummer", "sv-nummer", "member id", "memberid", "member number", "membership number", "mitgliedsnummer", "mitglieds-nr", "patient id", "patientid", "patientennummer", "patienten-id", "mrn", "case number", "fallnummer", "aktenzeichen", "file number", "ssn", "social security number", "social security", "national id", "nationalid", "tax id", "taxid", "tax number", "tin", "steuernummer", "steuer-id", "steuer id", "steuerid", "steueridentifikationsnummer", "idnr", "ust-id", "ust-idnr", "ust-idnr.", "ustid", "umsatzsteuer-id", "vat", "vat id", "vat number", "vatid", "passport", "passport number", "passport no", "reisepass", "reisepassnummer", "passnummer", "ausweisnummer", "personalausweis", "ausweis", "id card", "id number", "driver license", "drivers license", "driver's license", "führerschein", "führerscheinnummer", "license number", "licence number", "matrikelnummer", "student id", "matriculation number", "student number", "booking number", "booking reference", "buchungsnummer", "buchungscode", "pnr", "tracking number", "sendungsnummer", "ticket number", "zählernummer", "zaehlernummer", "meter number", "marktlokation", "malo-id", "handelsregister", "hrb", "registernummer", "dni", "nie", "nif", "cif", "codice fiscale", "bsn", "pesel", "nhs number", "ahv", "ahv-nummer", "insee", "customer ref", "reference number", "referenznummer", "referenz", "mandatsreferenz", "gläubiger-id", "vorgangsnummer", "kassenzeichen", "vin", "fin", "fahrgestellnummer", "fahrzeug-identifizierungsnummer", "badge number", "account id", "accountid", "client id number", "vorgangs-id", "lizenznummer", "license key", "licence key", "lizenzschlüssel"]),
        (.bank, ["iban", "bic", "swift", "account number", "accountnumber", "account no", "kontonummer", "konto-nr", "konto", "kontoverbindung", "bankverbindung", "blz", "bankleitzahl", "routing number", "sort code", "card number", "cardnumber", "credit card", "creditcard", "kreditkarte", "kreditkartennummer", "kartennummer", "cvv", "cvc", "cc number", "ccnumber", "pan", "card expiry", "bank account", "paypal", "bitcoin", "btc", "wallet", "wallet address"]),
        (.secret, ["password", "passwort", "passwd", "pwd", "pass", "passphrase", "kennwort", "secret", "client secret", "clientsecret", "token", "access token", "accesstoken", "refresh token", "refreshtoken", "auth token", "authtoken", "id token", "session token", "bearer", "api key", "apikey", "api secret", "secret key", "secretkey", "private key", "privatekey", "access key", "accesskey", "access key id", "authorization", "auth", "credentials", "cookie", "set-cookie", "session", "session id", "sessionid", "csrf", "csrf token", "pin", "puk", "otp", "salt", "hash", "password hash", "passwordhash", "webhook", "webhook url", "connection string", "connectionstring", "dsn", "database url", "encryption key", "signing key", "license secret", "security answer", "sicherheitsfrage", "mot de passe", "contraseña", "wachtwoord", "sas", "account key", "shared access key", "wifi password", "wlan-schlüssel", "wlan schlüssel", "psk"]),
        (.network, ["ip", "ip address", "ipaddress", "ip-adresse", "ip adresse", "remote addr", "remoteaddr", "remote address", "client ip", "clientip", "source ip", "x forwarded for", "ipv4", "ipv6", "mac", "mac address", "macaddress", "mac-adresse", "host", "hostname", "host name", "rechnername", "computer name", "computername", "machine name", "machinename", "server name", "ssid", "bssid", "dns", "gateway", "domain"]),
        (.device, ["device id", "deviceid", "device identifier", "udid", "imei", "imsi", "iccid", "serial", "serial number", "serialnumber", "seriennummer", "advertising id", "idfa", "idfv", "gaid", "android id", "installation id", "install id", "machine id", "machineid", "uuid", "guid", "fingerprint", "push token", "device name", "devicename", "gerätename", "hardware id", "hwid"]),
        (.coordinates, ["lat", "latitude", "breitengrad", "breite geo", "lon", "lng", "long", "longitude", "längengrad", "laengengrad", "coordinates", "koordinaten", "gps", "geo", "gps position", "gps location", "latlng", "latlong", "geolocation", "geometry"]),
        (.link, ["profile url", "profileurl", "website", "homepage", "webseite", "avatar", "avatar url", "avatarurl", "photo url", "photourl", "picture url", "profile image"]),
        (.date, ["date", "datum", "created", "created at", "createdat", "updated at", "updatedat", "timestamp", "erstellt am", "modified", "last login", "hire date", "eintrittsdatum", "einstellungsdatum", "rechnungsdatum", "invoice date", "order date", "bestelldatum", "termin", "appointment", "due date"]),
        (.money, ["salary", "gehalt", "lohn", "income", "einkommen", "bruttogehalt", "nettogehalt", "wage", "amount", "betrag", "price", "preis", "unit price", "einzelpreis", "total", "summe", "balance", "kontostand", "saldo", "revenue", "umsatz", "brutto", "netto", "miete", "rent", "kaltmiete", "warmmiete"]),
    ]
    /// Field names that are understood and harmless.
    private static let harmless: Set<String> = ["gültig bis", "gültig ab", "expiry", "expires", "valid until", "valid thru", "staatsangehörigkeit", "nationality", "größe", "height", "augenfarbe", "bemerkungen", "remarks", "id", "type", "typ", "status", "state", "count", "anzahl", "menge", "quantity", "qty", "title", "titel", "description", "beschreibung", "version", "color", "colour", "farbe", "size", "größe", "currency", "währung", "language", "sprache", "locale", "country", "land", "country code", "gender", "geschlecht", "age", "alter", "category", "kategorie", "product", "produkt", "article", "artikel", "unit", "einheit", "position", "pos", "index", "level", "role", "rolle", "active", "aktiv", "enabled", "url", "path", "format", "encoding", "width", "height", "department", "abteilung", "product name", "file name", "filename", "class name", "tag", "tags", "label", "text", "value", "key", "comment", "note", "notes", "notiz", "bemerkung", "message", "nachricht", "subject", "betreff", "anrede", "salutation", "jobtitle", "job title", "beruf"]
    /// "name" alone means a person only next to one of these.
    private static let personParents: Set<String> = ["requester", "submitter", "commenter", "requestor", "approver", "reviewer", "tenants", "landlord", "witness", "beneficiary", "cardholder", "subscriber", "follower", "followers", "collaborator", "agent", "caller", "signer", "signatory", "insured", "traveler", "traveller", "payer", "payee", "borrower", "empfänger", "absender", "vermieter", "zeuge", "fahrer", "käufer", "verkäufer", "mandant", "person", "people", "personen", "user", "users", "customer", "customers", "kunde", "kunden", "contact", "contacts", "kontakt", "kontakte", "employee", "employees", "mitarbeiter", "author", "authors", "autor", "member", "members", "mitglied", "mitglieder", "patient", "patients", "patienten", "student", "students", "owner", "client", "clients", "guest", "guests", "gast", "gäste", "participant", "participants", "teilnehmer", "attendee", "attendees", "driver", "sender", "recipient", "from", "to", "cc", "buyer", "seller", "assignee", "creator", "reporter", "manager", "billing", "shipping", "account", "profile", "candidate", "applicant", "bewerber", "tenant", "mieter", "parent", "child", "children", "kinder", "family", "friend", "friends", "staff", "team", "players", "player", "spieler", "passenger", "passengers", "holder", "trkpt"]
    /// "name" next to one of these isn't a person.
    private static let thingParents: Set<String> = ["product", "products", "produkt", "produkte", "item", "items", "artikel", "file", "files", "package", "packages", "dependency", "dependencies", "category", "categories", "script", "scripts", "module", "field", "fields", "column", "columns", "table", "tables", "font", "color", "style", "styles", "theme", "layer", "layers", "node", "nodes", "job", "jobs", "step", "steps", "service", "services", "image", "images", "container", "containers", "event", "events", "metric", "kernelspec", "language_info", "codemirror_mode", "properties", "feature", "features", "crs", "param", "parameter", "parameters", "input", "output", "attribute", "attributes", "game", "level", "country", "currency", "plugin", "plugins", "action", "actions", "workflow", "repository", "tag", "tags", "license"]

    private static let lookup: [String: Category] = {
        var d: [String: Category] = [:]
        for (c, names) in table { for n in names where d[normalize(n)] == nil { d[normalize(n)] = c } }
        return d
    }()

    /// "customerEmail", "customer_email" and "Customer E-Mail:" all become words separated by spaces.
    static func normalize(_ key: String) -> String {
        var out = "", last: Character = " "
        for ch in key {
            if ch.isUppercase, last.isLowercase || last.isNumber { out.append(" ") }
            if ch.isLetter || ch.isNumber { out += ch.lowercased() } else if out.last != " " { out.append(" ") }
            last = ch
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// The whole name is in the list, not only a word in it.
    static func isExact(_ key: String) -> Bool { lookup[normalize(key)] != nil }
    static func isKnown(_ key: String) -> Bool { let n = normalize(key); return lookup[n] != nil || harmless.contains(n) || n.split(separator: " ").contains { harmless.contains(String($0)) } }

    private final class Cache: @unchecked Sendable { var values: [String: Category?] = [:]; let lock = NSLock() }
    private static let cache = Cache()

    static func category(for key: String) -> Category? {
        cache.lock.lock(); if let hit = cache.values[key] { cache.lock.unlock(); return hit }; cache.lock.unlock()
        let result = classify(key)
        cache.lock.lock(); if cache.values.count > 5000 { cache.values.removeAll() }; cache.values[key] = .some(result); cache.lock.unlock()
        return result
    }

    /// "Parent: Maria Weber" stands in a list of members, "parent: Base Layout" and "kind: Deployment" in settings: here the value decides.
    private static let ambiguous: Set<String> = ["kind", "parent", "client", "member", "player", "tenant", "coach", "trainer", "candidate", "guardian", "officer", "mandant", "spieler", "vertreter"]
    static func isAmbiguous(_ key: String) -> Bool { ambiguous.contains(normalize(key.split(separator: ".").last.map(String.init) ?? key)) }
    private static let records: Set<String> = ["order", "invoice", "booking", "contract", "policy", "claim", "shipment", "reservation", "subscription", "account", "case", "receipt", "rechnung", "bestellung", "auftrag", "vertrag", "buchung", "police", "beleg", "konto", "vorgang", "akte", "reservierung", "lieferung"]
    /// "ISO-27001", "SHA-256", "TLS1.3", "ES2022" and "1.2.3" are standards and versions, known to everybody.
    private static func isStandard(_ v: String) -> Bool { v.range(of: "^(?:(?:iso|iec|din|en|rfc|sha|md|aes|rsa|tls|ssl|http|utf|ucs|ecma|ieee|cve|cwe|pep|jep|jsr|nist|fips|pci|sp|arm|mp|ip|ipv|usb|java|jdk|php|node|ios|macos|windows|android|version|ver|net|html|css|sql)[-_/ ]?)+\\d[\\w.-]*$|^es\\d{1,4}$|^[a-z]\\d{1,3}(?:\\.\\d+)*$|^\\d+(?:\\.\\d+){1,3}(?:[-+]\\w+)?$", options: [.regularExpression, .caseInsensitive]) != nil }
    /// "ORD-2026-004417", "INV-2026-AB123", "LH-8K4M2P", "10482999"
    private static func isRecordNumber(_ v: String) -> Bool {
        v.count < 40 && v.filter(\.isNumber).count > 2 && v.range(of: "^(?:#?\\d{6,}|(?:\\p{L}{1,5}[-_/#])?(?=[\\p{L}_/.-]*\\d)[\\p{Lu}\\d]+(?:[-_/.][\\p{Lu}\\d]+)*|\\p{L}{1,5}[-_/#]?\\d[\\d_/.-]{3,})$", options: .regularExpression) != nil && !isStandard(v) && !Patterns.looksLikeDate(v)
    }
    static func category(for key: String, value: String) -> Category? {
        let last = normalize(key.split(separator: ".").last.map(String.init) ?? key), known = category(for: key)
        // {"order": "ORD-2026-004417"}: "order" alone can be anything, with such a value it is the number of one. An "account" is a company, a name or a number.
        if known == nil || known == .organization, records.contains(last), isRecordNumber(value) { return .idNumber }
        guard let c = known, c == .person else { return known }
        if isStandard(value) || isVague(key) && value.range(of: "^\\p{Lu}{1,5}[-_]?\\d[\\d.]*$", options: .regularExpression) != nil { return nil }
        // A column "Customer" with "C-10482". A "name" like that is a thing.
        if !isVague(key), !["kind", "parent"].contains(last), value.range(of: "^(?:\\p{Lu}{1,5}[-_/#]?|#)?\\d[\\d_/.-]{2,}$", options: .regularExpression) != nil, !isStandard(value) { return .idNumber }
        // {"full_name": "openssl@3"}: a package or a repository.
        if value == value.lowercased(), !value.contains(" "), ["full name", "fullname"].contains(normalize(key.split(separator: ".").last.map(String.init) ?? key)), !Names.isGiven(value) { return nil }
        guard isAmbiguous(key) else { return c }
        if Names.couldBePerson(value, strict: true) || Names.find(in: value, role: .value).contains(where: { $0.category == .person && $0.rank >= 57 }) { return c }
        // "Mandant: Obermoser"
        let isSurname = value.range(of: "^\\p{Lu}\\p{Ll}{3,}$", options: .regularExpression) != nil && !Names.isEveryday(value) && !Doubts.tools.contains(value.lowercased())
        return isSurname && !["kind", "parent"].contains(normalize(key.split(separator: ".").last.map(String.init) ?? key)) ? c : nil
    }

    private static func classify(_ key: String) -> Category? {
        let parts = key.split(separator: ".").map { String($0) }
        guard let last = parts.last else { return nil }
        // A price belongs to a thing, but it is an amount.
        if thingFields.contains(normalize(last)) { return lookup[normalize(last)] == .money ? .money : nil }
        let n = normalize(last), parents = parts.dropLast().flatMap { normalize($0).split(separator: " ").map(String.init) }
        // {"kernelspec": {"display_name": "Python 3"}} in notebooks.
        if parents.contains("kernelspec") || parents.contains("kernel") { return nil }
        if n == "name" || n == "names" || n == "nom" {
            if let p = parents.last(where: { personParents.contains($0) || thingParents.contains($0) || lookup[$0] == .organization }) { return personParents.contains(p) ? .person : lookup[p] == .organization ? .organization : nil }
            return parts.count == 1 ? .person : nil
        }
        // {"kunde": {"value": …}} and <Phone><Number>: the parent says it.
        if ["value", "number", "nummer", "text", "string", "content", "t", "v"].contains(n), parts.count > 1 { return classify(parts.dropLast().joined(separator: ".")) }
        if n == "id" { return parents.last.map { personParents.contains($0) } ?? false ? .idNumber : nil }
        // CFBundleDisplayName, "product display name": a thing has the name.
        if n.hasSuffix("name"), let w = n.split(separator: " ").first.map(String.init), ["cfbundle", "bundle", "product", "app", "application", "package", "target", "module", "executable", "scheme", "project", "repository", "repo"].contains(w) { return nil }
        if let hit = lookup[n] { return n.count <= 3 && parts.count > 1 && ["sn", "cn", "gn", "org", "geo"].contains(n) ? hit : hit }
        if let hit = lookup[n.replacingOccurrences(of: " ", with: "")] { return hit }
        if harmless.contains(n) { return nil }
        // Longest known name inside a longer one: "billing contact email address 2", "kunde_vorname".
        let words = n.split(separator: " ").map(String.init).filter { Int($0) == nil }
        guard words.count > 1 || words.first != n else { return compound(n) }
        for length in stride(from: min(words.count, 4), through: 1, by: -1) {
            for start in stride(from: words.count - length, through: 0, by: -1) {
                let w = words[start..<(start + length)].joined(separator: " ")
                if ambiguous.contains(w) { continue }                                // parent_id, client_version, member_count
                if length == 1, ["account", "location", "place", "region", "token", "hash", "session", "auth", "pass", "user", "customer", "client", "host", "owner", "client", "date", "total", "device", "address", "sender", "long", "domain", "mother", "father", "city", "name"].contains(w) {
                    if w == "address", start > 0, ["ip", "mac"].contains(words[start - 1]) { return .network }
                    if start != words.count - 1 { continue }                         // user_count, token_type, date_format
                    if w == "name" { guard start > 0 else { return parts.count == 1 ? .person : nil }; let p = words[start - 1]; return personParents.contains(p) || ["nick", "real", "legal", "birth", "contact", "customer"].contains(p) ? .person : lookup[p] == .organization ? .organization : nil }
                    if w == "user" || w == "customer" || w == "client" || w == "owner" { continue }
                    if w == "date" || w == "total" { return lookup[w] }
                    if w == "hash", !words.contains("password") { continue }
                }
                if let hit = lookup[w] { return ["number", "count", "type", "format", "status", "length", "size", "enabled", "verified", "valid", "required", "limit", "policy", "expires", "expiry", "ttl", "url", "ips", "max", "min", "seconds", "ms", "minutes", "hours", "days", "attempts", "window", "tries", "retries", "path", "file", "dir", "header", "prefix", "suffix", "regex", "pattern", "label", "title", "text", "message", "error", "hint", "placeholder", "description", "help", "port"].contains(words.last!) && start + length < words.count && !(words.last == "number" || words.last == "url") ? nil : hit }
            }
        }
        return compound(n)
    }

    /// German compounds: "Kundentelefonnummer", "Rechnungsempfängername".
    private static func compound(_ n: String) -> Category? {
        guard n.count > 7, !n.contains(" ") else { return nil }
        for (suffix, c) in [("vorname", Category.person), ("nachname", .person), ("kundenname", .person), ("telefon", .phone), ("telefonnummer", .phone), ("handynummer", .phone), ("rufnummer", .phone), ("mailadresse", .email), ("email", .email), ("anschrift", .address), ("adresse", .address), ("strasse", .address), ("straße", .address), ("postleitzahl", .address), ("geburtsdatum", .birthDate), ("kontonummer", .bank), ("iban", .bank), ("passwort", .secret), ("password", .secret), ("kennwort", .secret), ("kennzeichen", .plate), ("nummer", .idNumber), ("phone", .phone), ("username", .username), ("firstname", .person), ("lastname", .person)] where n.hasSuffix(suffix) { return c }
        return nil
    }

    /// "name" alone can be a person, a product or a job. What stands next to it decides.
    static func isVague(_ key: String) -> Bool { let parts = key.split(separator: "."); return ["name", "names", "nom", "display name", "displayname"].contains(normalize(parts.last.map(String.init) ?? key)) && !parts.dropLast().contains { normalize(String($0)).split(separator: " ").contains { personParents.contains(String($0)) } } }
    /// In a program a "driver" drives no car.
    static func isVagueInProgram(_ key: String) -> Bool { ["driver", "owner", "manager", "creator", "guest", "sender", "reporter", "publisher", "client", "account", "member", "user", "host", "caller", "witness", "patient", "employee", "supervisor", "reviewer", "assignee"].contains(normalize(key.split(separator: ".").last.map(String.init) ?? key)) }
    /// A field only people have.
    static func isAboutPeople(_ key: String) -> Bool {
        let last = key.split(separator: ".").last.map(String.init) ?? key; if isVague(last) || isAboutThings(last) || isAmbiguous(last) { return false }
        if let c = category(for: last) { return [.person, .email, .phone, .birthDate, .address].contains(c) && !["author", "authors", "owner", "creator", "publisher", "manager", "sender"].contains(normalize(last)) }
        return ["age", "alter", "gender", "geschlecht", "nationality", "staatsangehörigkeit", "anrede", "salutation", "job title", "jobtitle", "beruf"].contains(normalize(last))
    }

    /// How many decimals a number needs in this field to be a point on the map; nil: it never is one. "origin" is mostly a corner of a picture.
    static func decimalsOfPoint(_ key: String) -> Int? {
        let n = normalize(key.split(separator: ".").last { Int($0) == nil }.map(String.init) ?? key)
        if ["location", "loc", "coord", "coords", "latlon", "lonlat", "lnglat", "geo point", "geopoint", "geo location", "last location", "current location", "home location", "standort", "gps"].contains(n) { return 1 }
        if ["home", "pickup", "dropoff", "destination", "ort", "place", "address"].contains(n) { return 3 }
        return n == "origin" ? 4 : nil
    }

    static func isTown(_ key: String) -> Bool { let n = normalize(key.split(separator: ".").last.map(String.init) ?? key); return ["ort", "wohnort", "stadt", "city", "town", "residence", "geburtsort", "birthplace", "place of birth", "ville", "ciudad", "città"].contains(n) }
    static func isAboutThings(_ key: String) -> Bool { thingFields.contains(normalize(key.split(separator: ".").last.map(String.init) ?? key)) }
    private static let thingFields: Set<String> = ["version", "price", "preis", "einzelpreis", "unit price", "sku", "ean", "gtin", "quantity", "qty", "menge", "stock", "bestand", "unit", "einheit", "scripts", "dependencies", "dev dependencies", "license", "main", "product", "produkt", "product id", "artikel", "artikelnummer", "warengruppe", "brand", "marke", "image", "images", "ports", "command", "entrypoint", "steps", "runs on", "targets", "products", "platforms", "schedule", "cron", "port", "duration", "file", "extension", "mime type", "icons", "start url", "theme color", "short name", "bundle id", "package manager", "engines", "album", "genre", "track number", "track count", "playlist id", "playlist persistent id", "playlist items", "bit rate", "sample rate", "bpm"]

    private static let familyWords: Set<String> = ["nachname", "familienname", "geburtsname", "lastname", "last", "surname", "family", "familyname", "maiden", "lname", "apellido", "apellidos", "cognome", "achternaam", "nazwisko"]
    private static let givenWords: Set<String> = ["vorname", "rufname", "firstname", "first", "given", "givenname", "fname", "prenom", "prénom", "voornaam", "imie"]
    /// Whether a field holds only surnames (true) or only first names (false).
    static func isFamilyName(_ key: String) -> Bool? {
        guard category(for: key) == .person else { return nil }; let words = normalize(key.split(separator: ".").last.map(String.init) ?? key).split(separator: " ").map(String.init)
        return words.contains(where: familyWords.contains) ? true : words.contains(where: givenWords.contains) ? false : nil
    }
    private static func isFileName(_ s: String) -> Bool { ["html", "htm", "xhtml", "xml", "css", "js", "php", "asp", "aspx", "jsp", "png", "jpg", "jpeg", "gif", "svg", "webp", "pdf", "txt", "json"].contains((s as NSString).pathExtension) }
    /// Values that say nothing even in a sensitive field.
    static func isPlaceholder(_ v: String, for category: Category) -> Bool {
        let s = v.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.isEmpty || ["null", "nil", "none", "n/a", "na", "-", "--", "—", "?", "unknown", "unbekannt", "true", "false", "yes", "no", "ja", "nein", "0", "undefined", "tbd", "...", "…", "x", "xxx", "string", "keine", "admin", "root", "anonymous", "anonym", "noassertion"].contains(s) { return true }
        if s.hasPrefix("${") || s.hasPrefix("{{") || s.hasPrefix("<%") || s.hasPrefix("$(") || s.hasPrefix("%(") || s.hasPrefix("process.env") || s.hasPrefix("env(") { return true }
        if s.allSatisfy({ "*x•█.-_ ".contains($0) }) { return true }
        switch category {
        case .person: return s.count < 2 || !s.contains(where: \.isLetter) || s.count > 80
        // "DE" is a country.
        case .place where s.count == 2 && v.contains(where: \.isUppercase) && !v.contains(where: \.isLowercase): return true
        case .organization, .place: return s.count < 2 || s.contains("://") || !s.contains(where: \.isLetter) || s.count > 120
        case .email: return !s.contains("@")
        case .phone: return s.filter(\.isNumber).count < 3
        // In e-books and web pages an "id" is often the name of a file next to it.
        case .bank where s.filter(\.isNumber).count < 3: return s.range(of: "^[a-z]{4}(?:de|at|ch|fr|nl|be|lu|it|es|pl|gb|us)[a-z0-9]{2}(?:[a-z0-9]{3})?$", options: .regularExpression) == nil
        case .idNumber, .bank: return !s.contains(where: \.isNumber) || s.count > 80 || isFileName(s)
        case .birthDate, .date: return !s.contains(where: \.isNumber) || s.count > 40
        case .coordinates: return !s.contains(where: \.isNumber)
        case .network: return ["localhost", "127.0.0.1", "0.0.0.0", "::1", "example.com"].contains(s) || s.count > 255
        case .secret: return s.count < 3
        case .money: return !s.contains(where: \.isNumber)
        // "chapter2.xhtml" is a file next to this one.
        case .link: return !s.contains(".") || !s.contains("://") && isFileName(s.components(separatedBy: CharacterSet(charactersIn: "?#"))[0])
        default: return false
        }
    }
}
