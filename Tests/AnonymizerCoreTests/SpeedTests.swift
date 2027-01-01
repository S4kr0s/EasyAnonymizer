import Foundation
import Testing
@testable import AnonymizerCore

/// Padding, data blocks and endless lines from real files once kept a pattern busy for minutes.
@Suite struct SpeedTests {
    static let hard: [(String, String)] = {
        let fits = (0..<250).map { "KEY\($0)".padding(toLength: 10, withPad: " ", startingAt: 0) + "=" + String(repeating: " ", count: 20) + "\($0)" + String(repeating: " ", count: 22) + "/ comment" + String(repeating: " ", count: 18) }.joined()
        return [("spaces", String(repeating: " ", count: 20_000)), ("zeros", String(repeating: "0", count: 20_000)), ("letters", String(repeating: "a", count: 20_000)), ("dots", String(repeating: "a.", count: 10_000)), ("numbers", String(repeating: "12 ", count: 7_000)), ("digits", String(repeating: "1234567890", count: 2_000)), ("names", String(repeating: "Anna Falk ", count: 2_000)), ("words", String(repeating: "Ab ", count: 7_000)), ("base64", String(repeating: "aGVsbG8gd29ybGQK", count: 1_300)), ("dashes", String(repeating: "a-1-", count: 5_000)), ("table", String(repeating: "x      ", count: 3_000)), ("fits", fits), ("slashes", String(repeating: "/a/b.c", count: 3_300)), ("colons", String(repeating: "a: b  ", count: 3_300))]
    }()
    @Test(arguments: hard.indices) func nothingChokes(_ i: Int) {
        let (name, text) = Self.hard[i]
        for (step, work) in [("patterns", { Patterns.find(in: $0, role: .prose) }), ("names", { Names.find(in: $0, role: .prose) }), ("labels", { Detector.labelled($0) }), ("system", { Names.detected(in: $0) }), ("code", { Names.inCode($0) })] as [(String, (String) -> [Span])] {
            let t = Self.worked(); _ = Detector.inPieces(text, work); let s = Self.worked() - t; #expect(s < (step == "system" ? 8 : 3), "\(step) needs \(s) s for \(name)")
        }
    }
    /// The time this thread really worked, so other programs don't count.
    private static func worked() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }
    @Test func aLongKeyIsHiddenToItsEnd() {
        let key = "eyJhbGciOiJSUzI1NiJ9." + String(repeating: "aZ3bY9cX", count: 300) + ".sig-NaTuRe", text = "{\"token\": \"\(key)\", \"a\": 1}", found = Detector.inPieces(text) { Patterns.find(in: $0, role: .code) }.filter { $0.category == .secret }.map { (text as NSString).substring(with: $0.range) }
        #expect(found.contains(key))
    }
    @Test func piecesKeepTheirPlaces() {
        let text = String(repeating: "0", count: 400) + " Mieter: Jonas Falk " + String(repeating: " ", count: 60) + "jonas-falk@gmail.com", found = Detector.inPieces(text) { Patterns.find(in: $0, role: .prose) + Detector.labelled($0) }.map { (text as NSString).substring(with: $0.range) }
        #expect(found.contains("Jonas Falk")); #expect(found.contains("jonas-falk@gmail.com"))
    }
}
