import AnonymizerCore
import AppKit
import EasyKit
import EasyUpdater
import FinderRequest
import SwiftUI

struct RootView: View {
    @ObservedObject var session: Session
    var body: some View {
        Group {
            switch session.phase {
            case .drop: DropView(session: session)
            case .working: WorkView(session: session)
            case .review: ReviewView(session: session)
            case .done: DoneView(session: session)
            case .failed(let m, let again): FailedView(session: session, message: m, again: again)
            }
        }.background(EasyTokens.surfaceWindow).tint(EasyTokens.accent)
    }
}

/// One window per job, so a second right click doesn't disturb the first review.
@MainActor final class JobWindow: NSObject, NSWindowDelegate {
    let session: Session, window: NSWindow
    var onClose: () -> Void = {}
    static let small = NSSize(width: 640, height: 480), large = NSSize(width: 1120, height: 740)

    init(settings: Settings) {
        session = Session(settings: settings)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.small), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        super.init(); window.title = "EasyAnonymizer"; window.titlebarAppearsTransparent = true; window.backgroundColor = NSColor(EasyTokens.surfaceWindow); window.isReleasedWhenClosed = false; window.tabbingMode = .disallowed; window.delegate = self
        let host = NSHostingView(rootView: RootView(session: session)); host.sizingOptions = []; window.contentView = host; window.contentMinSize = NSSize(width: 520, height: 400); window.setContentSize(Self.small); window.center()
        // The window grows before the review is drawn, or the review is cut off. It must not grow while the phase changes: macOS 15 then draws the old phase and stops.
        session.willShow = { [weak self] p in if p == .review { self?.fit(p) }; DispatchQueue.main.async { self?.fit(p) } }
    }
    /// The review needs room; everything else is small.
    private func fit(_ p: Session.Phase) {
        window.title = session.title; let now = window.contentRect(forFrameRect: window.frame).size
        if p == .review { window.contentMinSize = NSSize(width: 860, height: 520); if now.width < 860 || now.height < 560 { resize(Self.large) } }
        else { window.contentMinSize = NSSize(width: 520, height: 400); if p == .drop, now == Self.large { resize(Self.small) } }
    }
    private func resize(_ s: NSSize) {
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? .infinite, size = window.frameRect(forContentRect: NSRect(origin: .zero, size: s)).size, w = min(size.width, screen.width), h = min(size.height, screen.height), old = window.frame
        let x = min(max(old.midX - w / 2, screen.minX), screen.maxX - w), y = min(max(old.midY - h / 2, screen.minY), screen.maxY - h); window.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true, animate: s != Self.large && window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
    func windowWillClose(_ n: Notification) { session.reset(); onClose() }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = Settings(), updater = AppUpdater()
    private var windows: [JobWindow] = []
    private var settingsWindow: NSWindow?

    /// Files left by a crash go before the first request comes in.
    func applicationWillFinishLaunching(_ n: Notification) { WorkFolder.removeAll(); NSApp.mainMenu = makeMenu() }
    func applicationWillTerminate(_ n: Notification) { WorkFolder.removeAll() }
    func applicationDidFinishLaunching(_ n: Notification) {
        Warmup.start()
        // A request from Finder or an opened file brings its own window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if self.windows.isEmpty { self.newWindow() } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { if !v { newWindow() }; return true }
    func applicationSupportsSecureRestorableState(_ a: NSApplication) -> Bool { true }

    func application(_ a: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL); if !files.isEmpty { open(files, quick: false) }
        for u in urls where u.scheme == Request.scheme { if let r = Request.take(u) { open(r.paths.map { URL(fileURLWithPath: $0) }, quick: r.quick) } }
    }
    private func open(_ urls: [URL], quick: Bool) {
        // An empty window is used first.
        let w = windows.first { $0.session.phase == .drop } ?? makeWindow(); w.session.start(urls, quick: quick); show(w)
    }
    @discardableResult private func makeWindow() -> JobWindow {
        let w = JobWindow(settings: settings); if let last = windows.last { w.window.setFrameOrigin(NSPoint(x: last.window.frame.minX + 26, y: last.window.frame.minY - 26)) }
        w.onClose = { [weak self, weak w] in DispatchQueue.main.async { self?.windows.removeAll { $0 === w } } }; windows.append(w); return w
    }
    private func show(_ w: JobWindow) { NSApp.activate(); w.window.makeKeyAndOrderFront(nil) }
    @objc func newWindow() { show(makeWindow()) }
    @objc func openFiles() {
        if let c = DropView.ask() { open(c.urls, quick: c.quick) }
    }
    @objc func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 700), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
            w.title = L("Settings", "Einstellungen"); w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: SettingsView(settings: settings, updater: updater)); w.center(); settingsWindow = w
        }
        NSApp.activate(); settingsWindow?.makeKeyAndOrderFront(nil)
    }

    static let about = AboutInfo(license: "GPL-3.0", repository: URL(string: "https://github.com/S4kr0s/EasyAnonymizer")!, support: [.githubSponsors("S4kr0s")], disclaimer: L("No tool finds everything. Look through a copy before you publish it.", "Kein Werkzeug findet alles. Sieh dir eine Kopie an, bevor du sie veröffentlichst."), diagnosticsFields: { [DiagnosticsField("Apple Intelligence", "\(LocalModel.state)")] })

    private func makeMenu() -> NSMenu {
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ m: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem { let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = m; i.target = target; return i }
        func menu(_ t: String, _ items: [NSMenuItem]) -> NSMenuItem { let i = NSMenuItem(), m = NSMenu(title: t); items.forEach(m.addItem); i.submenu = m; return i }
        let main = NSMenu(), windowMenu = menu(L("Window", "Fenster"), [item(L("Minimize", "Im Dock ablegen"), #selector(NSWindow.performMiniaturize(_:)), "m"), item(L("Zoom", "Zoomen"), #selector(NSWindow.performZoom(_:)))])
        main.addItem(menu("EasyAnonymizer", [AboutWindow.menuItem { Self.about }] + (updater.isAvailable ? [updater.makeMenuItem()] : []) + [.separator(), item(L("Settings…", "Einstellungen …"), #selector(showSettings), ",", target: self), .separator(), item(L("Hide EasyAnonymizer", "EasyAnonymizer ausblenden"), #selector(NSApplication.hide(_:)), "h"), item(L("Hide Others", "Andere ausblenden"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), .separator(), item(L("Quit EasyAnonymizer", "EasyAnonymizer beenden"), #selector(NSApplication.terminate(_:)), "q")]))
        main.addItem(menu(L("File", "Ablage"), [item(L("New Window", "Neues Fenster"), #selector(newWindow), "n", target: self), item(L("Open…", "Öffnen …"), #selector(openFiles), "o", target: self), .separator(), item(L("Close", "Schließen"), #selector(NSWindow.performClose(_:)), "w")]))
        main.addItem(menu(L("Edit", "Bearbeiten"), [item(L("Undo", "Widerrufen"), Selector(("undo:")), "z"), item(L("Redo", "Wiederholen"), Selector(("redo:")), "z", [.command, .shift]), .separator(), item(L("Cut", "Ausschneiden"), #selector(NSText.cut(_:)), "x"), item(L("Copy", "Kopieren"), #selector(NSText.copy(_:)), "c"), item(L("Paste", "Einsetzen"), #selector(NSText.paste(_:)), "v"), item(L("Select All", "Alles auswählen"), #selector(NSText.selectAll(_:)), "a")]))
        main.addItem(windowMenu); NSApp.windowsMenu = windowMenu.submenu; return main
    }
}
