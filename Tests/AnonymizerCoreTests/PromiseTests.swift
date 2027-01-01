import Foundation
import Testing

/// The promise of this app: nothing leaves the Mac. These tests fail when somebody adds a way out.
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
}
