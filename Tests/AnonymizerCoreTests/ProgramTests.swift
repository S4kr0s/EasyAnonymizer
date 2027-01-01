import Foundation
import Testing
@testable import AnonymizerCore

private func run(_ files: [(String, String)], _ change: (inout Options) -> Void = { _ in }) async throws -> (job: Job, result: Job.Result, text: (String) -> String) {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)"), from = files.count == 1 ? u.appendingPathComponent(files[0].0) : u.appendingPathComponent("project"), out = u.appendingPathComponent("out")
    defer { try? FileManager.default.removeItem(at: u) }
    for f in files { let p = files.count == 1 ? from : from.appendingPathComponent(f.0); try FileManager.default.createDirectory(at: p.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(f.1.utf8).write(to: p) }
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    var o = Options(); o.usesLanguageModel = false; change(&o)
    let job = Job(urls: [from], options: o); try await job.read(); await job.find(); let r = try await job.save(to: out)
    let root = r.urls[0]; var texts: [String: String] = [:]
    for d in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap({ $0 as? URL }) ?? [] { texts[String(d.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))] = try? String(contentsOf: d, encoding: .utf8) }
    let single = try? String(contentsOf: root, encoding: .utf8), all = texts; return (job, r, { single ?? all[$0] ?? "" })
}
private func found(_ s: String, _ name: String) async throws -> [String] { try await run([(name, s)]).job.findings.filter { $0.category != .date && $0.category != .money }.map { "\($0.category.rawValue): \($0.value)" }.sorted() }

/// A copy of a program should still build, and its people should still be gone.
struct ProgramTests {
    @Test func namesOfThings() async throws {
        #expect(try await found("name: Build and verify MenuBarDemo\non: push\njobs:\n  test:\n    name: macOS package tests\n    runs-on: macos-15\n", "ci.yaml") == [])
        #expect(try await found("name: MyMenuBarApp\n", "a.yaml") == [])
        #expect(try await found("{\"name\": \"left-pad-tools\", \"displayName\": \"Easy Move\", \"version\": \"1.0.0\"}", "package.json") == [])
        #expect(try await found("name;price\nBlue Chair;12\nRound Table;40\nTall Lamp;9\n", "a.csv") == [])
        #expect(try await found("let info = [\"CFBundleDisplayName\": \"Easy Move\", \"CFBundleName\": \"Mover\"]\n", "a.swift") == [])
    }
    @Test func peopleWithTheSameFields() async throws {
        #expect(try await found("name: Anna Falk\n", "a.yaml") == ["person: Anna Falk"])
        #expect(try await found("name: Ziva Quenfell\nrole: lead\n", "a.yaml") == ["person: Ziva Quenfell"])
        #expect(try await found("{\"name\": \"Stone\", \"age\": 41}", "a.json") == ["person: Stone"])
        #expect(try await found("name;email\nanna falk;a@b-c.test\nblue stone;s@b-c.test\n", "a.csv").filter { $0.hasPrefix("person") } == ["person: anna falk", "person: blue stone"])
        #expect(try await found("name;points\nFalk;3\nObermoser;4\nQuenfell;5\n", "a.csv") == ["person: Falk", "person: Obermoser", "person: Quenfell"])
        #expect(try await found("// Written by Tobias Falk\nlet mail = \"tobias@falk-it.test\"\n", "a.swift").contains("person: Tobias Falk"))
    }
    @Test func wordsOfPrograms() async throws {
        #expect(try await found("# Gatekeeper blocks it\n# ToggleButton\nkey: 1\n", "a.yaml") == [])
        #expect(try await found("Use `@Test` and `@MainActor`. `AppVersion` reads `CFBundleShortVersionString 2`.\n", "README.md") == [])
        #expect(try await found("let p = \"/Users/\\(NSUserName())/x\"\nlogin(user: NSUserName(), token: \"secret-\\(UUID().uuidString)\")\n", "a.swift") == [])
        #expect(try await found("user: anna.obermoser logged in\n", "a.log") == ["username: anna.obermoser"])
        #expect(try await found("battery:\n  account: 0 %\n  region: DE\n", "a.yaml") == [])
    }
    @Test func packagesAndVersions() async throws {
        #expect(try await found("{\"name\": \"shop\", \"packageManager\": \"pnpm@12.9.1\", \"dependencies\": {\"signal-exit\": \"^4.1.0\", \"js-tokens\": \"4.0.0\", \"@auth/core\": \"5.0.0-beta.32\"}}", "package.json") == [])
        #expect(try await found("{\"name\": \"shop\", \"packages\": {\"node_modules/ansi-regex\": {\"version\": \"6.0.1\", \"funding\": {\"url\": \"https://github.com/chalk/ansi-regex?sponsor=1\"}}}}", "package-lock.json") == [])
    }
    @Test func wordsInCodeStayWords() async throws {
        let code = "const a = Math.max(1, b.max(2)); // for Max Obermoser in Berlin\nconst z = 'Europe/Berlin', k = { apiKey: API_KEY, token: body.access_token };\nconst u = `https://${host}/x`, d = 'https://discord.com/api/v10';\n"
        let t = try await run([("a.ts", code)]).text("")
        for part in ["Math.max(1, b.max(2))", "'Europe/Berlin'", "apiKey: API_KEY", "token: body.access_token", "`https://${host}/x`", "'https://discord.com/api/v10'"] { #expect(t.contains(part), "\(part)") }
        #expect(!t.contains("Obermoser"))
        #expect(try await found("if api_key is None:\n    raise ValueError\nALICE, BOB = 1, 2\n", "a.py") == [])
        #expect(try await found("{\"session\": \"Your session has ended. Please load the page again.\"}", "en.json") == [])
        #expect(try await found("services:\n  web:\n    user: any\n    logging: { driver: json-file }\n    address: 127.0.0.1:8888\n", "a.yaml") == [])
    }
    /// From the C# files of a Unity game: 7,600 wrong finds, half of all lines with "GameObject" changed.
    @Test func wordsOfAGame() async throws {
        let code = """
        // The old handle: GameObject 21. Written by Tools/BalanceDashboard, assets live in Prefabs/Towers and Resources/Maps.
        public class IrisBlade { GameObject go; string DisplayName = "Defence Grid"; }
        // per 16 px cell (2048 px atlas), sort order 32000, Ring 1 and Ring 2, a Jib Arm SE and the Capacitor Bank
        static void Set(ref c144, float tracking = 0.14f) { var label = "Iris Blade"; var place = "Click a free pad to place"; }
        var plate = "Buildings/SM_Bld_Floor_Small_04";
        // Moritz wanted this. Call Anna Obermoser, 0151 23456789.
        """
        let f = try await found(code, "Tower.cs"); #expect(Set(f).subtracting(["person: Moritz"]) == ["person: Anna Obermoser", "phone: 0151 23456789"], "\(f)")
    }
    /// An e-book has a style sheet, a folder of letters one script: names without a title must still be found there.
    @Test func aStyleSheetMakesNoProgram() async throws {
        let letter = "I thought of poor white-haired Jenkins, and of his long struggle with adversity. He had the days of Brummell.\n"
        for other in [("book.css", "p { margin: 0 }\n"), ("run.py", "print(1)\n")] {
            let files = [other] + (1...12).map { ("letter \($0).txt", letter) }; let job = try await run(files).job
            #expect(job.findings.contains { $0.value == "Jenkins" && $0.category == .person }, "\(other.0)")
        }
    }
    /// What the preview shows is what the copy gets.
    @Test func previewAndCopyAreTheSame() async throws {
        let text = "BSNR 012345678, M.Sc. an der Albrechts-Universität zu Kiel, Kastanienallee 27b bei Anna Obermoser\n"
        for name in ["a.txt", "a.md", "a.html"] {
            let r = try await run([(name, name.hasSuffix("html") ? "<p>\(text)</p>" : text)]) { $0.alwaysHide = ["Universität zu Kiel"] }; let parts = r.job.textParts(node: 0).parts
            let shown = parts.map { p in let s = NSMutableString(string: p.text); for m in p.marks.sorted(by: { $0.range.location > $1.range.location }) where m.isOn { s.replaceCharacters(in: m.range, with: m.replacement ?? "") }; return s as String }.joined()
            #expect(r.text("").contains(shown.trimmingCharacters(in: .whitespacesAndNewlines)), "\(name): \(shown) / \(r.text(""))"); #expect(shown.contains("BSNR "))
        }
    }
    /// A name field with a lower-case word: an account for an author, a project for a package.
    @Test func lowerCaseNames() async throws {
        #expect(try await found("{\"name\":\"streamable\",\"version\":\"1.0.0\"}", "package.json") == []); #expect(try await found("services:\n  web:\n    container_name: streamable\nname: streamable\n", "compose.yml") == [])
        #expect(try await found("<html><head><meta name=\"author\" content=\"mwiesner\"></head><body>Hi</body></html>", "a.html") == ["username: mwiesner"])
    }
    @Test func wordsOutOfNamesAreNoLeftovers() async throws {
        let r = try await run([("a.eml", "From: Some Person <some@nordwind-tech.de>\nTo: Outlook Express Team <team@nordwind-tech.de>\nSubject: Hello\n\nThe Express train. Every Person counts.\n")]).result
        #expect(r.leftovers.isEmpty, "\(r.leftovers)")
        #expect(try await found("Allison, Gregory B.\n", "a.txt") == ["person: Allison, Gregory B."])
    }
    @Test func privateThingsInCodeAreStillFound() async throws {
        #expect(try await found("// Written by Anna Obermoser, call 0151 23456789, Lindenweg 4, 50667 Köln\nlet a = 0.5, path = \"M0 01 12 34 05 20\" // see nordwind-energie.de\nlet b = \"Tel. 0221 998877\"\n", "a.swift") == ["address: Lindenweg 4, 50667 Köln", "link: nordwind-energie.de", "person: Anna Obermoser", "phone: 0151 23456789", "phone: 0221 998877"])
        let t = try await run([("a.mjs", "const a = ['Ada Lovelace', 'Ada', 'ada', 'ADA'];\nequal(x.name, 'Ada Lovelace');\n")]).text("")
        #expect(t.filter { $0 == "'" }.count == 10); #expect(!t.lowercased().contains("ada")); let n = t.components(separatedBy: "'"); #expect(n[1].hasPrefix(n[3]) && n[5] == n[3].lowercased() && n[7] == n[3].uppercased())
        #expect(try await found("contact: { name: Anna Falk, mail: anna@falk-it.de }\n", "a.yaml").contains("person: Anna Falk"))
        #expect(try await found("export const A = () => <p>Anna Obermoser</p>;\n", "a.tsx") == ["person: Anna Obermoser"])
        #expect(try await found("const c = { password: 'Sommer2024!', url: 'https://intranet.nordwind-tech.de/x' };\n", "a.ts") == ["link: https://intranet.nordwind-tech.de/x", "secret: Sommer2024!"])
        #expect(try await found("DB_PASSWORD=sommer\nAPI_KEY=9fK2mQ7xLr4TzW8b\n", ".env") == ["secret: 9fK2mQ7xLr4TzW8b", "secret: sommer"])
        #expect(try await found("def f():\n    \"\"\"\n    Written by Ziva Quenfell, call Anna Obermoser\n    \"\"\"\n    phone = 4915112345678\n", "a.py").count >= 3)
    }
    @Test func licences() async throws {
        let mit = "MIT License\n\nCopyright (c) 2006-2013 Andy Obermoser. All Rights Reserved.\nCopyright 2013 Quenfell Systems GmbH\n\nAll rights reserved. Mozilla Public License, Source Code Form of the GNU General Public License.\n"
        let f = try await found(mit, "LICENSE"); #expect(!f.contains { $0.hasPrefix("phone") || $0.contains("icense") || $0.contains("2013") || $0.contains("ights") }); #expect(f.contains("organization: Quenfell Systems GmbH")); #expect(f.contains { $0.contains("Andy Obermoser") })
    }
    @Test func packagesAreStillFound() async throws {
        let p = try await run([("Package.swift", "let package = Package(name: \"FalkKit\", dependencies: [.package(url: \"https://github.com/sparkle-project/Sparkle\", from: \"2.6.0\"), .package(url: \"https://github.com/tobiasfalk/Tools\", from: \"1.0.0\")], targets: [.target(name: \"FalkKit\")])\n"),
                               ("Sources/FalkKit/FalkKit.swift", "// Created by Tobias Falk on 1/2/25.\npublic struct FalkKit { public init() {} }\n")])
        let t = p.text("Package.swift"); #expect(t.contains("github.com/sparkle-project/Sparkle")); #expect(!t.lowercased().contains("falk"))
        // The folder, the target and the type still have the same name.
        let name = String(t.components(separatedBy: "Package(name: \"")[1].prefix { $0 != "\"" }), file = p.text("Sources/\(name)/\(name).swift"); #expect(file.contains("struct \(name) ")); #expect(p.result.isClean)
    }
}

/// From the second review.
struct ReviewTests {
    private func rows(_ csv: String) async throws -> [[String]] { try await run([("a.csv", csv)]).text("").split(separator: "\n").map { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) } }
    @Test func everyAccountStaysItsOwn() async throws {
        let names = ["Anna", "Bernd", "Clara", "David", "Elena", "Franz", "Greta", "Hannes"]
        let t = try await rows("first_name,last_name,username,email\n" + names.enumerated().map { "\($1),Obermoser,obermoser\($0),\($1.lowercased().prefix(1)).obermoser@nordwind-tech.de" }.joined(separator: "\n") + "\nAnna,Quenfell,annaq,anna.q@nordwind-tech.de\nAnna,Rabenau,annar,anna.r@nordwind-tech.de\n")
        #expect(Set(t.dropFirst().map { $0[2] }).count == 10); #expect(Set(t.dropFirst().map { $0[3] }).count == 10)
        let l = try await rows("name\n" + "ABCXYZ".map { "\($0). Lindemann\n" }.joined()); #expect(Set(l.dropFirst()).count == 6)
    }
    @Test func smallNamesAreNames() async throws {
        #expect(!(try await run([("a.txt", "Contact: Phil Obermoser\n")]).text("").contains("Phil")))
        let a = try await rows("name\na. Obermoser\n")[1][0]; #expect(!a.contains("Obermoser") && a.range(of: "^[a-z]\\. \\w+$", options: .regularExpression) != nil)
        #expect(try await run([("a.txt", "Herr Jaap van der Obermoser kommt.\n")]).text("").contains("van der"))
    }
    /// Without Apple's name recognition these stayed: it differs from Mac to Mac.
    @Test func commonFirstNamesAreKnown() async throws {
        for n in ["Markus", "Phil", "Chris", "Ashley", "Uschi", "Ruby", "Mark"] { #expect(Names.find(in: "We met \(n) Obermoser at noon.", role: .prose).contains { $0.range == NSRange(location: 7, length: n.count + 10) && $0.category == .person }, "\(n)") }
        #expect(!(try await run([("a.txt", "Contact: Mark Obermoser\n")]).text("").contains("Obermoser")))
        #expect(try await run([("a.csv", "product,price\nRose Quarz,4.90\nPenny Markt,2.00\n")]).job.findings.allSatisfy { $0.category == .money && !$0.isOn })
        for s in ["The level Ruby Depths is next to Amber Hollow.", "Bill To and Bill Number", "Mark Done", "Ships from Sierra Leone", "Will Kubernetes work?"] { #expect(Names.find(in: s, role: .prose).isEmpty, "\(s)") }
    }
    /// The words in the app's own list are the ones the rules were made with.
    @Test func everydayWordsAreNoNames() {
        for w in ["house", "table", "invoice", "schnell", "wählbarer", "wählbar".decomposedStringWithCanonicalMapping, "zebra", "über"] { #expect(Words.contains(w), "\(w)") }
        for w in ["obermoser", "quenfell", "falke", "adler", "", "hous", "housee", "+", "\n"] { #expect(!Words.contains(w), "\(w)") }
        #expect(Words.isEnglish("invoice") && !Words.isEnglish("schnell") && !Words.isEnglish("quenfell"))
    }
    @Test func aRowBelongsTogether() async throws {
        let t = try await rows("first_name,dept,role,team,office,last_name,email\nAnna,Eng,Dev,Core,A1,Obermoser,a.obermoser@nordwind-tech.de\nBernd,Eng,Dev,Core,A2,Quenfell,b.quenfell@nordwind-tech.de\n")
        for r in t.dropFirst() { #expect(r[6].hasPrefix("\(r[0].lowercased().prefix(1)).\(r[5].lowercased())@")) }
        let gap = try await rows("first_name,last_name,email\nAnna,,x1@nordwind-tech.de\n,Obermoser,a.obermoser@nordwind-tech.de\n"); #expect(!gap[2][2].hasPrefix(gap[1][0].lowercased().prefix(1) + "."))
    }
    @Test func keptLinksAreNoLeftovers() async throws { #expect(try await run([("a.txt", "Person: Anna Obermoser\nLink: https://intranet.nordwind-tech.de/Oberm%6fser\n")]) { $0.instruction = "keep links" }.result.isClean) }
    @Test func aPictureNobodyCouldRead() async throws {
        let r = try await run([("a.html", "<p>Anna Obermoser</p><img src=\"data:image/png;base64,\(Data(repeating: 7, count: 300).base64EncodedString())\">")]); #expect(r.job.coverage != .full); #expect(!r.job.notes.isEmpty)
    }
}
