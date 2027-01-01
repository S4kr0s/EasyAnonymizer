import AnonymizerCore
import EasyKit
import FinderSync
import SwiftUI
import UniformTypeIdentifiers

/// Liquid Glass where macOS has it.
extension View {
    @ViewBuilder func mainButton() -> some View { if #available(macOS 26, *) { buttonStyle(.glassProminent) } else { buttonStyle(.borderedProminent) } }
    @ViewBuilder func sideButton() -> some View { if #available(macOS 26, *) { buttonStyle(.glass) } else { buttonStyle(.bordered) } }
}

/// The empty window. While something is dragged over it, it splits into the two ways.
struct DropView: View {
    @ObservedObject var session: Session
    @State private var side: Side?
    @State private var finderIsOn = FIFinderSyncController.isExtensionEnabled
    enum Side { case check, quick }

    var body: some View {
        GeometryReader { g in
            ZStack {
                if let side {
                    HStack(spacing: EasyTokens.space3) {
                        zone(L("Check first", "Erst ansehen"), L("See what was found and decide", "Ansehen, was gefunden wurde, und entscheiden"), "eye", side == .check)
                        zone(L("Anonymize Now", "Sofort anonymisieren"), L("With your settings, no questions", "Mit deinen Einstellungen, ohne Fragen"), "bolt", side == .quick)
                    }.transition(.opacity)
                } else { idle.transition(.opacity) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            .onDrop(of: [.fileURL], delegate: Halves(width: g.size.width, side: $side) { urls, side in session.start(urls, quick: side == .quick) })
        }
        .padding(EasyTokens.space4).padding(.top, EasyTokens.space3)
        .animation(.easeOut(duration: 0.15), value: side)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in finderIsOn = FIFinderSyncController.isExtensionEnabled }
    }

    private var idle: some View {
        VStack(spacing: EasyTokens.space3) {
            Spacer()
            Image(systemName: "arrow.down.doc").font(.system(size: 44, weight: .light)).foregroundStyle(EasyTokens.inkSecondary).accessibilityHidden(true)
            Text(L("Drop files or folders here", "Dateien oder Ordner hierher ziehen")).font(EasyTokens.windowTitle).foregroundStyle(EasyTokens.ink)
            Text(L("Documents, spreadsheets, code, pictures, films. You get a copy without private details; the original stays as it is.", "Dokumente, Tabellen, Code, Bilder, Filme. Du bekommst eine Kopie ohne private Angaben, das Original bleibt, wie es ist.")).font(EasyTokens.body).foregroundStyle(EasyTokens.inkSecondary).multilineTextAlignment(.center).frame(maxWidth: 400)
            Button(L("Choose…", "Auswählen …")) { choose() }.sideButton().controlSize(.large).padding(.top, EasyTokens.space2).keyboardShortcut("o")
            Spacer()
            // macOS leaves the menu off after the first install, and nobody would look for it in the settings.
            if !finderIsOn {
                HStack(spacing: EasyTokens.space2) {
                    Text(L("You can also right-click a file in Finder.", "Es geht auch per Rechtsklick auf eine Datei im Finder.")).foregroundStyle(EasyTokens.ink)
                    Button(L("Turn on…", "Einschalten …")) { FIFinderSyncController.showExtensionManagementInterface() }.buttonStyle(.link)
                }.font(EasyTokens.body)
            }
            Label(L("Everything stays on this Mac. This app has no internet access.", "Alles bleibt auf diesem Mac. Diese App hat keinen Internetzugang."), systemImage: "lock").font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary).padding(.bottom, EasyTokens.space4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: EasyTokens.radiusPanel, style: .continuous).strokeBorder(EasyTokens.hairlineStrong, style: StrokeStyle(lineWidth: 1.5, dash: [7, 6])))
    }
    private func zone(_ title: String, _ hint: String, _ symbol: String, _ on: Bool) -> some View {
        VStack(spacing: EasyTokens.space3) {
            Image(systemName: symbol).font(.system(size: 38, weight: .light)); Text(title).font(EasyTokens.panelTitle)
            Text(hint).font(EasyTokens.body).multilineTextAlignment(.center).opacity(0.8)
        }
        .foregroundStyle(on ? EasyTokens.onAccent : EasyTokens.ink).padding(EasyTokens.space4).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: EasyTokens.radiusPanel, style: .continuous).fill(on ? EasyTokens.accent : EasyTokens.surfaceCard))
        .overlay(RoundedRectangle(cornerRadius: EasyTokens.radiusPanel, style: .continuous).strokeBorder(EasyTokens.hairlineStrong))
        .scaleEffect(on ? 1 : 0.98)
    }
    /// The same two ways as when dropping.
    static func ask() -> (urls: [URL], quick: Bool)? {
        let p = NSOpenPanel(), now = NSButton(checkboxWithTitle: L("Anonymize Now, with my settings and without looking at it first", "Sofort anonymisieren, mit meinen Einstellungen und ohne es vorher anzusehen"), target: nil, action: nil); p.allowsMultipleSelection = true; p.canChooseDirectories = true; p.canChooseFiles = true
        now.sizeToFit(); let box = NSView(frame: NSRect(x: 0, y: 0, width: now.frame.width + 40, height: 44)); now.setFrameOrigin(NSPoint(x: 20, y: 13)); box.addSubview(now); p.accessoryView = box; p.isAccessoryViewDisclosed = true
        return p.runModal() == .OK ? (p.urls, now.state == .on) : nil
    }
    func choose() {
        if let c = Self.ask() { session.start(c.urls, quick: c.quick) }
    }

    private struct Halves: DropDelegate {
        let width: CGFloat; @Binding var side: Side?; let done: ([URL], Side) -> Void
        private func at(_ i: DropInfo) -> Side { i.location.x < width / 2 ? .check : .quick }
        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }
        func dropEntered(info: DropInfo) { side = at(info) }
        func dropUpdated(info: DropInfo) -> DropProposal? { let s = at(info); if side != s { side = s }; return DropProposal(operation: .copy) }
        func dropExited(info: DropInfo) { side = nil }
        func performDrop(info: DropInfo) -> Bool {
            let s = at(info), items = info.itemProviders(for: [.fileURL]); side = nil
            Task { @MainActor in
                var urls: [URL] = []
                for i in items { if let u: URL = await withCheckedContinuation({ c in _ = i.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) } }) { urls.append(u) } }
                done(urls, s)
            }
            return true
        }
    }
}

struct WorkView: View {
    @ObservedObject var session: Session
    @State private var isSlow = false
    var body: some View {
        VStack(spacing: EasyTokens.space3) {
            Spacer()
            Text(session.title).font(EasyTokens.panelTitle).foregroundStyle(EasyTokens.ink).lineLimit(1).truncationMode(.middle)
            ProgressView(value: session.progress).frame(width: 280).accessibilityLabel(session.step)
            Text(session.step).font(EasyTokens.label).foregroundStyle(EasyTokens.inkSecondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 360)
            Text(L("The first time, macOS prepares its text recognition. That takes about half a minute, once.", "Beim ersten Mal richtet macOS die Texterkennung ein. Das dauert einmalig etwa eine halbe Minute.")).font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary).multilineTextAlignment(.center).frame(maxWidth: 340).opacity(isSlow && !Warmup.isDone ? 1 : 0)
            Spacer()
            Button(L("Cancel", "Abbrechen")) { session.cancel() }.sideButton().keyboardShortcut(.cancelAction).padding(.bottom, EasyTokens.space4)
        }
        .padding(EasyTokens.space4).frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { try? await Task.sleep(for: .seconds(5)); isSlow = true }
    }
}

struct FailedView: View {
    @ObservedObject var session: Session; let message: String, again: Bool
    var body: some View {
        VStack(spacing: EasyTokens.space3) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 36, weight: .light)).foregroundStyle(EasyTokens.warn)
            Text(L("No copy was made", "Es wurde keine Kopie erstellt")).font(EasyTokens.panelTitle)
            Text(message).font(EasyTokens.body).foregroundStyle(EasyTokens.inkSecondary).multilineTextAlignment(.center).frame(maxWidth: 380).textSelection(.enabled)
            HStack {
                if !session.findings.isEmpty { Button(L("Back", "Zurück")) { session.backToReview() }.sideButton() }
                if again {
                    Button(L("Another file", "Andere Datei")) { session.reset() }.sideButton()
                    Button(L("Try Again", "Noch einmal versuchen")) { session.tryAgain() }.mainButton().keyboardShortcut(.defaultAction)
                } else { Button(L("Another file", "Andere Datei")) { session.reset() }.mainButton().keyboardShortcut(.defaultAction) }
            }.padding(.top, EasyTokens.space2)
        }.padding(EasyTokens.space6).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
