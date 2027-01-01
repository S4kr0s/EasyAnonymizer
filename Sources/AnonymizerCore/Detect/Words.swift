import Foundation

/// German and English everyday words. The app brings its own list: macOS loads its dictionaries only when something asks for them, and without them every rare name
/// stayed and every noun could be one. Made by `scripts/make-words.sh`.
enum Words {
    /// One word a line, sorted by its bytes; "+" after an English one.
    private static let list: Data = {
        guard let url = Resource.url("Words.txt"), let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 100_000 else { fatalError("Words.txt is missing: without it names would stay unnoticed.") }; return d
    }()
    static func contains(_ word: String) -> Bool { find(word) != nil }
    static func isEnglish(_ word: String) -> Bool { find(word) == true }

    /// nil if the word isn't there, else whether it is English.
    private static func find(_ word: String) -> Bool? {
        let w = Array(word.precomposedStringWithCanonicalMapping.utf8); guard !w.isEmpty else { return nil }
        return list.withUnsafeBytes { (p: UnsafeRawBufferPointer) -> Bool? in
            var low = 0, high = p.count
            while low < high {
                // The line around the middle.
                var a = (low + high) / 2; while a > low, p[a - 1] != 10 { a -= 1 }
                var b = a; while b < p.count, p[b] != 10 { b += 1 }
                let isEnglish = b > a && p[b - 1] == 43, end = isEnglish ? b - 1 : b; var i = 0; while i < w.count, a + i < end, w[i] == p[a + i] { i += 1 }
                if i == w.count, a + i == end { return isEnglish }
                if a + i == end || i < w.count && p[a + i] < w[i] { low = b + 1 } else { high = a }
            }
            return nil
        }
    }
}

enum Resource {
    /// In the app, next to the command line tool, or in the project folder somewhere above it (`.build/…`).
    static func url(_ name: String) -> URL? {
        var places = [Bundle.main.resourceURL?.appendingPathComponent(name)], up = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<8 { places += [up?.appendingPathComponent(name), up?.appendingPathComponent("Resources/\(name)")]; up = up?.deletingLastPathComponent() }
        #if DEBUG
        places.append(URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../Resources/\(name)").standardizedFileURL)   // tests run from Xcode's folder
        #endif
        return places.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
