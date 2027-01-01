import FinderRequest
import Foundation
import ImageIO
import Testing
@testable import AnonymizerCore

/// Runs a small text through the whole way: read, find, write, check.
private func anonymize(_ text: String, _ name: String, _ change: (inout Options) -> Void = { _ in }, then: (Job) -> Void = { _ in }) async throws -> (text: String, job: Job, result: Job.Result) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent(name); try Data(text.utf8).write(to: file); var o = Options(); o.usesLanguageModel = false; change(&o)
    let job = Job(urls: [file], options: o); try await job.read(); await job.find(); then(job); let r = try await job.save(); return (try String(contentsOf: r.urls[0], encoding: .utf8), job, r)
}

@Suite struct JobTests {
    @Test func jsonKeepsItsShape() async throws {
        let r = try await anonymize("{\n  \"firstName\": \"Henrike\",\n  \"lastName\": \"Obermoser\",\n  \"email\": \"h.obermoser@brandtner-solar.de\",\n  \"active\": true,  \"visits\": 12\n}\n", "a.json")
        #expect(!r.text.contains("Obermoser") && !r.text.contains("brandtner")); #expect(r.text.contains("\"active\": true,  \"visits\": 12\n}\n")); #expect(r.result.isClean)
        #expect(try JSONSerialization.jsonObject(with: Data(r.text.utf8)) is [String: Any])
    }
    @Test func onePersonGetsOneStandIn() async throws {
        let r = try await anonymize("name,email\nJonas Falk,jonas-falk@gmail.com\nAnna Weber,anna-weber@gmail.com\nJonas Falk,jonas-falk@gmail.com\n", "a.csv"), rows = r.text.split(separator: "\n")
        #expect(rows[1] == rows[3]); #expect(rows[1] != rows[2]); #expect(rows[0] == "name,email")
    }
    /// Unpacked files and previews hold private data.
    @Test func noWorkFolderStays() async throws {
        let fm = FileManager.default; var work: URL?
        do { let r = try await anonymize("Jonas Falk\n", "a.txt"); work = r.job.folder; #expect(fm.fileExists(atPath: r.job.folder.path)) }
        #expect(!fm.fileExists(atPath: work!.path))
        let temp = fm.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)"), left = temp.appendingPathComponent(WorkFolder.prefix + "1/db"), other = temp.appendingPathComponent("other"); defer { try? fm.removeItem(at: temp) }
        for u in [left, other] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
        WorkFolder.removeAll(in: temp); #expect(try fm.contentsOfDirectory(atPath: temp.path) == ["other"])
    }
    @Test func aSwitchKeepsAValue() async throws {
        let r = try await anonymize("Mieter: Jonas Falk\nMail: jonas-falk@gmail.com\n", "a.txt") { _ in } then: { j in j.set(.person, on: false) }
        #expect(r.text.contains("Jonas Falk")); #expect(!r.text.contains("jonas-falk@gmail.com"))
    }
    @Test func theSecretAfterANameIsFound() async throws { let r = try await anonymize("Unterschrift: Anna Falk geheim: Sommer!2024xK\n", "a.txt"); #expect(!r.text.contains("Falk")); #expect(!r.text.contains("Sommer!2024xK")) }
    @Test func aNameAfterAnotherNoun() async throws { let r = try await anonymize("siehe Rechnung Jörg Weidner.pdf\n", "a.txt"); #expect(!r.text.contains("Weidner") && !r.text.contains("Jörg")); #expect(r.text.hasPrefix("siehe Rechnung ")); #expect(r.text.hasSuffix(".pdf\n")) }
    @Test func namesInAddresses() async throws {
        let r = try await anonymize("file:///Users/x/Rechnung%20J%C3%B6rg%20Weidner.pdf\nhttps://firma-xy.de/a?email=anna-falk%40gmail.com&name=Anna%20Falk\n", "a.txt")
        #expect(!r.text.contains("Weidner") && !r.text.contains("J%C3%B6rg") && !r.text.contains("falk") && !r.text.contains("Falk") && !r.text.contains("firma")); #expect(r.text.hasPrefix("file:///Users/")); #expect(r.text.contains("/Rechnung%20")); #expect(r.text.contains("\nhttps://")); #expect(r.result.isClean)
    }
    @Test func hiddenGroupsInRTF() async throws {
        let r = try await anonymize(#"{\rtf1{\*\revtbl {Petra Hollmann;}}Kontakt: {\*\bkmkstart Falk}Jonas {\*\bkmkend Falk}Falk{\*\atnid PH}{\*\annotation Bitte Herrn Falk anrufen}{\object{\*\objdata 4a6f6e61732046616c6b}{\result Jonas Falk}}\par}"#, "a.rtf")
        for v in ["Hollmann", "Falk", "PH", "4a6f"] { #expect(!r.text.contains(v)) }; #expect(r.text.filter { $0 == "{" }.count == r.text.filter { $0 == "}" }.count)
    }
    @Test func ordinaryWordsAreNoNumbers() async throws { let t = "The Resources/5BEF0EBB-11CC.odttf and recordings1234 stay.\n"; let r = try await anonymize(t, "a.txt") { $0.categories = [.idNumber] }; #expect(r.text == t) }
    @Test func plainPictures() throws {
        let c = CGContext(data: nil, width: 40, height: 10, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!; c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
        for i in [c.makeImage()!, c.makeImage()!.cropping(to: CGRect(x: 0, y: 0, width: 3, height: 1))!] { let d = ImageFile.plainPNG(i), s = CGImageSourceCreateWithData(d as CFData, nil)!; #expect(CGImageSourceCreateImageAtIndex(s, 0, nil)?.width == i.width); #expect(d.count < 120); #expect(ImageFile.withoutNotes(d) == d) }
    }
    @Test func valuesAreFoundInOnePass() { let n = Needles(["Falk", "Weber", "alk"].map { Array($0.utf8) }); #expect(n.found(in: Array("Jonas Falk".utf8)) == [0, 2]); #expect(n.found(in: Array("Fal".utf8)).isEmpty) }
    @Test func aWishIsUnderstoodWithoutTheModel() async {
        let p = await Job.understand("Firmennamen behalten, Preise entfernen", usesModel: false); #expect(p.keep.contains(.organization)); #expect(p.hide.contains(.money))
        let two = await Job.understand("keep company names and hide prices", usesModel: false); #expect(two.keep == [.organization] && two.hide == [.money])
        let list = await Job.understand("Namen, Adressen und Preise entfernen", usesModel: false); #expect(list.hide == [.person, .address, .money] && list.keep.isEmpty)
        let back = await Job.understand("remove names, addresses and dates but keep emails", usesModel: false); #expect(back.hide == [.person, .address, .date] && back.keep == [.email])
        let no = await Job.understand("Don't remove the dates", usesModel: false); #expect(no.keep == [.date] && no.hide.isEmpty)
        let word = await Job.understand("Entferne „Seeadler“ und lass die Firmennamen drin", usesModel: false); #expect(word.hideWords == ["Seeadler"] && word.keep == [.organization])
        let nur = await Job.understand("Nur Namen und Adressen entfernen", usesModel: false); #expect(nur.only && nur.hide == [.person, .address])
        let q = await Job.understand("only remove the names", usesModel: false); #expect(q.only); #expect(q.hide == [.person])
    }
    @Test func alwaysAndNeverHide() async throws {
        let r = try await anonymize("Projekt Seeadler mit Jonas Falk und Anna Weber.\n", "a.txt") { $0.alwaysHide = ["Seeadler"]; $0.neverHide = ["Anna Weber"] }
        #expect(!r.text.contains("Seeadler")); #expect(r.text.contains("Anna Weber")); #expect(!r.text.contains("Jonas Falk"))
    }
    @Test func theOriginalStays() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("orig-\(UUID().uuidString).txt"), d = Data("Mieter: Jonas Falk".utf8); try d.write(to: f); var o = Options(); o.usesLanguageModel = false
        let j = Job(urls: [f], options: o); try await j.read(); await j.find(); let r = try await j.save(); #expect(try Data(contentsOf: f) == d); #expect(r.urls[0] != f); for u in r.urls + [f] { try? FileManager.default.removeItem(at: u) }
    }
    @Test func labelsAndBars() async throws {
        #expect(try await anonymize("Mieter: Jonas Falk\n", "a.txt") { $0.style = .labels }.text.contains("[Name 1]")); #expect(try await anonymize("Mieter: Jonas Falk\n", "a.txt") { $0.style = .blackout }.text.contains("█"))
    }
    @Test func previewMarksTheSource() async throws {
        let r = try await anonymize("{\"näme\": \"ä\", \"lastName\": \"Obermoser\"}", "a.json"), p = r.job.textParts(node: 0).parts
        #expect(p.count == 1); #expect(p[0].marks.map { (p[0].text as NSString).substring(with: $0.range) } == ["Obermoser"]); #expect(p[0].marks[0].replacement?.isEmpty == false)
    }
    @Test func guessedCoversDoNotGrow() {
        // Followed places once grew with every picture until they filled the film.
        let q = Quad(CGRect(x: 0.4, y: 0.4, width: 0.1, height: 0.05)), k = Quad(CGRect(x: 0.6, y: 0.4, width: 0.1, height: 0.05)), at = MediaFile.quad([(0, q), (1, k)], at: 1.5)!
        #expect(at.bounds.width < 0.2); #expect(at.bounds.midX > 0.65)
    }
    @Test func requestsAreReadOnceAndOnlyFromTheSharedFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("req-\(UUID().uuidString)"), r = Request(paths: ["/a b/ü.txt"], quick: true), link = try #require(r.leave(in: folder))
        #expect(Request.take(link, in: folder) == r); #expect(Request.take(link, in: folder) == nil); #expect(Request.take(URL(string: "easyanonymizer://request/..%2F..%2Fetc")!, in: folder) == nil); try? FileManager.default.removeItem(at: folder)
    }
}
