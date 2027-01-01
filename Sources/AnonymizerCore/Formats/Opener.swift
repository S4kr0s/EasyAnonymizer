import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Picks the reader for a file: first by what the bytes say, then by the name.
enum Opener {
    static func open(data: Data, url: URL?, name: String, context: ReadContext) async throws -> OpenFile {
        let ext = (name as NSString).pathExtension.lowercased(), b = [UInt8](data.prefix(4096))
        guard !data.isEmpty else { return EmptyFile() }
        if b.starts("%PDF", at: 0) || ext == "pdf" && data.range(of: Data("%PDF".utf8), in: 0..<min(1024, data.count)) != nil { return try PDFFile(data, name: name) }
        if b.starts("{\\rtf", at: 0) { return RTFFile(data) }
        if b.starts(with: [0x50, 0x4B, 0x03, 0x04]) || b.starts(with: [0x50, 0x4B, 0x05, 0x06]) { return try openZip(data, name: name, ext: ext) }
        if b.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) { return try openCompound(data, name: name, ext: ext) }
        if b.starts("SQLite format 3", at: 0) { return try SQLiteFile(data, name: name, context: context, url: url) }
        if b.starts("bplist0", at: 0) { return try PropertyListFile(data, name: name) }
        if b.starts(with: BinaryFile.oneNoteMagic) || ext == "one" || ext == "onetoc2" { return try BinaryFile(data, kind: .oneNote) }
        if isMedia(b, ext: ext) { return try await MediaFile(data: url == nil ? data : nil, url: url, name: name, context: context) }
        if isImage(data, ext: ext) { return try ImageFile(data, name: name) }
        if ["gz", "tgz", "bz2", "tbz", "xz", "txz", "7z", "rar", "tar", "cab", "onepkg", "zst", "lz4", "lzma", "cpio", "iso", "xar", "pkg", "z"].contains(ext) || b.starts(with: [0x1F, 0x8B]) || b.starts(with: [0x42, 0x5A, 0x68]) || b.starts(with: [0xFD, 0x37, 0x7A, 0x58, 0x5A]) || b.starts(with: [0x37, 0x7A, 0xBC, 0xAF]) || b.starts("Rar!", at: 0) || b.starts("MSCF", at: 0) || (b.count > 262 && b.starts("ustar", at: 257)) {
            if let archive = try ArchiveFile(library: data, name: name) { return archive }
        }
        if let buffer = TextBuffer(data) {
            let file = text(buffer, ext: ext, name: name)
            file.isSource = file is PlainTextFile && codeExtensions.contains(ext) && !["log", "crash", "ips", "trace", "diff", "patch"].contains(ext)
            file.isStyle = ["css", "scss", "sass", "less"].contains(ext)
            file.isLock = Doubts.isLockFile(name); file.isProgram = file.isSource || file.isLock || Doubts.isProjectFile(name) || file is KeyValueFile; return file
        }
        return try BinaryFile(data, kind: .unknown)
    }

    private static let codeExtensions: Set<String> = ["swift", "m", "mm", "h", "hpp", "c", "cc", "cpp", "cxx", "cs", "java", "kt", "kts", "scala", "go", "rs", "py", "pyw", "rb", "php", "pl", "pm", "lua", "r", "jl", "js", "mjs", "cjs", "jsx", "ts", "tsx", "vue", "svelte", "sh", "bash", "zsh", "fish", "ps1", "psm1", "bat", "cmd", "asm", "s", "dart", "ex", "exs", "erl", "hs", "clj", "fs", "fsx", "vb", "vbs", "bas", "groovy", "gradle", "css", "scss", "sass", "less", "log", "diff", "patch", "dockerfile", "makefile", "mk", "cmake", "tf", "hcl", "proto", "graphql", "gql", "sol", "zig", "nim", "v", "prisma", "astro", "ejs", "hbs", "twig", "gd", "pyi", "nix", "bicep", "ino", "glsl", "hlsl", "metal", "shader", "unity", "prefab", "awk", "ahk", "applescript", "crash", "ips", "trace", "out", "err"]
    private static let keyValueExtensions: Set<String> = ["yaml", "yml", "ini", "env", "toml", "conf", "cfg", "config", "properties", "strings", "desktop", "reg", "editorconfig", "gitconfig", "npmrc", "pypirc", "netrc", "service", "inf", "url", "local", "production", "development", "ovpn"]

    static func text(_ buffer: TextBuffer, ext: String, name: String) -> OpenFile {
        let b = buffer.bytes, head = buffer.string(0..<min(b.count, 2000)), lower = head.lowercased(), base = name.lowercased()
        let trimmed = lower.trimmingCharacters(in: .whitespacesAndNewlines)
        switch ext {
        case "json", "jsonl", "ndjson", "geojson", "topojson", "ipynb", "har", "jsonc", "json5", "webmanifest", "map", "avsc", "gltf", "excalidraw", "code-workspace": return JSONFile(buffer)
        case "eml", "mht", "mhtml", "emlx", "mbox", "mbx": return MailFile(buffer, ext: ext)
        case "vcf", "vcard", "ics", "ical", "ifb", "ldif", "ldf": return CardFile(buffer)
        case "sql", "psql", "ddl", "dml", "dump": return SQLFile(buffer)
        case "html", "htm", "xhtml", "shtml", "xht": return MarkupFile(buffer, rules: .html)
        case "csv", "tsv", "tab", "psv": if let d = DelimitedFile.delimiter(for: buffer, ext: ext) { return DelimitedFile(buffer, delimiter: d) }
        case "md", "markdown", "txt", "text", "rst", "adoc", "tex", "org", "srt", "vtt", "lrc", "nfo", "rmd", "mdx", "": break
        default: break
        }
        if trimmed.hasPrefix("<!doctype html") || trimmed.hasPrefix("<html") { return MarkupFile(buffer, rules: .html) }
        if trimmed.hasPrefix("<?xml") || ["xml", "svg", "gpx", "kml", "tcx", "plist", "xsd", "xsl", "xslt", "rss", "atom", "xaml", "resx", "csproj", "vcxproj", "nuspec", "pom", "wsdl", "dae", "x3d", "storyboard", "xib", "opml", "xmp", "rdf", "owl", "musicxml", "fb2", "drawio", "tmx", "xlf", "xliff", "config", "manifest", "mobileconfig", "webloc", "ttml", "gexf", "graphml", "camt", "pain", "ofx"].contains(ext) && trimmed.hasPrefix("<") { return MarkupFile(buffer, rules: ext == "svg" ? .svg : trimmed.contains("http://developer.apple.com/namespaces/sf") ? .iWork : .xml) }
        if JSONFile.looksLikeJSON(b), (try? JSONSerialization.jsonObject(with: Data(b), options: [.fragmentsAllowed])) != nil { return JSONFile(buffer) }
        if trimmed.hasPrefix("begin:v") { return CardFile(buffer) }
        if ext.isEmpty || ext == "txt", trimmed.hasPrefix("from ") || trimmed.hasPrefix("received:") || trimmed.hasPrefix("return-path:") || trimmed.hasPrefix("mime-version:") || trimmed.hasPrefix("delivered-to:") { return MailFile(buffer, ext: ext) }
        if keyValueExtensions.contains(ext) || base.hasPrefix(".env") || base == ".gitconfig" || base == ".npmrc" || base == ".netrc" { return KeyValueFile(buffer) }
        let isCode = codeExtensions.contains(ext) || ["dockerfile", "makefile", "gemfile", "rakefile", "podfile", "vagrantfile", "jenkinsfile", "procfile", "caddyfile", "brewfile", "fastfile", "justfile"].contains(base) || head.hasPrefix("#!")
        if ext == "txt" || ext == "dat" || ext.isEmpty, !isCode, let d = DelimitedFile.delimiter(for: buffer, ext: ext), d == 0x09 || d == 0x3B || d == 0x7C, looksTabular(head, d) { return DelimitedFile(buffer, delimiter: d) }
        return PlainTextFile(buffer, isCode: isCode)
    }
    private static func looksTabular(_ head: String, _ d: UInt8) -> Bool {
        let c = Character(UnicodeScalar(d)), lines = head.split(whereSeparator: \.isNewline).dropLast().prefix(12); guard lines.count >= 3 else { return false }
        let counts = Set(lines.map { $0.filter { $0 == c }.count }); return counts.count == 1 && counts.first! >= 2
    }

    static func isImage(_ data: Data, ext: String) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String?, let t = UTType(type), t.conforms(to: .image), !t.conforms(to: .svg) else { return false }
        return CGImageSourceGetCount(source) > 0
    }
    static func isMedia(_ b: [UInt8], ext: String) -> Bool {
        if b.count > 12, b.starts("ftyp", at: 4) { let brand = String(decoding: b[8..<12], as: UTF8.self); return !["heic", "heix", "mif1", "msf1", "avif", "avis", "hevc", "heim", "heis"].contains(brand) }
        if b.count > 12, b.starts("RIFF", at: 0), b.starts("WAVE", at: 8) || b.starts("AVI ", at: 8) { return true }
        if b.starts("ID3", at: 0) || b.starts("fLaC", at: 0) || b.starts("OggS", at: 0) || b.starts("caff", at: 0) || b.starts("FORM", at: 0) && b.starts("AIF", at: 8) { return true }
        if b.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) { return true }     // Matroska, WebM
        return ["mp4", "m4v", "mov", "qt", "3gp", "3g2", "mp3", "m4a", "m4b", "aac", "aif", "aiff", "caf", "wav", "flac", "avi", "mkv", "webm", "mpg", "mpeg", "ts", "mts", "wmv", "ogg", "opus"].contains(ext) && b.contains(0)
    }

    private static func openZip(_ data: Data, name: String, ext: String) throws -> OpenFile {
        let zip = try ZipArchive(data, name: name)
        if zip.entries.contains(where: { $0.isEncrypted || $0.method > 1000 }) { throw AnonymizerError.locked(name) }
        let names = Set(zip.entries.map(\.name))
        if names.contains("[Content_Types].xml") { return try OfficeFile(office: zip, name: name) }
        if let mime = zip.entries.first(where: { $0.name == "mimetype" }).flatMap({ try? zip.data(of: $0) }).map({ String(decoding: $0, as: UTF8.self) }), mime.hasPrefix("application/vnd.oasis.opendocument") || mime.hasPrefix("application/vnd.sun.xml") { return try OpenDocumentFile(document: zip, name: name) }
        if names.contains(where: { [".iwpv2", ".iwpv", ".iwph"].contains(where: $0.hasSuffix) }) { throw AnonymizerError.locked(name) }
        if names.contains(where: { $0.hasSuffix(".iwa") }) || names.contains("Index.zip") { return try IWorkFile(zip, name: name) }
        return try ArchiveFile(zip: zip, name: name)
    }

    private static func openCompound(_ data: Data, name: String, ext: String) throws -> OpenFile {
        let file = try CompoundFile(data, name: name)
        if file.streams.contains(where: { $0.name == "EncryptedPackage" || $0.name.hasSuffix("DRMContent") }) { throw AnonymizerError.locked(name) }
        if ext == "msg" || file.streams.contains(where: { $0.name.hasPrefix("__substg1.0_") }) { return try MailFile.outlook(file, name: name) }
        return try BinaryFile(data, kind: .compound(file), name: name)
    }
}

final class EmptyFile: OpenFile, @unchecked Sendable { override func write(_ edits: Edits) async throws -> FileOutput { FileOutput(Data()) } }
