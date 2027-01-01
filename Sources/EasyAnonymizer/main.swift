import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared, delegate = AppDelegate()
    app.delegate = delegate
    #if DEBUG
    // Pictures of every screen without a visible window, for checking the look (see scripts/screens.sh).
    if let folder = ProcessInfo.processInfo.environment["SCREENS_TO"] { app.delegate = nil; Screens.run(to: URL(fileURLWithPath: folder), files: CommandLine.arguments.dropFirst().filter { $0.hasPrefix("/") }) }
    #endif
    withExtendedLifetime(delegate) { app.run() }
}
