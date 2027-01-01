import CoreText
import AVFoundation
import Foundation
import ImageIO
import PDFKit
import SQLite3
import Testing
@testable import AnonymizerCore

/// Everything here slipped through once.
@discardableResult private func anonymize(_ data: Data, _ name: String, _ change: (inout Options) -> Void = { _ in }) async throws -> (data: Data, name: String, job: Job, result: Job.Result) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent(name); try data.write(to: file); var o = Options(); o.usesLanguageModel = false; change(&o)
    let job = Job(urls: [file], options: o); try await job.read(); await job.find(); let r = try await job.save(); return (try Data(contentsOf: r.urls[0]), r.urls[0].lastPathComponent, job, r)
}
private func text(_ s: String, _ name: String) async throws -> String { String(decoding: try await anonymize(Data(s.utf8), name).data, as: UTF8.self) }
private func values(_ s: String, _ name: String, _ c: AnonymizerCore.Category) async throws -> [String] { try await anonymize(Data(s.utf8), name).job.findings.filter { $0.category == c }.map(\.value) }

@Suite struct TextsFoundBefore {
    @Test func passwords() async throws {
        #expect(try await !text("password: >-\n  secretCloudberry4925\n  nightQuartz1234\n", "a.yml").contains("Quartz"))
        #expect(try await !text("password: 'cloud''berry783432'\n", "a.yaml").contains("berry"))
        let cookies = try await text("Cookie: sessionid=demo88127311; csrftoken=synthetic44213\n", "a.log"); #expect(!cookies.contains("demo8812") && !cookies.contains("synthetic")); #expect(cookies.hasPrefix("Cookie: sessionid="))
        let login = try await text("DATABASE_URL=postgresql://ziva:synthetic123@db.example.test:5432/report\n", "a.env"); #expect(!login.contains("ziva") && !login.contains("synthetic123")); #expect(login.hasPrefix("DATABASE_URL=postgresql://") && login.hasSuffix(":5432/report\n"))
    }
    @Test func remarksAndQuotes() async throws {
        let t = try await text("port = \"8080\" # ziva@quenfell.test\n", "a.toml"); #expect(t.hasPrefix("port = \"8080\" # ") && !t.contains("quenfell"))
        let q = try await text("email = 'ziva@quenfell.test'\n", "a.py"); #expect(q.hasPrefix("email = '") && q.hasSuffix("'\n") && !q.contains("quenfell"))
        #expect(try await !text("ziva [at] quenfell.test\n", "a.txt").contains("quenfell"))
        let a = try await text("email: &home ziva@quenfell.test\nbackup: *home\n", "a.yaml"); #expect(a.contains("&home ") && a.hasSuffix("backup: *home\n") && !a.contains("quenfell"))
    }
    @Test func numbersNextToEachOther() async throws {
        let t = try await text("{\"employee_id\":1234567,\"count\":12345678}", "a.json"); #expect(!t.contains("1234567,")); #expect(t.contains("\"count\":12345678}"))
        #expect(try await text("{\"pin\":1001}", "a.json") != "{\"pin\":1001}")
        #expect(try await values("Rechnung Nr. ZE-39812\nAuftrag Nr: 2024/118\n", "a.txt", .idNumber) == ["ZE-39812", "2024/118"])
    }
    /// A place on the map in a field that doesn't say "coordinates", and the key of a session in a log.
    @Test func placesSessionsAndOrders() async throws {
        #expect(try await !text("{\"location\": [45.5152, -122.6784], \"home\": {\"loc\": [48.137154, 11.576124]}}", "a.json").contains(where: { "56789".contains($0) }))
        #expect(try await text("{\"position\": [0.5152, 0.6784, 1.25], \"location\": 12}", "a.json") == "{\"position\": [0.5152, 0.6784, 1.25], \"location\": 12}")
        let log = try await text("08:14 login session=8f14e45fceea167a5a36dedd4bea2543 token=c9f0f895fb98ab9159f5 ok\n", "a.log"); #expect(!log.contains("8f14e4") && !log.contains("c9f0f8")); #expect(log.hasPrefix("08:14 login session=") && log.hasSuffix(" ok\n"))
        let orders = try await text("{\"order\": \"ORD-2026-004417\", \"invoice\": \"RE20260017\", \"case\": \"Ab-1\"}", "a.json"); #expect(!orders.contains("004417") && !orders.contains("0260017") && orders.contains("Ab-1"))
    }
    @Test func pointsOnTheMapInEveryOrder() async throws {
        for (t, n) in [("{\"a\": {\"location\": [48.5, -122.6784]}, \"b\": {\"location\": [48.14, 11.58]}, \"c\": {\"location\": \"48.137, 11.576\"}}", "a.json"), ("location: [-122.6784, 45.5152]\nhome: [48.137, 11.576]\n", "a.yaml"), ("location\n\"48.137, 11.576\"\n\"-122.6784, 45.5152\"\n", "a.csv"), ("08:14 seen lat=45.5152 lon=-122.6784 location=48.137,11.576 POINT(11.58 48.14)\n", "a.log")] {
            let new = try await text(t, n); for v in ["48.", "122.", "11.5", "45."] { #expect(!new.contains(v), "\(n): \(new)") }
        }
        let picture = "{\"sprite\": {\"origin\": [12.345, 67.89]}, \"values\": \"48.137, 11.576\"}"; #expect(try await text(picture, "a.json") == picture)
    }
    @Test func keysInLogs() async throws {
        let log = try await text("login session = 8f14e45fceea167a5a36dedd4bea2545 ok\nlogin session: 8f14e45fceea167a5a36dedd4bea2546 ok\nlogin token=aB3cD4eF5gH6iJ7kL8mN+pQ9rS0tU1vW2== ok\nlogin token=aB3+cD4/eF5gH6iJ7kL8mN== ok\n", "a.log")
        for v in ["8f14", "aB3", "pQ9", "cD4", "eF5"] { #expect(!log.contains(v), "\(log)") }; #expect(log.filter { $0 == "=" }.count == 7 && log.components(separatedBy: " ok\n").count == 5)
        let settings = "auth=scram-sha-256-plus auth=oauth2-bearer-v1 session=org.apache.catalina.session.StandardSession1 token=usr/lib/python3.11/site-packages\n"; #expect(try await text(settings, "a.log") == settings)
        // The year in a password is no year of somebody else.
        let t = try await text("2026-11-14 08:14 start\npassword = My-Super-Secret-Pass-2026!\n", "a.log"); #expect(t.hasPrefix("2026-11-14 08:14 start") && !t.contains("Secret") && !t.contains("X-"))
    }
    @Test func numbersOfAccountsAndOrders() async throws {
        let t = try await text("{\"account\": \"ACC-2026-004417\", \"accounts\": [{\"account\": \"10482999\"}], \"order\": \"ord-2026-004417\", \"invoice\": \"INV-2026-AB123\", \"booking\": \"LH-8K4M2P\"}", "a.json")
        for v in ["004417", "10482999", "AB123", "8K4M2P"] { #expect(!t.contains(v), "\(t)") }; #expect(t.contains("\"ACC-") && t.contains("\"ord-") && t.contains("\"INV-") && t.contains("\"LH-"))
        let known = "name,client,kind,parent,policy\nSHA-256,HTTP/1.1,TLS1.3,1.2.3,ISO-27001\nES2022,v2.1.0,H264,0.0.1,RFC-1918\n"; #expect(try await text(known, "a.csv") == known)
        #expect(try await text("{\"order\": \"DESC\", \"case\": \"CVE-2026-12345\", \"policy\": \"2012-10-17\"}", "a.json").contains("DESC\", \"case\": \"CVE-2026-12345\", \"policy\": \"2012-10-17"))
    }
    @Test func chats() async throws {
        let t = try await text("13.03.26, 10:15 - Jaro Felsacker: Ja\n[13.03.26, 10:15:22] Mama: Kommst du?\n", "a.txt"); #expect(!t.contains("Felsacker") && !t.contains("Jaro")); #expect(t.contains(": Kommst du?"))
    }
    @Test func commentsAndDeletedTextInRTF() async throws {
        let t = try await text(#"{\rtf1\ansi{\*\revtbl {Unknown;}{Ziva Quenfell;}}Report {\b\revised\revauth1 new} text{\deleted\revauthdel1\revdttmdel5  Patient was ill}.{\*\atrfstart 1}{\*\atnid ZQ}{\*\atnauthor Ziva Quenfell}\chatn {\*\annotation{\*\atnref 1}{\*\atndate 77}\pard Fee was 732 euros}\deleted  gone\deleted0  stays\par}"#, "a.rtf")
        for v in ["Quenfell", "Patient", "732", "ZQ", "gone", "revauth", "annotation", "atn"] { #expect(!t.contains(v), "\(v)") }; #expect(t.contains("Report {\\b{}{}new} text{")); #expect(t.contains("stays\\par}")); #expect(t.filter { $0 == "{" }.count == t.filter { $0 == "}" }.count)
    }
    @Test func addressBlocks() async throws {
        let letter = "Matthias Brenner, Hafenstraße 88, 28217 Bremen\nFrau\nDr. Clara Lindemann\nBirkenweg 14a\n79104 Freiburg im Breisgau\n", found = try await values(letter, "a.txt", .address)
        #expect(!found.contains { $0.contains("Frau") || $0.contains("Dr.") || $0.contains("Clara") }); #expect(found.contains { $0.hasPrefix("Birkenweg 14a") })
        let t = try await text(letter, "a.txt"); #expect(t.contains("\nFrau\nDr. ")); for v in ["Lindemann", "Birkenweg", "Freiburg", "Hafen", "Bremen", "28217"] { #expect(!t.contains(v)) }
        let bill = try await values("Rechnung Nr. ZE-39812\nFrau Zita Vogelstein\nAm Finkenbogen 27\n81234 Musterheim\nHRB 44109\nUSt-IdNr.: DE123456789\n", "a.txt", .address); #expect(!bill.contains { $0.contains("Zita") || $0.contains("39812") || $0.contains("USt") })
        let us = try await text("Call Lake Park, CA 90210 today.\n", "a.txt"); #expect(us.hasPrefix("Call ") && !us.contains("Lake") && !us.contains("90210") && !us.contains("Street")); #expect(us.contains(", CA "))
    }
    @Test func webAddressesWithoutAnything() async throws {
        #expect(try await values("Mehr auf nordwind-energie.de oder stream.quenfell.dev/live. Bestellt bei amazon.de, geschrieben in node.js und asp.net, siehe messages.de.json und z.B. Seite 3.de\n", "a.txt", .link) == ["nordwind-energie.de", "stream.quenfell.dev/live"])
        #expect(try await text("Anna's mail: 1234567+quenf3ll@users.noreply.github.com. The repo is `quenf3ll/Tools`.\n", "a.md").contains("quenf3ll") == false)
        #expect(try await text("Open `live/henrike` or `henrike` in docs/apollo.\n", "a.md").contains("henrike") == false)
    }
    /// Everyday documents of 1 January: a chat, a bank statement, a CV, a doctor's letter, a lease and a support ticket.
    @Test func peopleWithRareNames() async throws {
        let chat = "[12.03.26, 18:22:04] Mara Wiesner: kommst du Samstag zum Geburtstag von Jonte?\n[12.03.26, 18:26:10] Mara Wiesner: Bei uns, Kastanienallee 27b, bei Wiesner/Okafor klingeln\n[12.03.26, 18:30:02] Mara Wiesner: Danke Tunde! PayPal geht an mara-w@gmail.com\n"
        #expect(Set(try await values(chat, "chat.txt", .person)).isSuperset(of: ["Mara Wiesner", "Jonte", "Okafor", "Tunde"])); #expect(try await values(chat, "chat.txt", .organization) == [])
        #expect(try await values("Patient: Okafor, Tunde, geb. 11.09.1989\n", "a.txt", .person) == ["Okafor, Tunde"])
        #expect(Set(try await values("hiermit kündige ich, Mara Wiesner (geb. Lindqvist), zum 30.06.2026.\n", "a.txt", .person)) == ["Mara Wiesner", "Lindqvist"]); #expect(try await values("Mara Wiesner (geb. Lindqvist), zum 30.06.2026.\n", "a.txt", .birthDate) == [])
        #expect(try await values("{\"ticket\":{\"requester\":{\"name\":\"Siobhan O'Dwyer\"}}}", "a.json", .person) == ["Siobhan O'Dwyer"])
        #expect(try await values("Zweck\nAbschlag Strom Kd-Nr 88213377 Wiesner\n", "a.csv", .person) == ["Wiesner"])
        #expect(try await values("M.Sc. Informatik, Christian-Albrechts-Universität zu Kiel\nPython, SQL, Excel, Jira, SAP. Englisch C1, Dänisch B2\n", "a.md", .person) == [])
    }
    @Test func peopleBesideEachOther() async throws {
        let school = "Leandro Petrovic fehlte. Seine Mitschüler Emre und Finja haben geholfen. Gutachter Dipl.-Ing. Falko Renner kommt, Hr. Szymanski und Fam. Özdemir auch.\n"
        #expect(Set(try await values(school, "a.txt", .person)) == ["Leandro Petrovic", "Emre", "Finja", "Falko Renner", "Szymanski", "Özdemir"])
        let log = "2026-12-30T08:12:46Z ERROR could not deliver to Anneke Lund <anneke.lund@nordlys.test>: failed login for user 'alund' (attempt 3)\n"
        #expect(try await values(log, "server.log", .person) == ["Anneke Lund"]); #expect(try await values(log, "server.log", .username) == ["alund"])
        #expect(try await values("**Consultant:** Mr R. Blackwood, payable to Hollis Property Group, BP 150/90\n", "a.md", .person) == ["R. Blackwood"])
        #expect(try await values("He lives at 22 Marlowe Close, Lewisham SE13 7QX and works.\n", "a.txt", .address) == ["22 Marlowe Close, Lewisham SE13 7QX"])
        #expect(try await values("Eigentümerversammlung WEG Lerchenweg 12-16\n", "a.txt", .address) == ["Lerchenweg 12-16"])
        #expect(Set(try await values("Türcode ist 4711#. creds: deploy / hunter2-Sommer!\n", "a.txt", .secret)) == ["4711#", "hunter2-Sommer!"])
    }
    @Test func peopleInLists() async throws {
        #expect(Set(try await values("Nr;Mitglied;Beitrag;Bemerkung\n1;Aschoff, Hannelore;60;Ehrenmitglied\n2;Bui Thi Hanh;60;\n3;Çelik, Berkan;30;Jugend, Vater: Orhan\n4;de Vries, J.;60;zahlt bar\n", "a.csv", .person)) == ["Aschoff, Hannelore", "Bui Thi Hanh", "Çelik, Berkan", "Orhan", "de Vries, J."])
        let police = "Reporting Officer: Ofc. T. Delacroix\nVictim: Marisol Quintanilla (F, 34), DL# WDL7K2M91QB3\nNarrative: Victim stated that it was dark.\n"
        #expect(Set(try await values(police, "a.txt", .person)) == ["T. Delacroix", "Marisol Quintanilla"]); #expect(try await values(police, "a.txt", .idNumber) == ["WDL7K2M91QB3"])
        #expect(try await values("Unterschrift: Dr. Anna Falk geheim: nichts\n", "a.txt", .person) == ["Anna Falk"])
        #expect(try await values("Export für Brückner. Fragen an export@brueckner-maschinen.de\n", "a.txt", .organization) == ["Brückner"])
        #expect(try await values("# TODO(eckart): also send to the board\n", "a.py", .username) == ["eckart"])
    }
    @Test func calendarsStayValid() async throws {
        let t = try await text("BEGIN:VCALENDAR\nBEGIN:VEVENT\nORGANIZER;CN=Henrik Maas:mailto:henrik-maas@icloud.com\nEND:VEVENT\nEND:VCALENDAR\n", "a.ics")
        #expect(t.contains(":mailto:") && !t.contains("Maas") && !t.contains("henrik"), "\(t)")
    }
    /// Mails used to come back as Base64, unreadable in a text editor.
    @Test func mailsStayReadable() async throws {
        let mail = "From: Quirin Aschenbrenner <q@isarbau.de>\nSubject: Bad\nContent-Type: text/plain; charset=utf-8\n\nServus Dagny,\nder Schlüssel liegt beim Nachbarn Yusuf.\n"
        let out = try await text(mail, "a.eml")
        #expect(out.contains("der Schlüssel liegt beim Nachbarn ") && !out.contains("Yusuf") && !out.contains("Dagny"), "\(out)")
    }
    @Test func numbersWithShortLabels() async throws {
        #expect(Set(try await values("BSNR 012345678, LANR 987654321, Vers.-Nr. A123456780\nMitgliedschaft Nr. 7741-22\nVIN 4S4BSANC5K3261234. SSN (last four): 6621. Card ending in 4471, year ending in 2024\n", "a.txt", .idNumber)) == ["012345678", "987654321", "A123456780", "7741-22", "4S4BSANC5K3261234", "6621", "4471"])
        #expect(try await values("routing 053000196, account 000123456789.\n", "a.txt", .bank) == ["053000196"])
        #expect(try await values("Der WLAN Code ist Regenbogen77! falls du ihn brauchst\n", "a.txt", .secret) == ["Regenbogen77!"])
        #expect(try await values("My login sodwyer stopped working. My account settings are gone.\n", "a.txt", .username) == ["sodwyer"])
    }
    /// The column of customer numbers is often just called "Customer".
    @Test func numbersUnderAWordForPeople() async throws {
        let list = "Customer,Name,Total\nC-10482,Clara Whitfield,412.50\nC-10483,Jonah Reyes,88.00\n"
        #expect(try await values(list, "a.csv", .person) == ["Clara Whitfield", "Jonah Reyes"]); #expect(try await values(list, "a.csv", .idNumber) == ["C-10482", "C-10483"])
    }
    /// Apple's recognizer took "Cell one" for a company, and "Cell" went everywhere.
    @Test func wordsOfTables() async throws {
        #expect(try await text("Column one\nCell one\nCell two\nCell three\nZelle vier\nFolie fünf\n", "a.txt") == "Column one\nCell one\nCell two\nCell three\nZelle vier\nFolie fünf\n")
    }
    /// One company got two replacement names, because "Between" counted as part of it.
    @Test func wordsBeforeCompanies() async throws {
        #expect(try await values("Between Brightfen Roofing LLC, 120 Harbor Road, and Ms. Clara Whitfield.\nPlease transfer it to IBAN DE89 3704 0044 0532 0130 00 today.\nBrightfen Roofing LLC\n", "a.txt", .organization) == ["Brightfen Roofing LLC"])
        #expect(try await values("Zwischen der Firma Quenfell Bau GmbH und Herrn Falk. Die GmbH haftet. Die Quenfell Bau GmbH zahlt.\n", "a.txt", .organization) == ["Quenfell Bau GmbH"])
        #expect(try await values("We sold Quenfell Celular Particip. SA in June.\n", "a.txt", .organization) == ["Quenfell Celular Particip. SA"])
    }
    /// A copy is full of made-up numbers. Anonymized once more, they swapped places and counted as "still there".
    @Test func aCopyCanBeAnonymizedAgain() async throws {
        var rows = "Name,Phone,Address,Mail,IBAN,Device,Server,User\n"
        for i in 1...9 { rows += "Jonas Falk\(["a", "b", "c", "d", "e", "f", "g", "h", "i"][i - 1]),+49 761 55512\(i)3,\(i) Alder Court Portland OR 9721\(i),p\(i)@quenfell\(i).test,DE8937040044053201300\(i),5BEF0EBB-11CC-4A2B-9C1D-0000000BEEF\(i),84.17.3.\(i),zq\(i)x\n" }
        var text = rows; for _ in 1...3 { let r = try await anonymize(Data(text.utf8), "a.csv"); #expect(r.result.isClean, "\(r.result.leftovers)"); text = String(decoding: r.data, as: UTF8.self) }
    }
    @Test func numbersOfThings() async throws {
        #expect(try await values("Höchstens 10080 Minuten, 25000 Zuschauer und 12000 Haushalte. Wohnort: 50667 Köln.\n", "a.txt", .address) == ["50667 Köln"])
        #expect(try await values("During 2023 and Spring 2024 we did Engineering 101. Ring 2 is broken. He lives at Lindenring 4 now.\n", "a.txt", .address) == ["Lindenring 4"])
    }
    @Test func theFirstNameAlone() async throws {
        let t = try await text("Max Obermoser zieht um. Gestern hat Max angerufen. Max. 5 Personen, Max: 40 kg.\nMark Obermoser calls. Mark the box.\n", "a.txt")
        #expect(!t.contains("hat Max")); #expect(t.contains("Max. 5 Personen, Max: 40 kg")); #expect(t.contains("Mark the box"))
    }
    @Test func aFieldWithNameAndPhone() async throws { #expect(try await values("{\"contact\": \"Petra Krenn, Tel. 0228 654321\"}", "a.json", .person) == ["Petra Krenn"]) }
    /// The parts of an e-book refer to each other by these.
    @Test func fileNamesAreNoNumbers() async throws {
        let book = "<package><creator id=\"author-1\" name=\"x\">Joseph Brenner</creator><item id=\"chapter-1.xhtml\" href=\"text/chapter-1.xhtml\"/><item id=\"chapter-2.xhtml\" href=\"text/chapter-2.xhtml\"/><itemref idref=\"chapter-1.xhtml\"/></package>", t = try await text(book, "a.xml")
        #expect(t.components(separatedBy: "chapter-1.xhtml").count == 4 && t.contains("id=\"chapter-2.xhtml\"")); #expect(!t.contains("Brenner"))
        #expect(try await !text("name,id\nJonas Falk,KD-4711\nAnna Weber,KD-4712\n", "a.csv").contains("4711"))
    }
    /// A list of 20,000 customers never finished: every value was looked for in every cell.
    @Test(.timeLimit(.minutes(2))) func largeTables() async throws {
        let rows = (0..<12_000).map { i in "\(i),\(["Anna", "Jonas", "Mehmet", "Clara", "Ylva"][i % 5]),\(Self.surname(i)),\(["a", "j", "m", "c", "y"][i % 5])\(Self.surname(i).lowercased())@mail\(i % 50).de,\(i % 977).\(10 + i % 89)" }
        let r = try await anonymize(Data((["id,first_name,last_name,email,amount"] + rows).joined(separator: "\n").utf8), "a.csv"), out = String(decoding: r.data, as: UTF8.self).split(separator: "\n").map { $0.split(separator: ",").map(String.init) }
        #expect(r.result.isClean); #expect(out.count == 12_001)
        // The running number and the amounts stay, and the address is made of the new name.
        #expect(out[11_500][0] == "11499" && out[11_500][4] == "\(11_499 % 977).\(10 + 11_499 % 89)"); #expect(out.dropFirst().allSatisfy { $0[3].hasPrefix($0[1].prefix(1).lowercased() + $0[2].lowercased() + "@") })
    }
    private static func surname(_ i: Int) -> String { let s = ["bal", "ken", "dor", "lin", "mar", "tes", "vog", "rin", "sch", "wen", "hol", "ger", "tam", "mur", "nek"]; return (s[i % 15] + s[i / 15 % 15] + s[i / 225 % 15] + s[i / 3375 % 15]).capitalized }
    @Test func aCourtWithoutItsRegister() async throws {
        #expect(try await values("Amtsgericht Bremen HRB 44109\n", "a.txt", .organization) == ["Amtsgericht Bremen"]); #expect(!Names.isPlausible("Kundenbetreuung Privatkunden")); #expect(Names.isPlausible("Vertrieb Falk"))
    }
    @Test func programsAreNoPeople() async throws {
        let n = "{\"cells\": [], \"nbformat\": 4, \"nbformat_minor\": 4, \"metadata\": {\"kernelspec\": {\"name\": \"python3\", \"display_name\": \"Python 3\", \"language\": \"python\"}}}"; #expect(try await text(n, "a.ipynb") == n)
    }
    @Test func theStandInKeepsNoInitial() async throws {
        let t = try await text("Heinrich Obermoser: h.obermoser@quenfell.test\n", "a.txt"), name = try #require(t.split(separator: ":").first), mail = try #require(t.split(separator: " ").last)
        #expect(mail.first?.uppercased() == String(name.first!)); #expect(!t.contains("Obermoser") && !t.contains("obermoser"))
    }
}

@Suite struct DatabasesFoundBefore {
    private func database(_ sql: String) async throws -> (rows: (String) -> [String], result: Job.Result) {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).db"), g = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-copy.db"); defer { try? FileManager.default.removeItem(at: f) }
        var db: OpaquePointer?; sqlite3_open(f.path, &db); #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK); sqlite3_close(db)
        let r = try await anonymize(try Data(contentsOf: f), "a.db"); try r.data.write(to: g)
        return ({ q in var db: OpaquePointer?, s: OpaquePointer?, out: [String] = []; sqlite3_open(g.path, &db); sqlite3_prepare_v2(db, q, -1, &s, nil)
            while sqlite3_step(s) == SQLITE_ROW { out.append((0..<sqlite3_column_count(s)).map { sqlite3_column_text(s, $0).map { String(cString: $0) } ?? "" }.joined(separator: "|")) }; sqlite3_finalize(s); sqlite3_close(db); return out }, r.result)
    }
    @Test func linkedNumbersStayLinked() async throws {
        let d = try await database("CREATE TABLE u(phone INTEGER PRIMARY KEY); INSERT INTO u VALUES(4155550123); CREATE TABLE v(n INTEGER REFERENCES u); INSERT INTO v VALUES(4155550123);")
        #expect(d.rows("PRAGMA foreign_key_check").isEmpty); #expect(d.rows("SELECT * FROM u") == d.rows("SELECT * FROM v")); #expect(d.rows("SELECT * FROM u") != ["4155550123"])
    }
    @Test func aKeyAndAPinInOneRow() async throws { let d = try await database("CREATE TABLE u(customer_id INTEGER PRIMARY KEY, pin INTEGER); INSERT INTO u VALUES(12345,8234);"), row = d.rows("SELECT * FROM u")[0].split(separator: "|"); #expect(row[0] != "12345" && row[1] != "8234") }
    @Test func rulesOfTheTableStillHold() async throws { let d = try await database("CREATE TABLE staff(first_name TEXT CHECK(length(first_name)<=2)); INSERT INTO staff VALUES('Li');"); #expect(d.rows("PRAGMA integrity_check") == ["ok"]); #expect(d.rows("SELECT * FROM staff") != ["Li"]) }
    @Test func structureAndShortBlobs() async throws {
        let d = try await database("CREATE TABLE staff(email TEXT DEFAULT 'ziva@quenfell.test', v BLOB); INSERT INTO staff VALUES('x', x'7a697661407175656e66656c6c2e74657374');")
        #expect(!d.rows("SELECT sql FROM sqlite_master").joined().contains("quenfell")); #expect(!d.rows("SELECT CAST(v AS TEXT) FROM staff").joined().contains("quenfell")); #expect(d.rows("PRAGMA integrity_check") == ["ok"])
    }
    @Test func tablesWithoutRowNumbers() async throws { let d = try await database("CREATE TABLE p(email TEXT PRIMARY KEY) WITHOUT ROWID; INSERT INTO p VALUES('ziva@quenfell.test');"); #expect(d.rows("SELECT * FROM p").count == 1 && !d.rows("SELECT * FROM p")[0].contains("quenfell")) }
}

@Suite struct PackagesFoundBefore {
    private func zip(_ parts: [(String, Data)]) -> Data { var w = ZipArchive.Writer(); for (n, d) in parts { w.add(n, d) }; return w.finish() }
    private func dot(_ gray: UInt8) -> Data { let c = CGContext(data: nil, width: 30, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!; c.setFillColor(gray: CGFloat(gray) / 255, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 30, height: 20)); return ImageFile.plainPNG(c.makeImage()!) }
    @Test func deletedTextCommentsAndTheirPictures() async throws {
        let ns = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"", rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        func pic(_ i: Int) -> String { "<w:r><w:drawing><a:blip r:embed=\"rId\(i)\"/></w:drawing></w:r>" }
        func rels(_ l: [(Int, String, String)]) -> Data { Data(("<?xml version=\"1.0\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + l.map { "<Relationship Id=\"rId\($0.0)\" Type=\"\(rel)/\($0.1)\" Target=\"\($0.2)\"/>" }.joined() + "</Relationships>").utf8) }
        let d = zip([("[Content_Types].xml", Data("<?xml version=\"1.0\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"png\" ContentType=\"image/png\"/><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/><Override PartName=\"/word/comments.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.comments+xml\"/></Types>".utf8)),
                     ("_rels/.rels", rels([(1, "officeDocument", "word/document.xml")])),
                     ("word/document.xml", Data("<?xml version=\"1.0\"?><w:document \(ns)><w:body><w:p><w:r><w:t>Report.</w:t></w:r>\(pic(1))</w:p><w:p><w:del w:id=\"9\" w:author=\"Ziva Quenfell\"><w:r><w:delText>Patient requested a test.</w:delText></w:r>\(pic(2))\(pic(1))</w:del></w:p></w:body></w:document>".utf8)),
                     ("word/_rels/document.xml.rels", rels([(1, "image", "media/keep.png"), (2, "image", "media/deleted.png"), (5, "comments", "comments.xml")])),
                     ("word/comments.xml", Data("<?xml version=\"1.0\"?><w:comments \(ns)><w:comment w:id=\"0\" w:author=\"Ziva Quenfell\"><w:p><w:r><w:t>Fee was 732 euros.</w:t></w:r>\(pic(3))</w:p></w:comment></w:comments>".utf8)),
                     ("word/_rels/comments.xml.rels", rels([(3, "image", "media/comment.png")])), ("word/media/keep.png", dot(10)), ("word/media/deleted.png", dot(90)), ("word/media/comment.png", dot(200))])
        let z = try ZipArchive(try await anonymize(d, "a.docx").data, name: "a.docx"), names = Set(z.entries.map(\.name)), body = String(decoding: try z.data(of: z.entries.first { $0.name == "word/document.xml" }!), as: UTF8.self)
        #expect(names.contains("word/media/keep.png")); #expect(names.isDisjoint(with: ["word/comments.xml", "word/media/deleted.png", "word/media/comment.png"])); #expect(body.contains("Report.") && !body.contains("Patient") && !body.contains("Quenfell"))
        #expect(!String(decoding: try z.data(of: z.entries.first { $0.name == "word/_rels/document.xml.rels" }!), as: UTF8.self).contains("deleted"))
    }
    /// "&C" in the header of a sheet means centered and is no part of the address.
    @Test func headersOfASheet() async throws {
        let ns = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"", rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let d = zip([("[Content_Types].xml", Data("<?xml version=\"1.0\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>".utf8)),
                     ("_rels/.rels", Data("<?xml version=\"1.0\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>".utf8)),
                     ("xl/workbook.xml", Data("<?xml version=\"1.0\"?><workbook \(ns) xmlns:r=\"\(rel)\"><sheets><sheet name=\"One\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>".utf8)),
                     ("xl/_rels/workbook.xml.rels", Data("<?xml version=\"1.0\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>".utf8)),
                     ("xl/worksheets/sheet1.xml", Data("<?xml version=\"1.0\"?><worksheet \(ns)><sheetData/><headerFooter><oddHeader>&amp;Cjaro@quenfell.test&amp;R&amp;\"Arial,Bold\"&amp;12Page &amp;P</oddHeader></headerFooter></worksheet>".utf8))])
        let r = try await anonymize(d, "a.xlsx"), z = try ZipArchive(r.data, name: "a.xlsx"), s = String(decoding: try z.data(of: z.entries.first { $0.name == "xl/worksheets/sheet1.xml" }!), as: UTF8.self)
        #expect(!s.contains("quenfell")); #expect(s.contains("<oddHeader>&amp;C") && s.contains("&amp;R&amp;\"Arial,Bold\"&amp;12Page &amp;P</oddHeader>")); #expect(r.job.findings.contains { $0.value == "jaro@quenfell.test" })
    }
    /// With amounts switched on, "$CN$53,100" in a formula was dollars, and 1,452 formulas of a real table were broken.
    @Test func cellsInFormulasAreNoDollars() async throws {
        let ns = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"", rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let formulas = ["FIXED(MAX(0,MIN($CN$53,100)),0)&amp;\" / 100 €\"", "COUNT($D$9:$D$608)", "SUM($9:$608)", "B$5*2", "INDEX($CB$9:$CB$373,117)", "SUM(A1:$B$2 $C$3:D4)"]
        let rows = formulas.enumerated().map { "<row r=\"\($0 + 1)\"><c r=\"A\($0 + 1)\"><f>\($1)</f><v>\(117 + $0)</v></c><c r=\"B\($0 + 1)\" t=\"inlineStr\"><is><t>\(["250 €", "100 €", "$1178.64", "117 €", "A$5", "US$500"][$0])</t></is></c></row>" }.joined()
        let d = zip([("[Content_Types].xml", Data("<?xml version=\"1.0\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>".utf8)),
                     ("_rels/.rels", Data("<?xml version=\"1.0\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>".utf8)),
                     ("xl/workbook.xml", Data("<?xml version=\"1.0\"?><workbook \(ns) xmlns:r=\"\(rel)\"><sheets><sheet name=\"One\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>".utf8)),
                     ("xl/_rels/workbook.xml.rels", Data("<?xml version=\"1.0\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>".utf8)),
                     ("xl/worksheets/sheet1.xml", Data("<?xml version=\"1.0\"?><worksheet \(ns)><sheetData>\(rows)</sheetData></worksheet>".utf8))])
        let r = try await anonymize(d, "a.xlsx") { $0.categories = Set(AnonymizerCore.Category.allCases) }, z = try ZipArchive(r.data, name: "a.xlsx"), s = String(decoding: try z.data(of: z.entries.first { $0.name == "xl/worksheets/sheet1.xml" }!), as: UTF8.self)
        for f in formulas.dropFirst() { #expect(s.contains("<f>\(f)</f>"), "\(f)") }; #expect(s.contains("<f>FIXED(MAX(0,MIN($CN$53,100)),0)&amp;\" / ") && !s.contains("100 €"))
        for a in ["250 €", "1178", "178.64", "117 €", "A$5<", "US$500"] { #expect(!s.contains(a), "\(a)") }; #expect(r.result.isClean, "\(r.result.leftovers)")
    }
    /// A list with a line for every day: a day moved by 40 is another day of the list, and every amount became "100 €". The app then said that something was left.
    @Test func everyDayAndEveryAmount() async throws {
        let first = Date(timeIntervalSince1970: 1_704_067_200), f = DateFormatter(); f.timeZone = TimeZone(identifier: "UTC"); f.locale = Locale(identifier: "en_US_POSIX"); let amounts = ["5 €", "20 €", "100 €", "250 €", "1.000 €", "1.250,50 €", "2.500,00 €"]
        for form in ["yyyy-MM-dd", "dd.MM.yyyy", "d MMM yyyy"] {
            f.dateFormat = form; let old = (0..<500).map { [f.string(from: first.addingTimeInterval(Double($0) * 86400)), amounts[$0 % 7], "\(100 + $0 % 300)"] }
            let r = try await anonymize(Data(("date;amount;price\n" + old.map { $0.joined(separator: ";") }.joined(separator: "\n") + "\n").utf8), "a.csv") { $0.categories = Set(AnonymizerCore.Category.allCases) }
            let new = String(decoding: r.data, as: UTF8.self).split(separator: "\n").dropFirst().map { $0.components(separatedBy: ";") }; try #require(new.count == 500); #expect(r.result.isClean, "\(r.result.leftovers.prefix(3))")
            for c in 0..<3 { #expect(Set(Swift.zip(old, new).map { $0[c] + "|" + $1[c] }).count == Set(old.map { $0[c] }).count && Set(new.map { $0[c] }).count == Set(old.map { $0[c] }).count && Set(new.map { $0[c] }).isDisjoint(with: old.map { $0[c] }), "column \(c), \(form)") }
            let days = new.compactMap { f.date(from: $0[0]) }; #expect(days.count == 500 && Swift.zip(days, days.dropFirst()).allSatisfy { $1.timeIntervalSince($0) == 86400 }, "the days stay one after the other")
        }
    }
    @Test func folderNamesAndLinksInside() async throws {
        let z = try ZipArchive(try await anonymize(zip([("ziva@quenfell.test/index.html", Data("<a href=\"Ziva%20Quenfell.txt\">x</a>".utf8)), ("ziva@quenfell.test/Ziva Quenfell.txt", Data("Ziva Quenfell".utf8))]), "a.zip").data, name: "a.zip")
        #expect(!z.entries.contains { $0.name.lowercased().contains("quenfell") }); let page = String(decoding: try z.data(of: z.entries.first { $0.name.hasSuffix(".html") }!), as: UTF8.self), file = try #require(z.entries.first { $0.name.hasSuffix(".txt") }).name.split(separator: "/").last!
        #expect(page.removingPercentEncoding?.contains("href=\"\(file)\"") == true)
    }
    /// The container of old Office files with a few streams in it.
    private func compound(_ streams: [(name: String, data: Data)]) -> Data {
        func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(v >> (8 * $0) & 255) } }
        func entry(_ name: String, _ type: UInt8, right: Int, child: Int, start: Int, size: Int) -> [UInt8] {
            let u = Array(name.utf16); var e = u.flatMap { le(Int($0), 2) }; e += [UInt8](repeating: 0, count: 64 - e.count) + le(u.count * 2 + 2, 2) + [type, 1] + le(0xFFFFFFFF, 4) + le(right, 4) + le(child, 4); return e + [UInt8](repeating: 0, count: 36) + le(start, 4) + le(size, 4) + le(0, 4)
        }
        var fat = [0xFFFFFFFD, 0xFFFFFFFE], body: [UInt8] = [], folder = entry("Root Entry", 5, right: 0xFFFFFFFF, child: 1, start: 0xFFFFFFFE, size: 0)
        for (i, s) in streams.enumerated() {
            let d = [UInt8](s.data) + [UInt8](repeating: 0, count: max(0, 4096 - s.data.count)), n = (d.count + 511) / 512; folder += entry(s.name, 2, right: i + 1 < streams.count ? i + 2 : 0xFFFFFFFF, child: 0xFFFFFFFF, start: fat.count, size: d.count)
            for k in 1...n { fat.append(k == n ? 0xFFFFFFFE : fat.count + 1) }; body += d + [UInt8](repeating: 0, count: n * 512 - d.count)
        }
        fat += [Int](repeating: 0xFFFFFFFF, count: 128 - fat.count); folder += [UInt8](repeating: 0, count: 512 - folder.count)
        let head: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] + [UInt8](repeating: 0, count: 16) + le(0x3E, 2) + le(3, 2) + le(0xFFFE, 2) + le(9, 2) + le(6, 2) + [UInt8](repeating: 0, count: 10) + le(1, 4) + le(1, 4) + le(0, 4) + le(4096, 4) + le(0xFFFFFFFE, 4) + le(0, 4) + le(0xFFFFFFFE, 4) + le(0, 4) + le(0, 4) + [UInt8](repeating: 255, count: 432)
        return Data(head + fat.flatMap { le($0, 4) } + folder + body)
    }
    /// A PDF dragged into a Word, Excel or PowerPoint file wasn't opened, and nobody said so.
    @Test func filesAttachedToDocuments() async throws {
        func le(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(v >> (8 * $0) & 255) } }
        func object(_ name: String, _ d: Data) -> Data { var b: [UInt8] = [2, 0]; b += Array(name.utf8) + [0] + Array("C:\\x\\\(name)".utf8) + [0, 0, 0, 3, 0]; b += le(4) + Array("C:\\x".utf8) + le(d.count) + d; return compound([("\u{1}Ole10Native", Data(le(b.count) + b))]) }
        let secret = Data("%PDF-1.4 ZIVA-QUENFELL-SECRET\n".utf8) + Data((0..<700).map { UInt8(truncatingIfNeeded: $0 &* 151 ^ $0 >> 3) }), pdf = object("Contract.pdf", secret), plain = object("Note.txt", Data("Contact: ziva@quenfell.test, thanks.\n".utf8))
        let r = try await anonymize(pdf, "a.bin"); #expect(r.data.count == pdf.count && r.data.range(of: Data("SECRET".utf8)) == nil); #expect(r.job.findings.contains { $0.category == .metadata && $0.value.contains("Contract.pdf") && $0.isOn })
        let t = try await anonymize(plain, "b.bin"); #expect(t.data.range(of: Data("quenfell".utf8)) == nil && t.data.range(of: Data("thanks".utf8)) != nil); #expect(!t.job.findings.contains { $0.category == .metadata })
        // In a slide the same object is compressed.
        let packed = [0x78, 0x9C] + [UInt8](try #require(ZipArchive.deflate(pdf))) + [0, 0, 0, 0], slides = compound([("PowerPoint Document", Data([0x10, 0, 0x11, 0x10] + le(packed.count + 4) + le(pdf.count) + packed))])
        let p = try await anonymize(slides, "c.ppt"); #expect(p.data.count == slides.count); #expect(p.job.findings.contains { $0.value.contains("Contract.pdf") })
        let stream = try #require(try CompoundFile(p.data, name: "c.ppt").stream("PowerPoint Document")), inside = try #require(ZipArchive.inflate(stream[14..<(12 + packed.count)], size: pdf.count)); #expect(inside.prefix(4) == pdf.prefix(4)); #expect(inside.range(of: Data("SECRET".utf8)) == nil)
    }
    /// An order or a table dragged into a Word file was read as loose text, and the name of an attached file stayed.
    @Test func textsAttachedToDocuments() async throws {
        func le(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(v >> (8 * $0) & 255) } }
        func object(_ name: String, _ d: Data) -> Data {
            let path = "C:\\Docs\\\(name)"; var b: [UInt8] = [2, 0]; b += Array(name.utf8) + [0] + Array(path.utf8) + [0, 0, 0, 3, 0]; b += le(path.utf8.count + 1) + Array(path.utf8) + [0] + le(d.count) + d
            for n in [path, name, path] { b += le(n.utf16.count) + n.utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] } }; return compound([("\u{1}Ole10Native", Data(le(b.count) + b))])
        }
        func has(_ d: Data, _ s: String) -> Bool { d.range(of: Data(s.utf8)) != nil || d.range(of: s.data(using: .utf16LittleEndian)!) != nil }
        let json = "{\"customer\": \"C-10482\", \"order\": \"ORD-2026-004417\", \"location\": [45.5152, -122.6784], \"birth_date\": \"1984-03-17\", \"name\": \"Ed Ek\"}"
        for _ in 0..<5 {
            let file = object("order.json", Data(json.utf8)), r = try await anonymize(file, "a.bin"); #expect(r.data.count == file.count && r.result.leftovers.isEmpty && r.result.checked, "\(r.result.leftovers)")
            for v in ["10482", "004417", "45.5152", "122.6784", "1984-03-17", "Ed Ek"] { #expect(!has(r.data, v), "\(v)") }
            let stream = [UInt8](try #require(try CompoundFile(r.data, name: "a.bin").stream("\u{1}Ole10Native"))), start = try #require(stream.firstRange(of: Array("{\"customer".utf8), from: 0)); #expect((try? JSONSerialization.jsonObject(with: Data(stream[start..<(start + json.utf8.count)]))) != nil)
        }
        let table = object("t.csv", Data("name,plz\nZiva Quenfell,79104\n".utf8)), t = try await anonymize(table, "b.bin"); #expect(!has(t.data, "Quenfell") && !has(t.data, "79104") && has(t.data, "name,plz\n"))
        let pdf = object("Ziva_Quenfell_Vertrag.pdf", Data("%PDF-1.4 SECRET\n%%EOF\n".utf8)), p = try await anonymize(pdf, "c.bin"); #expect(p.data.count == pdf.count && !has(p.data, "Quenfell") && !has(p.data, "SECRET") && has(p.data, "_Vertrag.pdf"), "\(String(decoding: p.data.filter { $0 > 31 && $0 < 127 }, as: UTF8.self))")
    }
    /// An attached .docx that got longer, with a lot of room: the app stopped. And on a second run the filler was there twice.
    @Test func attachedOfficeFilesFillTheirRoom() throws {
        var w = ZipArchive.Writer(), n: UInt32 = 3, text = Data(); while text.count < 400_000 { n = n &* 1_103_515_245 &+ 12345; text += Data("<w:p>\(n >> 20)</w:p>".utf8) }
        w.add("[Content_Types].xml", Data("<Types/>".utf8)); w.add("word/document.xml", text); let d = w.finish()
        for size in [d.count - 600, d.count, d.count + 65_535, d.count + 65_536, d.count + 65_700, d.count + 200_000] {
            guard let f = try ZipArchive.filled(d, to: size) else { #expect(size < d.count); continue }; #expect(f.count == size)
            let again = try #require(try ZipArchive.filled(f, to: size + 70_000)); #expect(again.count == size + 70_000); #expect(try ZipArchive(again, name: "").entries.filter { $0.name == "docProps/fill.xml" }.count == 1)
        }
    }
    /// Pages until 2013: a name that is partly bold, a letterhead over three lines, and pictures named after people.
    @Test func textInOldPagesFiles() async throws {
        let xml = #"<?xml version="1.0"?><sl:document xmlns:sf="http://developer.apple.com/namespaces/sf" xmlns:sfa="http://developer.apple.com/namespaces/sfa" xmlns:sl="http://developer.apple.com/namespaces/sl"><sf:data sf:path="Clara_Whitfield.jpg" sf:displayname="Clara_Whitfield.jpg"/><sf:text-storage sfa:ID="SFWPStorage-5"><sf:text-body><sf:p sf:style="paragraph-style-32">Dear <sf:span sf:style="bold">Clara</sf:span> Whitfield,<sf:br/></sf:p><sf:p>K. Solberg<sf:br/></sf:p><sf:p>Birkenweg 14a<sf:br/></sf:p><sf:p>79104 Freiburg<sf:br/></sf:p></sf:text-body></sf:text-storage></sl:document>"#
        var w = ZipArchive.Writer(); w.add("Clara_Whitfield.jpg", Data("no picture".utf8)); w.add("index.xml", Data(xml.utf8)); let r = try await anonymize(w.finish(), "letter.pages"), zip = try ZipArchive(r.data, name: ""), i = try #require(zip.entries.first { $0.name == "index.xml" }), new = String(decoding: try zip.data(of: i), as: UTF8.self)
        for v in ["Clara", "Whitfield", "Solberg", "Birkenweg", "79104", "Freiburg"] { #expect(!new.contains(v), "\(v): \(new)"); #expect(!zip.entries.contains { $0.name.contains(v) }) }
        #expect(new.contains(#"<sf:p sf:style="paragraph-style-32">Dear <sf:span sf:style="bold">"#)); let picture = try #require(zip.entries.first { $0.name.hasSuffix(".jpg") }?.name); #expect(new.components(separatedBy: picture).count == 3, "\(picture) \(new)")
    }
    /// Excel 97 cuts a picture into records of 8 kB. Writing over the marks between them broke the file.
    @Test func picturesInOldExcelFiles() async throws {
        let c = CGContext(data: nil, width: 260, height: 260, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; var n: UInt32 = 7
        for y in 0..<26 { for x in 0..<26 { n = n &* 1_103_515_245 &+ 12345; c.setFillColor(red: CGFloat(n >> 16 & 255) / 255, green: CGFloat(n >> 8 & 255) / 255, blue: CGFloat(n >> 24) / 255, alpha: 1); c.fill(CGRect(x: x * 10, y: y * 10, width: 10, height: 10)) } }
        let d = NSMutableData(), to = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(to, c.makeImage()!, [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "Ziva Quenfell"], kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary); CGImageDestinationFinalize(to)
        func record(_ id: Int, _ d: [UInt8]) -> [UInt8] { [UInt8(id & 255), UInt8(id >> 8), UInt8(d.count & 255), UInt8(d.count >> 8)] + d }
        let picture = [UInt8](repeating: 1, count: 40) + [UInt8](d as Data); try #require((17_000..<60_000).contains(picture.count), "\(picture.count)")
        let pieces = stride(from: 0, to: picture.count, by: 8224).map { Array(picture[$0..<min($0 + 8224, picture.count)]) }
        let book = record(0x809, [0, 6, 5, 0]) + pieces.enumerated().flatMap { record($0 == 0 ? 0xEB : 0x3C, $1) } + record(0x0A, [])
        let r = try await anonymize(compound([("Workbook", Data(book))]), "a.xls"), new = [UInt8](try #require(try CompoundFile(r.data, name: "a.xls").stream("Workbook")))
        func marks(_ b: [UInt8]) -> [Int] { var p = 0, out: [Int] = []; while p + 4 <= b.count, b.u16(p) != 0 { out += [b.u16(p), b.u16(p + 2)]; p += 4 + b.u16(p + 2) }; return out }
        #expect(marks(new) == marks(book) && marks(book).count > 6); #expect(Data(new).range(of: Data("Quenfell".utf8)) == nil, "\(r.job.findings.map { "\($0.category) \($0.value) \($0.isOn)" }) \(r.job.notes) \(r.result.leftovers)")
        var joined: [UInt8] = [], p = 8; while p + 4 <= new.count, new.u16(p) == 0xEB || new.u16(p) == 0x3C { joined += new[(p + 4)..<(p + 4 + new.u16(p + 2))]; p += 4 + new.u16(p + 2) }
        #expect(CGImageSourceCreateWithData(Data(joined.dropFirst(40)) as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }?.width == 260)
    }
    /// Picture data is full of letters. Some looked like names, were replaced, and the picture was gone.
    @Test func lettersInPicturesAreNoNames() async throws {
        func le(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(v >> (8 * $0) & 255) } }
        func record(_ type: Int, _ d: [UInt8]) -> [UInt8] { le(type) + le(d.count + 8) + d }
        var bits = [UInt8](repeating: 0, count: 4000); var n: UInt32 = 5; for i in bits.indices { n = n &* 1_103_515_245 &+ 12345; bits[i] = UInt8(n >> 16 & 255) }; for (i, c) in "Mail: ziva@quenfell.test ".utf8.enumerated() { bits[2000 + i] = c }
        let words = Array("Contact: jaro@quenfell.test today ".utf16).flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
        let drawing = record(1, [UInt8](repeating: 0, count: 32) + Array(" EMF".utf8) + [UInt8](repeating: 0, count: 56)) + record(84, [UInt8](repeating: 0, count: 68) + words) + record(81, bits) + record(14, [UInt8](repeating: 0, count: 12))
        let r = try await anonymize(Data(drawing), "a.emf"); #expect(r.job.findings.filter { $0.category == .email }.map(\.value) == ["jaro@quenfell.test"]); #expect(r.data.range(of: Data(bits)) != nil)
        // The same drawing in a Word file is compressed.
        let packed = [0x78, 0x9C] + [UInt8](try #require(ZipArchive.deflate(Data(drawing)))) + [0, 0, 0, 0], blip = [0x40, 0x3D, 0x1A, 0xF0] + le(50 + packed.count) + [UInt8](repeating: 7, count: 16) + le(drawing.count) + [UInt8](repeating: 0, count: 24) + le(packed.count) + [0, 0xFE] + packed
        let w = try await anonymize(compound([("Data", Data([UInt8](repeating: 1, count: 68) + blip))]), "a.doc"); #expect(w.job.findings.filter { $0.category == .email }.map(\.value) == ["jaro@quenfell.test"])
        let data = try #require(try CompoundFile(w.data, name: "a.doc").stream("Data")), inside = try #require(ZipArchive.inflate(data[(68 + 58 + 2)..<(68 + 58 + packed.count)], size: drawing.count)); #expect(inside.range(of: Data(bits)) != nil, "\(inside.count) of \(drawing.count), empty: \(inside.allSatisfy { $0 == 0 })"); #expect(inside.range(of: Data(words)) == nil)
    }
    /// A Word file attached to an old Excel file was emptied, and Excel opened neither.
    @Test func officeFilesAttachedToOldOnes() async throws {
        var w = ZipArchive.Writer(); w.add("[Content_Types].xml", Data("<Types><Default Extension=\"xml\" ContentType=\"application/xml\"/></Types>".utf8)); w.add("docProps/core.xml", Data("<cp:coreProperties xmlns:cp=\"c\" xmlns:dc=\"d\"><dc:creator>Ziva Quenfell</dc:creator></cp:coreProperties>".utf8))
        w.add("word/document.xml", Data("<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>Write to ziva@quenfell.test, thanks.</w:t></w:r></w:p></w:body></w:document>".utf8)); w.add("word/noise.dat", Data((0..<6000).map { UInt8(truncatingIfNeeded: $0 &* $0 >> 5 ^ $0) }))
        let document = w.finish(), r = try await anonymize(compound([("package", document)]), "a.bin"), new = try #require(try CompoundFile(r.data, name: "a").stream("package")); #expect(new.count == document.count)
        let zip = try ZipArchive(new, name: "a"), text = String(decoding: try zip.data(of: try #require(zip.entries.first { $0.name == "word/document.xml" })), as: UTF8.self); #expect(text.contains("Write to ") && text.contains(", thanks.") && !text.contains("quenfell")); #expect(!r.job.findings.contains { $0.value.contains("Office file") })
        // Nothing may stand behind the end of the archive, however much is missing.
        for kind in ["docx", "xlsx", "pptx"] { let small = BinaryFile.emptyOffice(kind); for size in [small.count, small.count + 1, 60_000, 64_000 + small.count * 2, 70_000, 300_000] {
            let d = try #require(try ZipArchive.filled(small, to: size)), z = try ZipArchive(d, name: "a"), end = try #require(d.range(of: Data([0x50, 0x4B, 5, 6]), options: .backwards)).lowerBound
            #expect(d.count == size && end + 22 + Int(d[end + 20]) + Int(d[end + 21]) << 8 == size); for e in z.entries { _ = try z.data(of: e) }; if let to = ProcessInfo.processInfo.environment["EMPTY_TO"] { try d.write(to: URL(fileURLWithPath: to + "/\(kind)-\(size)")) }
        } }
    }
    /// Office for Mac keeps drawings a second time as a PDF. Its inner words were read as names, and the picture was gone.
    @Test func drawingsWithAPDFInside() async throws {
        func le(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(v >> (8 * $0) & 255) } }
        func record(_ type: Int, _ d: [UInt8]) -> [UInt8] { le(type) + le(d.count + 8) + d }
        let pdf = Array("%PDF-1.3\n1 0 obj\n<< /Type /Page /Parent 7 0 R /Author (Ziva Quenfell) >>\nendobj\n%%EOF\n  ".utf8), words = Array("Contact: jaro@quenfell.test today ".utf16).flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
        let start = record(1, [UInt8](repeating: 0, count: 32) + Array(" EMF".utf8) + [UInt8](repeating: 0, count: 56)), end = record(84, [UInt8](repeating: 0, count: 68) + words) + record(14, [UInt8](repeating: 0, count: 12)), copy = record(70, le(pdf.count + 44) + Array("GDIC".utf8) + le(0x4000_0004) + [UInt8](repeating: 0, count: 36) + pdf)
        let r = try await anonymize(Data(start + copy + end), "a.emf"), new = [UInt8](r.data); #expect(new.count == (start + copy + end).count && new.prefix(start.count + 12) == (start + copy).prefix(start.count + 12) && new[(start.count + 12)..<(start.count + copy.count)].allSatisfy { $0 == 0 })
        #expect(r.data.range(of: Data("q\0u\0e\0n".utf8)) == nil && r.data.range(of: Data("t\0o\0d\0a\0y".utf8)) != nil); #expect(r.job.findings.filter { $0.category != .metadata }.map(\.value) == ["jaro@quenfell.test"])
    }
    /// A Numbers file from 2009 showed 3,000 "ID numbers": the inner names of its parts.
    @Test func innerNamesOfOldNumbersFiles() async throws {
        let xml = #"<?xml version="1.0"?><ls:document xmlns:sfa="http://developer.apple.com/namespaces/sfa" xmlns:sf="http://developer.apple.com/namespaces/sf" xmlns:ls="http://developer.apple.com/namespaces/ls" sfa:ID="LSDocumentModel-0" ls:window="680 464 1200 800 0 0 2560 1418"><sf:vector-style sfa:ID="SFTVectorStyle-0" sf:ident="body-id"/><sf:data sf:path="Ziva Quenfell.jpg" sf:displayname="Ziva Quenfell.jpg"/><sf:bezier sfa:path="M 74.4000244140625 111.19998931884766 L 5 5"/><sf:ct sfa:s="Contact: ziva@quenfell.test"/><sf:p>Dear Ziva Quenfell, hello.</sf:p></ls:document>"#
        let r = try await anonymize(Data(xml.utf8), "index.xml"), text = String(decoding: r.data, as: UTF8.self); #expect(!text.lowercased().contains("quenfell"))
        #expect(text.contains(#"sfa:ID="LSDocumentModel-0" ls:window="680 464 1200 800 0 0 2560 1418"><sf:vector-style sfa:ID="SFTVectorStyle-0""#) && text.contains("M 74.4000244140625 111.19998931884766 L 5 5")); #expect(Set(r.job.findings.map(\.category)) == [.person, .email])
    }
    /// Several files dropped at once: one that can't be read stopped all of them. And a document whose picture couldn't be looked at was named as left out, but written.
    @Test func oneBadFileDoesNotStopTheOthers() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        let picture = { let c = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!; return ImageFile.plainPNG(c.makeImage()!) }(), outside = folder.appendingPathExtension("out"); defer { try? FileManager.default.removeItem(at: outside) }
        let files = ["a Clara Whitfield.zip", "b.bin", "c.txt"].map { folder.appendingPathComponent($0) }; var options = Options(); options.usesLanguageModel = false
        try zip([("p.png", picture)]).write(to: files[0]); try Data((0..<900).map { UInt8(truncatingIfNeeded: $0 &* 197) }).write(to: files[1]); try Data("Mieter: Jonas Falk\n".utf8).write(to: files[2])
        for dropped in [files, [folder]] {
            let to = outside.appendingPathComponent("\(dropped.count)"); try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
            let job = Job(urls: dropped, options: options); try await Recognition.$fault.withValue(.init { _ in true }) { try await job.read() }; await job.find(); let r = try await job.save(to: to)
            let written = try FileManager.default.subpathsOfDirectory(atPath: to.path).map { ($0 as NSString).lastPathComponent }
            #expect(written.contains { $0.hasPrefix("c") && $0.hasSuffix(".txt") }); #expect(!written.contains { $0.hasSuffix(".zip") || $0.hasSuffix(".bin") }); #expect(r.urls.count == 1)
            for n in ["a Clara Whitfield.zip", "b.bin"] { #expect(job.notes.contains { $0.contains(n) }) }; #expect(!job.findings.contains { $0.value.contains("Whitfield") })
        }
        await #expect(throws: AnonymizerError.unsupported("b.bin")) { try await Job(urls: [files[1]], options: options).read() }
    }
}

@Suite struct PicturesFoundBefore {
    /// Two sightings of a turned head a moment apart, the second the right way up: in between the bar must not fold up to nothing.
    @Test func coversBetweenTwoDirections() {
        let bar = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.05), a = Quad(bar), c = a.points
        for turned in [Quad(c[2], c[3], c[0], c[1]), Quad(c[1], c[2], c[3], c[0])] { for k in [0.1, 0.5, 0.9] { #expect(MediaFile.mix(a, turned, k).bounds.insetBy(dx: -1e-9, dy: -1e-9).contains(bar)) } }
        // Something that only moves, however far, isn't turned.
        let far = Quad(bar.offsetBy(dx: 0.3, dy: -0.2)), half = MediaFile.mix(a, far, 0.5).bounds; #expect(abs(half.minX - 0.55) < 1e-9 && abs(half.width - 0.2) < 1e-9)
    }
    private func film(_ frames: [(CVPixelBuffer) -> Void], _ width: Int, _ height: Int) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).mp4")
        let w = try AVAssetWriter(url: url, fileType: .mp4), i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height]), a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: nil); w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero)
        for (n, draw) in frames.enumerated() { var b: CVPixelBuffer?; CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &b); let b2 = try #require(b); CVPixelBufferLockBaseAddress(b2, []); draw(b2); CVPixelBufferUnlockBaseAddress(b2, []); while !i.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }; a.append(b2, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 15)) }
        i.markAsFinished(); await w.finishWriting(); return url
    }
    /// Filmed with the phone upside down or sideways: nothing was read, and the bars were over the mouths.
    @Test func filmsTheWrongWayRound() async throws {
        for (turned, back) in [(CGImagePropertyOrientation.up, { $0 }), (.down, { CGPoint(x: 1 - $0.x, y: 1 - $0.y) }), (.right, { CGPoint(x: 1 - $0.y, y: $0.x) }), (.left, { CGPoint(x: $0.y, y: 1 - $0.x) })] as [(CGImagePropertyOrientation, (CGPoint) -> CGPoint)] {
            let picture = page(turned: turned), url = try await film((0..<15).map { _ in { b in CIContext().render(CIImage(cgImage: picture), to: b) } }, picture.width, picture.height); defer { try? FileManager.default.removeItem(at: url) }
            let context = ReadContext(workFolder: FileManager.default.temporaryDirectory), file = try await MediaFile(data: nil, url: url, name: "a.mp4", context: context); try await file.analyze(context)
            let unit = try #require(file.units.firstIndex { $0.text.contains("KD-904512") }), box = try #require(file.regions(unit: unit, range: NSRange(location: 0, length: 1)).first).quad.bounds, text = file.units.map(\.text).joined(separator: "\n"); #expect(text.contains("Clara Lindemann") && text.contains("Birkenweg 14a"), "\(turned.rawValue): \(text)")
            // Line 6 of the letter is a third of the way down on the left.
            let place = back(CGPoint(x: 0.27, y: 0.49)); #expect(box.insetBy(dx: -0.03, dy: -0.03).contains(place), "\(turned.rawValue): \(box) \(place)")
        }
    }
    /// The film decoder of macOS stopped answering once, and the app waited for it until somebody ended it.
    @Test func aDecoderThatStopsAnswering() async throws {
        let url = try await film((0..<45).map { n in { b in memset(CVPixelBufferGetBaseAddress(b), Int32(n * 5), CVPixelBufferGetDataSize(b)) } }, 320, 240); defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url), track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        func times(stalls: Int) async throws -> [Double] {
            let r = try FrameReader { from in let r = try AVAssetReader(asset: asset), o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]); if from > 0 { r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 60_000), duration: .positiveInfinity) }; r.add(o); r.startReading(); return (r, o) }
            return try await FrameReader.$patience.withValue(1) { try await FrameReader.$stalls.withValue(stalls) { var out: [Double] = []; while let (t, _) = try await r.next("a.mp4") { if t > out.last ?? -1 { out.append(t) } }; return out } }
        }
        let all = try await times(stalls: 0); #expect(all.count == 45); #expect(try await times(stalls: 3) == all); await #expect(throws: AnonymizerError.unreadable("a.mp4")) { _ = try await times(stalls: 9) }
    }
    private static let letter = ["Frau", "Dr. Clara Lindemann", "Birkenweg 14a", "79104 Freiburg", "", "Kundennummer: KD-904512", "Zählernummer: 1EMH0012948573", "", "Mit freundlichen Grüßen", "Matthias Brenner"]
    private func draw(_ c: CGContext, _ height: CGFloat) { for (i, l) in Self.letter.enumerated() where !l.isEmpty { c.textPosition = CGPoint(x: 60, y: height - 80 - CGFloat(i) * 46); CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: l, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 26, nil)])), c) } }
    private func page(turned: CGImagePropertyOrientation) -> CGImage {
        let c = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 800, height: 600)); c.setFillColor(gray: 0, alpha: 1); draw(c, 600)
        let i = CIImage(cgImage: c.makeImage()!).oriented(turned); return CIContext().createCGImage(i, from: i.extent)!
    }
    /// "parent" and "kind" name people in a list of members, and things in settings.
    @Test func wordsForPeopleAndThings() async throws {
        let k8s = "kind: Deployment\nmetadata:\n  name: shop-frontend\nclient: Axios\nparent: Base Layout\n"; #expect(try await text(k8s, "a.yaml") == k8s)
        let tree = #"{"nodes":[{"id":"a1","name":"Main Camera","parent":"Scene Root","kind":"Camera","parent_id":"a0"},{"id":"a2","name":"Directional Light","parent":"Scene Root","kind":"Light","parent_id":"a1"}]}"#; #expect(try await text(tree, "a.json") == tree)
        let style = "<styles><style name=\"Heading One\" parent=\"Base Style\" parent-ident=\"paragraph-style-default\"/></styles>"; #expect(try await text(style, "a.xml") == style)
        let list = #"{"name":"SBOM-SPDX-fnm-1.39.0","downloadLocation":"NOASSERTION","runtime_dependencies":[{"full_name":"openssl@3"},{"full_name":"glib"}],"about":"Wayland Tablet Protocol"}"#; #expect(try await text(list, "b.json") == list)
        let log = "RBProcessStateChange: RBProcess, RBProcessState, RBConcreteTarget, RBPrewarmManager\n"; #expect(try await text(log, "b.txt") == log)
        #expect(try await values("{\"full_name\":\"Henrike Obermoser\"}", "c.json", .person) == ["Henrike Obermoser"])
        #expect(Set(try await values("Kind,Parent,Trainer\nMila,Henrike Obermoser,Jonas Falk\nBen,Wibke Thalmann,Jonas Falk\n", "a.csv", .person)) == ["Mila", "Ben", "Henrike Obermoser", "Wibke Thalmann", "Jonas Falk"])
        #expect(Set(try await values("Mandant: Obermoser\nKind: Mila Thalmann\nParent: Base layout\nOfficer: Sgt. T. Delacroix\n", "a.txt", .person)) == ["Obermoser", "Mila Thalmann", "T. Delacroix"])
    }
    /// "Person" covered only the face when no body was found, and said nothing.
    @Test func aPersonIsMoreThanAFace() {
        let face = Quad(CGRect(x: 0.4, y: 0.2, width: 0.1, height: 0.1)), q = Cover.quad(face: face, eyes: nil, person: nil, category: .face, .person)!.bounds
        #expect(q.contains(face.bounds.insetBy(dx: -0.05, dy: -0.05)) && q.maxY > 0.6 && q.minX > 0.2 && q.maxX < 0.7); let low = Cover.quad(face: Quad(CGRect(x: 0.9, y: 0.8, width: 0.1, height: 0.15)), eyes: nil, person: nil, category: .face, .person)!.bounds; #expect(low.maxX <= 1 && low.maxY <= 1)
    }
    /// Vision reads a sideways page as it is, but leaves lines out.
    @Test(arguments: [CGImagePropertyOrientation.up, .right, .left, .down]) func lettersInEveryDirection(_ o: CGImagePropertyOrientation) async throws {
        let r = try await anonymize(ImageFile.plainPNG(page(turned: o)), "a.png"), v = r.job.findings.map(\.value).joined(separator: "\n")
        for s in ["Clara Lindemann", "Birkenweg 14a", "79104 Freiburg", "KD-904512", "1EMH0012948573", "Matthias Brenner"] { #expect(v.contains(s), "\(s) with direction \(o.rawValue)") }; #expect(!r.job.findings.contains { ["Mit", "Vit", "Frau", "Dr."].contains($0.value) })
    }
    private func files(_ make: (URL) throws -> Void) throws -> URL { let u = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); try make(u); return u }
    /// On a very busy Mac the text recognition fails. A letter then counted as "nothing private found".
    @Test func aRecognitionThatFailsIsAskedAgain() async throws {
        let r = try await Recognition.$fault.withValue(.init { $0 < Recognition.pauses.count - 1 }) { try await anonymize(ImageFile.plainPNG(page(turned: .up)), "a.png") }
        #expect(r.job.findings.contains { $0.value.contains("Lindemann") }); #expect(r.result.isClean)
    }
    @Test func notLookingIsNeverNothingFound() async throws {
        let picture = ImageFile.plainPNG(page(turned: .up)), always: @Sendable (Int) -> Bool = { _ in true }; let folder = try files { u in try picture.write(to: u.appendingPathComponent("a.png")); try Data("Mail: ziva@quenfell.test".utf8).write(to: u.appendingPathComponent("b.txt")) }; defer { try? FileManager.default.removeItem(at: folder) }
        var o = Options(); o.usesLanguageModel = false; let options = o
        await #expect(throws: AnonymizerError.notSeen("a.png")) { try await Recognition.$fault.withValue(.init(fails: always)) { try await Job(urls: [folder.appendingPathComponent("a.png")], options: options).read() } }
        // In a folder only this one file is left out, and the list says so.
        let job = Job(urls: [folder], options: options); try await Recognition.$fault.withValue(.init(fails: always)) { try await job.read() }; await job.find()
        #expect(job.notes.contains { $0.hasPrefix("a.png: ") })
        // A copy that nobody could read again doesn't count as checked.
        let one = Job(urls: [folder.appendingPathComponent("a.png")], options: options); try await one.read(); await one.find(); let r = try await Recognition.$fault.withValue(.init(fails: always)) { try await one.save() }
        #expect(!r.checked && !r.isClean)
    }
    @Test func aPDFSaysNothingAboutToday() async throws {
        let d = NSMutableData(); var box = CGRect(x: 0, y: 0, width: 800, height: 600); let c = CGContext(consumer: CGDataConsumer(data: d)!, mediaBox: &box, [kCGPDFContextAuthor: "Ziva Quenfell"] as CFDictionary)!; c.beginPDFPage(nil); draw(c, 600); c.endPDFPage(); c.closePDF()
        let out = try await anonymize(d as Data, "a.pdf").data, p = try #require(PDFDocument(data: out)), raw = String(decoding: out, as: UTF8.self), text = p.string ?? ""
        #expect(!raw.contains("Quartz") && !raw.contains("D:\(Calendar.current.component(.year, from: Date()))")); #expect(p.documentAttributes?[PDFDocumentAttribute.authorAttribute] == nil)
        for s in ["Lindemann", "904512", "Brenner", "Birkenweg"] { #expect(!text.contains(s)) }; #expect(text.contains("Kundennummer"))
    }
}
