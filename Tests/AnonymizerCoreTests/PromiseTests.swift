import Foundation
import Testing

/// The promises of this app: nothing leaves the Mac, and every Mac finds the same. These tests fail when somebody breaks one.
@Suite struct PromiseTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func noCodeTalksToAServer() throws {
        let banned = ["PrivateCloudCompute", "URLSession", "NSURLConnection", "NWConnection", "import Network", "CFStreamCreatePairWithSocket", "WKWebView", "contentsOf: URL(string"]
        let files = try #require(FileManager.default.enumerator(at: Self.root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count > 20)
        for f in files { let s = try String(contentsOf: f, encoding: .utf8); for b in banned { #expect(!s.contains(b), "\(f.lastPathComponent) uses \(b)") } }
    }
    @Test func theSandboxHasNoNetwork() throws {
        for name in ["App", "Extension"] {
            let d = try Data(contentsOf: Self.root.appendingPathComponent("Support/\(name).entitlements")), p = try #require(PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any])
            #expect(p["com.apple.security.app-sandbox"] as? Bool == true)
            #expect(p.keys.filter { $0.contains("network") }.isEmpty)
        }
    }
    /// macOS loads its dictionaries only on demand: on a Mac without the German one, rare names stayed and nobody was told.
    @Test func wordsComeFromTheAppsOwnList() throws {
        for f in try FileManager.default.subpathsOfDirectory(atPath: Self.root.appendingPathComponent("Sources").path) where f.hasSuffix(".swift") {
            let s = try String(contentsOf: Self.root.appendingPathComponent("Sources/\(f)"), encoding: .utf8); for b in ["NLEmbedding", "NSSpellChecker", ".lemma"] { #expect(!s.contains(b), "\(f) uses \(b)") }
        }
        #expect(try String(contentsOf: Self.root.appendingPathComponent("build.sh"), encoding: .utf8).contains("Resources/Words.txt"))
    }
}
