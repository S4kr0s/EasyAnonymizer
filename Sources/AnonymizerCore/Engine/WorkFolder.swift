import Foundation

/// Folders for unpacked files and previews. They hold private data, so none may outlive its job.
public enum WorkFolder {
    static let prefix = "EasyAnonymizer-"
    public static func make() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); return u
    }
    /// For the start and end of the app: quitting or a crash releases no job. Only in the sandbox, where the temporary folder belongs to the app alone.
    public static func removeAll() {
        if ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil { removeAll(in: FileManager.default.temporaryDirectory) }
    }
    static func removeAll(in folder: URL) {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent.hasPrefix(prefix) { try? fm.removeItem(at: u) }
    }
}
