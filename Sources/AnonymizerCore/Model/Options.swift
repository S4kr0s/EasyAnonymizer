import Foundation

/// What replaces a detail in text.
public enum Style: String, Codable, CaseIterable, Sendable {
    /// Made-up values with the same shape, so files, tables and code keep working.
    case standIns
    /// "[Name 1]"
    case labels
    /// "█████"
    case blackout
}

/// The user's settings. Stored as "my settings" and used for the quick way.
public struct Options: Codable, Sendable, Equatable {
    public var categories: Set<Category> = Category.standard
    public var style: Style = .standIns
    public var faceCover: FaceCover = .eyes
    /// Plain-language wish, for example "keep company names".
    public var instruction = ""
    public var alwaysHide: [String] = []
    public var neverHide: [String] = []
    public var usesLanguageModel = true
    public var renamesFiles = true
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self); let d = Options()
        // Unknown categories from a newer version are ignored.
        categories = (try? c.decode([String].self, forKey: .categories)).map { Set($0.compactMap(Category.init(rawValue:))) } ?? d.categories
        style = (try? c.decode(Style.self, forKey: .style)) ?? d.style
        faceCover = (try? c.decode(FaceCover.self, forKey: .faceCover)) ?? d.faceCover
        instruction = (try? c.decode(String.self, forKey: .instruction)) ?? ""
        alwaysHide = (try? c.decode([String].self, forKey: .alwaysHide)) ?? []
        neverHide = (try? c.decode([String].self, forKey: .neverHide)) ?? []
        usesLanguageModel = (try? c.decode(Bool.self, forKey: .usesLanguageModel)) ?? true
        renamesFiles = (try? c.decode(Bool.self, forKey: .renamesFiles)) ?? true
    }
}
