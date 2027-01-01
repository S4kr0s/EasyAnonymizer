import Foundation

/// English and German text side by side. The app's UI language decides which one shows.
public func L(_ en: String, _ de: String) -> String { AppLanguage.isGerman ? de : en }

public enum AppLanguage {
    public static let isGerman = (Bundle.main.preferredLocalizations.first ?? "en").lowercased().hasPrefix("de")
}

/// Everything the app knows how to look for. The order is the order in the list on screen.
public enum Category: String, CaseIterable, Codable, Sendable, Comparable {
    case person, face, email, phone, address, birthDate, username
    case organization, place, plate, voice
    case idNumber, bank, secret, network, link, device, coordinates, code
    case metadata, custom
    case date, money

    public static func < (a: Category, b: Category) -> Bool { a.order < b.order }
    var order: Int { Self.orderTable[self]! }
    private static let orderTable = Dictionary(uniqueKeysWithValues: allCases.enumerated().map { ($1, $0) })

    public var title: String {
        switch self {
        case .person: L("Names", "Namen")
        case .face: L("Faces", "Gesichter")
        case .email: L("Email addresses", "E-Mail-Adressen")
        case .phone: L("Phone numbers", "Telefonnummern")
        case .address: L("Addresses", "Adressen")
        case .birthDate: L("Dates of birth", "Geburtsdaten")
        case .username: L("User names", "Benutzernamen")
        case .organization: L("Companies and organizations", "Firmen und Organisationen")
        case .place: L("Places", "Orte")
        case .plate: L("License plates", "Kennzeichen")
        case .voice: L("Voices", "Stimmen")
        case .idNumber: L("ID and customer numbers", "Ausweis- und Kundennummern")
        case .bank: L("Bank and card details", "Bank- und Kartendaten")
        case .secret: L("Passwords and keys", "Passwörter und Schlüssel")
        case .network: L("Network addresses", "Netzwerkadressen")
        case .link: L("Links", "Links")
        case .device: L("Device and record IDs", "Geräte- und Datensatz-IDs")
        case .coordinates: L("Coordinates", "Koordinaten")
        case .code: L("QR and bar codes", "QR- und Barcodes")
        case .metadata: L("Hidden file details", "Versteckte Dateidetails")
        case .custom: L("Your own", "Eigene Angaben")
        case .date: L("Other dates", "Weitere Datumsangaben")
        case .money: L("Amounts of money", "Geldbeträge")
        }
    }

    /// Short word for labels in the file itself, such as "[Name 1]".
    public var label: String {
        switch self {
        case .person: L("Name", "Name")
        case .face: L("Face", "Gesicht")
        case .email: L("Email", "E-Mail")
        case .phone: L("Phone", "Telefon")
        case .address: L("Address", "Adresse")
        case .birthDate: L("Birth date", "Geburtsdatum")
        case .username: L("User", "Benutzer")
        case .organization: L("Company", "Firma")
        case .place: L("Place", "Ort")
        case .plate: L("Plate", "Kennzeichen")
        case .voice: L("Voice", "Stimme")
        case .idNumber: L("Number", "Nummer")
        case .bank: L("Account", "Konto")
        case .secret: L("Secret", "Geheim")
        case .network: L("Network", "Netzwerk")
        case .link: L("Link", "Link")
        case .device: L("ID", "ID")
        case .coordinates: L("Location", "Standort")
        case .code: L("Code", "Code")
        case .metadata: L("Detail", "Detail")
        case .custom: L("Hidden", "Entfernt")
        case .date: L("Date", "Datum")
        case .money: L("Amount", "Betrag")
        }
    }

    public var symbol: String {
        switch self {
        case .person: "person"
        case .face: "face.dashed"
        case .email: "envelope"
        case .phone: "phone"
        case .address: "house"
        case .birthDate: "birthday.cake"
        case .username: "at"
        case .organization: "building.2"
        case .place: "mappin.and.ellipse"
        case .plate: "car"
        case .voice: "waveform"
        case .idNumber: "number"
        case .bank: "creditcard"
        case .secret: "key"
        case .network: "network"
        case .link: "link"
        case .device: "barcode"
        case .coordinates: "location"
        case .code: "qrcode"
        case .metadata: "info.circle"
        case .custom: "text.magnifyingglass"
        case .date: "calendar"
        case .money: "eurosign.circle"
        }
    }

    /// Dates and amounts rarely identify anyone once the names are gone, and data stays more useful with them.
    /// Muting a film is a big change, so it is offered but not done unasked.
    public static let standard: Set<Category> = Set(allCases).subtracting([.date, .money, .voice])
}
