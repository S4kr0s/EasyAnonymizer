import AnonymizerCore
import Foundation

// anonymize [options] file …
// Same engine as the app, for scripts and for the leak test.
var options = Options(), files: [URL] = [], target: URL?, listsOnly = false, asJSON = false, showsText = false, showsPlaces = false
var arguments = Array(CommandLine.arguments.dropFirst())
func usage() -> Never {
    print("""
    Usage: anonymize [options] <file or folder> …
      --wish "<text>"         what to hide or keep, in plain words
      --style standIns|labels|blackout
      --faces eyes|face|person
      --hide <word>           always hide this (can be repeated)
      --keep <word>           never hide this (can be repeated)
      --all                   also dates and amounts of money
      --no-model              built-in rules only, without Apple Intelligence
      --to <folder>           where the copies go (default: next to the original)
      --list                  only show what would be hidden
      --text                  show the text as the app reads it
      --where                 show where each find is and which rule found it
      --json                  machine-readable output
    """); exit(2)
}
func value() -> String { guard !arguments.isEmpty else { usage() }; return arguments.removeFirst() }
while !arguments.isEmpty {
    let a = arguments.removeFirst()
    switch a {
    case "--wish": options.instruction = value()
    case "--style": guard let s = Style(rawValue: value()) else { usage() }; options.style = s
    case "--faces": guard let f = FaceCover(rawValue: value()) else { usage() }; options.faceCover = f
    case "--hide": options.alwaysHide.append(value())
    case "--keep": options.neverHide.append(value())
    case "--all": options.categories = Set(Category.allCases)
    case "--no-model": options.usesLanguageModel = false
    case "--to": target = URL(fileURLWithPath: value(), isDirectory: true); try? FileManager.default.createDirectory(at: target!, withIntermediateDirectories: true)
    case "--list": listsOnly = true
    case "--json": asJSON = true
    case "--text": showsText = true
    case "--where": showsPlaces = true
    case "-h", "--help": usage()
    default: if a.hasPrefix("--") { usage() }; files.append(URL(fileURLWithPath: a))
    }
}
guard !files.isEmpty else { usage() }

/// A function, so the job and its folder are gone before the program ends.
@MainActor func work() async -> Int32 {
    do {
        let job = Job(urls: files, options: options), start = Date()
        try await job.read(); let read = Date(); await job.find(); let found = Date()
        var report: [String: Any] = ["findings": job.findings.map { ["category": $0.category.rawValue, "value": $0.value, "count": $0.count, "on": $0.isOn, "unsure": $0.isUnsure] as [String: Any] }, "notes": job.notes, "coverage": "\(job.coverage)"]
        if showsText { for n in job.nodes { print("## \(n.name)"); for (i, u) in n.file.units.enumerated() { print("\(i) [\(u.role)\(u.key.map { " \($0)" } ?? "")] \(u.text)") } } }
        if !asJSON {
            if showsPlaces { for f in job.findings where f.category != .metadata { for o in f.occurrences.sorted(by: { $0.rank > $1.rank }).prefix(1) { if case .text(let u, let r) = o.place, o.file < job.nodes.count { let n = job.nodes[o.file], t = n.file.units[u]; print("  \(f.category.rawValue)|\(f.value.prefix(50))|×\(f.count)|\(f.source) \(o.rank)|\(n.name):\(u + 1)|\(t.role)\(t.key.map { " " + $0 } ?? "")|\((t.text as NSString).substring(with: NSRange(location: max(0, r.location - 30), length: min((t.text as NSString).length, r.location + r.length + 30) - max(0, r.location - 30))))") } } } }
            for f in job.findings { print("\(f.isOn ? "✓" : " ") \(f.category.rawValue.padding(toLength: 13, withPad: " ", startingAt: 0)) \(f.value.prefix(100))  ×\(f.count)\(f.isUnsure ? "  ?" : "")") }
            for n in job.notes { print("  \(n)") }
        }
        if !listsOnly {
            let r = try await job.save(to: target)
            report["outputs"] = r.urls.map(\.path); report["leftovers"] = r.leftovers.map { "\($0.value) in \($0.file)" }; report["checked"] = r.checked
            if !asJSON {
                for u in r.urls { print("→ \(u.path)") }
                print(r.leftovers.isEmpty ? (r.checked ? "Checked: nothing left." : "Could not be checked.") : "STILL THERE: " + r.leftovers.map { "“\($0.value)” in \($0.file)" }.joined(separator: ", "))
            }
            report["seconds"] = Date().timeIntervalSince(start)
            if !r.leftovers.isEmpty { if asJSON { print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self)) }; return 3 }
        }
        if asJSON { print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self)) }
        else { FileHandle.standardError.write(Data(String(format: "read %.1f s, find %.1f s, total %.1f s\n", read.timeIntervalSince(start), found.timeIntervalSince(read), Date().timeIntervalSince(start)).utf8)) }
    } catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); return 1 }
    return 0
}
exit(await work())
