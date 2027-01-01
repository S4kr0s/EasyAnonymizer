import AnonymizerCore
import Foundation

/// "My settings": what the quick way does without asking, and what every review starts with.
@MainActor final class Settings: ObservableObject {
    @Published var options: Options { didSet { guard options != oldValue, let d = try? JSONEncoder().encode(options) else { return }; store.set(d, forKey: "options") } }
    /// Copies go here instead of next to the original.
    @Published var saveFolder: URL? { didSet { store.set(saveFolder?.path, forKey: "saveFolder") } }
    @Published var hasSeenIntro: Bool { didSet { store.set(hasSeenIntro, forKey: "hasSeenIntro") } }
    private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store; options = store.data(forKey: "options").flatMap { try? JSONDecoder().decode(Options.self, from: $0) } ?? Options()
        saveFolder = store.string(forKey: "saveFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }; hasSeenIntro = store.bool(forKey: "hasSeenIntro")
    }
}
