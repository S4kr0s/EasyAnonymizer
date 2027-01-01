import CArchive
import Foundation

/// ZIP, TAR, GZ, 7z, RAR and friends: every file inside is anonymized like a file of its own.
final class ArchiveFile: OpenFile, @unchecked Sendable {
    private struct Item { var path: String; var isFolder: Bool; var mode: UInt32; var child: Int? }
    private var items: [Item] = []
    private enum Pack { case zip, tar(filter: String?), single(filter: String), cabinet }
    private var pack = Pack.zip
    private var originalExtension = ""

    init(zip: ZipArchive, name: String) throws {
        super.init(); var unread: [String] = []
        for e in zip.entries where !e.name.hasPrefix("__MACOSX/") && !e.name.hasSuffix(".DS_Store") {
            do { add(e.name, folder: e.isFolder, mode: e.external >> 16, e.isFolder ? nil : try zip.data(of: e)) }
            catch AnonymizerError.unreadable { unread.append(e.name) }
        }
        guard !unread.isEmpty else { return }; guard !children.isEmpty else { throw AnonymizerError.unreadable(name) }
        notes.append(L("Not readable and left out of the copy: ", "Nicht lesbar und in der Kopie weggelassen: ") + unread.prefix(5).joined(separator: ", ") + (unread.count > 5 ? " …" : "")); coverage = .partial
    }

    /// Everything else goes through the libarchive built into macOS. Returns nil when it isn't an archive after all.
    init?(library data: Data, name: String) throws {
        super.init(); originalExtension = (name as NSString).pathExtension.lowercased()
        guard let a = archive_read_new() else { return nil }; defer { archive_read_free(a) }
        archive_read_support_filter_all(a); archive_read_support_format_all(a); archive_read_support_format_raw(a)
        let ok = data.withUnsafeBytes { p -> Bool in
            guard archive_read_open_memory(a, p.baseAddress, p.count) == EA_ARCHIVE_OK else { return false }
            var entry: OpaquePointer?, total = 0
            while true {
                let r = archive_read_next_header(a, &entry); if r == EA_ARCHIVE_EOF { break }
                guard r == EA_ARCHIVE_OK || r == EA_ARCHIVE_WARN, let entry else { return !items.isEmpty }
                if archive_entry_is_encrypted(entry) != 0 { notes.append("locked"); return true }
                let format = archive_format_name(a).map { String(cString: $0) } ?? ""
                var path = (archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry)).map { String(cString: $0) } ?? "file"
                let isFolder = archive_entry_filetype(entry) & 0o170000 == 0o040000
                var out = Data(), buffer = [UInt8](repeating: 0, count: 1 << 16)
                while !isFolder { let n = archive_read_data(a, &buffer, buffer.count); if n <= 0 { break }; out.append(contentsOf: buffer[0..<n]); total += n; if total > 6_000_000_000 { return false } }
                if format == "raw" {
                    // One compressed file: "log.txt.gz" holds "log.txt".
                    path = (name as NSString).deletingPathExtension; if (path as NSString).pathExtension.isEmpty { path += ".txt" }
                    guard out != data else { return false }
                    pack = .single(filter: ["gz": "gzip", "bz2": "bzip2", "xz": "xz", "zst": "zstd", "lz4": "lz4", "z": "compress", "lzma": "lzma"][originalExtension] ?? "gzip")
                }
                add(path, folder: isFolder, mode: UInt32(archive_entry_perm(entry)), isFolder ? nil : out)
            }
            return true
        }
        guard ok, !items.isEmpty || !notes.isEmpty else { return nil }
        if !notes.isEmpty { throw AnonymizerError.locked(name) }
        if case .single = pack { return }
        switch originalExtension {
        case "tar": pack = .tar(filter: nil)
        case "gz", "tgz": pack = .tar(filter: "gzip")
        case "bz2", "tbz": pack = .tar(filter: "bzip2")
        case "xz", "txz": pack = .tar(filter: "xz")
        case "cab", "onepkg": pack = .cabinet
        default: pack = .zip; notes.append(L("The copy is a ZIP archive.", "Die Kopie ist ein ZIP-Archiv."))
        }
    }

    private func add(_ path: String, folder: Bool, mode: UInt32, _ data: Data?) {
        // Paths that climb out of the archive are cut back.
        let clean = path.split(separator: "/").filter { $0 != ".." && $0 != "." }.joined(separator: "/"); guard !clean.isEmpty else { return }
        var child: Int?
        if let data { child = children.count; var c = ChildFile(name: clean, data: data); c.keepsFormat = false; children.append(c) }
        items.append(Item(path: clean, isFolder: folder, mode: mode, child: child))
    }

    /// Folders without a file have a name too. The names of all others come from their files.
    override func analyze(_ context: ReadContext) async throws {
        try await super.analyze(context); let files = items.filter { !$0.isFolder }.map(\.path)
        for (i, f) in items.enumerated() where f.isFolder && !files.contains(where: { $0.hasPrefix(f.path + "/") }) { emptyFolders[i] = units.count; units.append(TextUnit(f.path, role: .fileName, flow: -1)) }
    }
    private var emptyFolders: [Int: Int] = [:]
    override func location(unit: Int) -> String? { L("Name of a folder", "Name eines Ordners") }

    override func write(_ edits: Edits) async throws -> FileOutput {
        var used: Set<String> = [], folders: [String: String] = [:]
        // Renamed folders keep their files together.
        func renamed(_ path: String, child: Int?) -> String { child.flatMap { edits.childNames[$0] } ?? folders[path] ?? path }
        for (i, item) in items.enumerated() where item.isFolder == false { if let c = item.child, let new = edits.childNames[c] { let a = item.path.split(separator: "/"), b = new.split(separator: "/"); for k in 1..<max(a.count, 1) where k < b.count { folders[a.prefix(k).joined(separator: "/")] = b.prefix(k).joined(separator: "/") } }; _ = i }
        var files: [(String, Data?, UInt32)] = []
        for (i, item) in items.enumerated() {
            var path = renamed(item.path, child: item.child), body: Data?
            if let u = emptyFolders[i], let list = edits.texts[u], !list.isEmpty {
                let m = NSMutableString(string: item.path); for e in list.sorted(by: { $0.range.location > $1.range.location }) { m.replaceCharacters(in: e.range, with: e.replacement) }; path = m as String
            }
            if let c = item.child {
                body = try edits.children[c]?.data() ?? children[c].data
                if let e = edits.children[c]?.newExtension { path = (path as NSString).deletingPathExtension + "." + e }
            }
            var unique = path, n = 2; while used.contains(unique.lowercased()) { unique = "\((path as NSString).deletingPathExtension) \(n).\((path as NSString).pathExtension)"; n += 1 }
            used.insert(unique.lowercased()); files.append((unique, body, item.mode))
        }
        switch pack {
        case .zip:
            var z = ZipArchive.Writer()
            for (p, d, m) in files { if let d { z.add(p, d, store: p == "mimetype", external: m << 16) } else { z.add(p + "/", Data(), store: true, external: m << 16 | 0x10) } }
            return FileOutput(z.finish(), newExtension: originalExtension.isEmpty ? nil : "zip")
        case .tar(let filter): return FileOutput(try Self.tar(files, format: "ustar", filter: filter))
        case .single(let filter): return FileOutput(try Self.tar(files, format: "raw", filter: filter))
        case .cabinet: return FileOutput(Self.cabinet(files.compactMap { f in f.1.map { (f.0, $0) } }))
        }
    }

    private static func tar(_ files: [(String, Data?, UInt32)], format: String, filter: String?) throws -> Data {
        guard let a = archive_write_new() else { throw AnonymizerError.unreadable("tar") }; defer { archive_write_free(a) }
        if let filter { archive_write_add_filter_by_name(a, filter) }
        archive_write_set_format_by_name(a, format == "raw" ? "raw" : "pax")
        var buffer = [UInt8](repeating: 0, count: files.reduce(1 << 20) { $0 + ($1.1?.count ?? 0) * 11 / 10 + 4096 }), used = 0
        let ok = buffer.withUnsafeMutableBytes { p -> Bool in
            guard archive_write_open_memory(a, p.baseAddress, p.count, &used) == EA_ARCHIVE_OK else { return false }
            for (path, data, mode) in files {
                guard let e = archive_entry_new() else { return false }; defer { archive_entry_free(e) }
                archive_entry_set_pathname_utf8(e, path); archive_entry_set_size(e, Int64(data?.count ?? 0)); archive_entry_set_filetype(e, data == nil ? 0o040000 : 0o100000)
                archive_entry_set_perm(e, UInt16(truncatingIfNeeded: mode & 0o777 == 0 ? (data == nil ? 0o755 : 0o644) : mode & 0o777)); archive_entry_set_mtime(e, 0, 0)
                guard archive_write_header(a, e) == EA_ARCHIVE_OK else { return false }
                if let data, !data.isEmpty { guard data.withUnsafeBytes({ archive_write_data(a, $0.baseAddress, $0.count) }) >= 0 else { return false } }
            }
            return archive_write_close(a) == EA_ARCHIVE_OK
        }
        guard ok else { throw AnonymizerError.unreadable("tar") }
        return Data(buffer[0..<used])
    }

    /// OneNote packages are cabinet files. Written without compression, which every reader accepts.
    static func cabinet(_ files: [(String, Data)]) -> Data {
        func le16(_ v: Int) -> Data { Data([UInt8(v & 255), UInt8(v >> 8 & 255)]) }; func le32(_ v: Int) -> Data { le16(v & 0xFFFF) + le16(v >> 16 & 0xFFFF) }
        let body = files.reduce(into: Data()) { $0 += $1.1 }; var blocks = Data(), blockCount = 0, at = 0
        while at < body.count { let part = body[at..<min(at + 32768, body.count)]; blocks += le32(0) + le16(part.count) + le16(part.count) + part; blockCount += 1; at += 32768 }
        var table = Data(), offset = 0
        for (name, d) in files { let n = Data(name.replacingOccurrences(of: "/", with: "\\").utf8); table += le32(d.count) + le32(offset) + le16(0) + le16(0x21) + le16(0) + le16(n.allSatisfy { $0 < 128 } ? 0x20 : 0xA0) + n + Data([0]); offset += d.count }
        let filesAt = 36 + 8, dataAt = filesAt + table.count
        var head = Data("MSCF".utf8); for v in [0, dataAt + blocks.count, 0, filesAt, 0] { head += le32(v) }
        head += Data([3, 1]); for v in [1, files.count, 0, 0, 0] { head += le16(v) }
        head += le32(dataAt); head += le16(blockCount); head += le16(0)
        return head + table + blocks
    }
}
