#if DEBUG
import AnonymizerCore
import AppKit
import SwiftUI

/// Draws every screen into a PNG. The windows are never put on a screen, take no focus and show no Dock icon.
@MainActor enum Screens {
    static func run(to folder: URL, files: [String]) {
        NSApp.setActivationPolicy(.prohibited)
        // With a local server on this port the sandbox can be proven: the connection has to fail.
        if let p = ProcessInfo.processInfo.environment["PROBE_PORT"].flatMap(UInt16.init) {
            let f = socket(AF_INET, SOCK_STREAM, 0); var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = p.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
            let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(f, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }; print("network:", r == 0 ? "OPEN" : "blocked (\(String(cString: strerror(errno))))"); close(f)
        }
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for dark in [true, false] {
                let look = dark ? "dark" : "light", store = UserDefaults(suiteName: "screens-\(UUID().uuidString)")!, settings = Settings(store: store)
                await shot(RootView(session: Session(settings: settings)), JobWindow.small, dark, folder.appendingPathComponent("drop-\(look).png"))
                await shot(SettingsView(settings: settings, updater: .init()), NSSize(width: 560, height: 1500), dark, folder.appendingPathComponent("settings-\(look).png"))
                let failed = Session(settings: settings); failed.show(.failed(AnonymizerError.notSeen(files.first.map { ($0 as NSString).lastPathComponent } ?? "a.png"))); await shot(RootView(session: failed), JobWindow.small, dark, folder.appendingPathComponent("failed-\(look).png"))
                for f in files {
                    let s = Session(settings: settings), name = (f as NSString).lastPathComponent; s.start([URL(fileURLWithPath: f)], quick: false); await shot(RootView(session: s), JobWindow.small, dark, folder.appendingPathComponent("work-\(look).png"))
                    while s.phase == .working { try? await Task.sleep(for: .milliseconds(100)) }
                    print(name, look, s.phase, "finds:", s.activeCount, "model:", s.usedModel); if case .film(let d) = s.currentFile?.kind { s.moment = d / 2 }
                    // How long the window needs after a click.
                    var t = Date(); _ = await s.textParts(); let first = Date().timeIntervalSince(t), more = first > 0.5 ? first * 4 + 3 : 0; if let id = s.findings.first?.id { t = Date(); let r = s.revision; s.toggle(id); while s.revision == r { try? await Task.sleep(for: .milliseconds(5)) }; s.toggle(id); print("  preview \(String(format: "%.2f", first)) s, a switch \(String(format: "%.2f", Date().timeIntervalSince(t))) s") }
                    await shot(RootView(session: s), JobWindow.large, dark, folder.appendingPathComponent("review-\(name)-\(look).png"), wait: 2.5 + more)
                    s.showsResult = true; await shot(RootView(session: s), JobWindow.large, dark, folder.appendingPathComponent("result-\(name)-\(look).png"), wait: 3 + more)
                    s.save(to: folder.appendingPathComponent("copies")); try? FileManager.default.createDirectory(at: folder.appendingPathComponent("copies"), withIntermediateDirectories: true); try? await Task.sleep(for: .milliseconds(200))
                    while s.phase == .working { try? await Task.sleep(for: .milliseconds(100)) }
                    print("  saved:", s.result?.urls.map(\.lastPathComponent) ?? [], "left:", s.result?.leftovers.count ?? -1, s.phase)
                    await shot(RootView(session: s), JobWindow.small, dark, folder.appendingPathComponent("done-\(name)-\(look).png"))
                }
            }
            exit(0)
        }
    }
    private static func shot<V: View>(_ v: V, _ size: NSSize, _ dark: Bool, _ url: URL, wait: Double = 0.6) async {
        let w = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let h = NSHostingView(rootView: v); h.sizingOptions = []; w.contentView = h; w.setContentSize(size); h.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .seconds(wait)); h.layoutSubtreeIfNeeded(); h.display()
        if let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) { h.cacheDisplay(in: h.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: url) }
        w.contentView = nil; w.close()
    }
}
#endif
