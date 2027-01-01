import Cocoa
import FinderRequest
import FinderSync
import os

private let log = Logger(subsystem: "de.sakros.EasyAnonymizer", category: "finder")

/// Two entries in Finder's right-click menu. It never opens the files; it only tells the app which ones were chosen.
@objc(EasyAnonymizerFinderSync)
final class FinderSync: FIFinderSync {
    override init() {
        super.init(); watch()
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] { NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.watch() } }
    }

    /// The menu appears in these folders and everything below them. For other drives their top folders are named one by one:
    /// naming a drive itself would put this app's icon on it in the sidebar.
    private func watch() {
        var folders: Set<URL> = [URL(fileURLWithPath: "/", isDirectory: true)]
        for v in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [] where v.path != "/" {
            let inside = (try? FileManager.default.contentsOfDirectory(at: v, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            folders.formUnion(inside.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true })
        }
        FIFinderSyncController.default().directoryURLs = folders
    }

    private static let isGerman = (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("de")

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        guard kind == .contextualMenuForItems, let items = FIFinderSyncController.default().selectedItemURLs(), !items.isEmpty else { return nil }
        let menu = NSMenu(title: "")
        for (tag, title, symbol) in [(0, Self.isGerman ? "Anonymisieren …" : "Anonymize…", "eye"), (1, Self.isGerman ? "Sofort anonymisieren" : "Anonymize Now", "bolt")] {
            let i = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: ""); i.tag = tag; i.target = self; i.image = Self.symbol(symbol); menu.addItem(i)
        }
        return menu
    }

    @objc private func run(_ sender: NSMenuItem) {
        let paths = (FIFinderSyncController.default().selectedItemURLs() ?? []).map(\.path); guard !paths.isEmpty else { return }
        guard let link = Request(paths: paths, quick: sender.tag == 1).leave() else { log.error("The request could not be written"); return }
        NSWorkspace.shared.open(link, configuration: NSWorkspace.OpenConfiguration()) { _, error in if let error { log.error("The app did not take the request: \(error.localizedDescription, privacy: .public)") } }
    }

    /// Finder copies the menu and ignores template images, so the symbol is drawn in the text colour of the current look.
    private static func symbol(_ name: String) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular)) else { return nil }
        let isDark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, size = base.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size; NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep); let r = NSRect(origin: .zero, size: size)
        base.draw(in: r); (isDark ? NSColor(white: 1, alpha: 0.88) : NSColor(white: 0, alpha: 0.8)).set(); r.fill(using: .sourceAtop); NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size); image.addRepresentation(rep); return image
    }
}
