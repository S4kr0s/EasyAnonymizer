import Foundation

/// What the Finder menu hands to the app: a small file in the shared folder and a link that names it.
public struct Request: Codable, Sendable, Equatable {
    public static let scheme = "easyanonymizer", group = "J82ZL7RLSF.de.sakros.EasyAnonymizer"
    public var paths: [String], quick: Bool
    public init(paths: [String], quick: Bool) { self.paths = paths; self.quick = quick }

    public static var folder: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("requests", isDirectory: true) }
    /// Writes the request and returns the link that opens it.
    public func leave(in folder: URL? = Request.folder) -> URL? {
        guard let folder else { return nil }; let id = UUID().uuidString
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try JSONEncoder().encode(self).write(to: folder.appendingPathComponent(id + ".json"), options: .atomic) } catch { return nil }
        return URL(string: "\(Self.scheme)://request/\(id)")
    }
    /// Reads a request once and removes it. Links from elsewhere name no file here and do nothing.
    public static func take(_ link: URL, in folder: URL? = Request.folder) -> Request? {
        guard let folder, link.scheme == scheme, link.host() == "request", let id = UUID(uuidString: link.lastPathComponent) else { return nil }
        let u = folder.appendingPathComponent(id.uuidString + ".json"); defer { try? FileManager.default.removeItem(at: u) }
        return (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(Request.self, from: $0) }
    }
}
