import AnonymizerCore
import EasyKit
import SwiftUI

/// The copy is written and was checked again. Says plainly when something couldn't be checked.
struct DoneView: View {
    @ObservedObject var session: Session
    var body: some View {
        if let r = session.result {
            VStack(spacing: EasyTokens.space3) {
                Spacer(minLength: EasyTokens.space4)
                Image(systemName: r.hidden == 0 ? "shield.slash" : r.leftovers.isEmpty && r.checked ? "checkmark.shield" : "exclamationmark.shield").font(.system(size: 46, weight: .light)).foregroundStyle(r.hidden == 0 ? EasyTokens.ink : r.isClean ? EasyTokens.live : r.leftovers.isEmpty && r.checked ? EasyTokens.ink : EasyTokens.danger).accessibilityHidden(true)
                Text(title(r)).font(EasyTokens.windowTitle).foregroundStyle(EasyTokens.ink).multilineTextAlignment(.center)
                Text(detail(r)).font(EasyTokens.body).foregroundStyle(EasyTokens.inkSecondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                if !r.leftovers.isEmpty { box(r.leftovers.prefix(8).map { "\($0.value)  (\($0.file))" }, EasyTokens.danger) }
                VStack(spacing: EasyTokens.space2) { ForEach(r.urls, id: \.self) { FileChip(url: $0) } }.padding(.vertical, EasyTokens.space2)
                if !session.notes.isEmpty { box(Array(session.notes.prefix(6)), EasyTokens.inkSecondary) }
                Spacer(minLength: EasyTokens.space3)
                HStack(spacing: EasyTokens.space2) {
                    Button(L("Another file", "Andere Datei")) { session.reset() }.sideButton()
                    Button(session.isQuick ? L("Check what was hidden", "Ansehen, was entfernt wurde") : L("Change something", "Etwas ändern")) { session.backToReview() }.sideButton()
                    if !r.urls.isEmpty { Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting(r.urls) }.mainButton().keyboardShortcut(.defaultAction) }
                }.controlSize(.large).padding(.bottom, EasyTokens.space4)
            }
            .padding(.horizontal, EasyTokens.space6).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func title(_ r: Job.Result) -> String {
        if !r.leftovers.isEmpty { return L("Something is still in the copy", "In der Kopie ist noch etwas übrig") }
        if !r.checked { return L("The copy couldn’t be checked", "Die Kopie ließ sich nicht prüfen") }
        return r.hidden == 0 ? L("Nothing was hidden", "Nichts wurde entfernt") : L("Your copy is ready", "Deine Kopie ist fertig")
    }
    private func detail(_ r: Job.Result) -> String {
        if !r.leftovers.isEmpty { return L("The app tried to remove these details three times and can’t reach them. Don’t share this copy.", "Die App hat dreimal versucht, diese Angaben zu entfernen, und kommt nicht heran. Gib diese Kopie nicht weiter.") }
        if !r.checked { return L("Look through it yourself before you share it.", "Sieh sie dir selbst an, bevor du sie weitergibst.") }
        if r.hidden == 0 { return session.findings.isEmpty ? L("Nothing private was found, so the copy says the same as the original.", "Es wurde nichts Privates gefunden. In der Kopie steht also dasselbe wie im Original.") : L("Everything was switched off, so the copy says the same as the original.", "Alles war ausgeschaltet. In der Kopie steht also dasselbe wie im Original.") }
        let n = r.hidden == 1 ? L("1 detail is gone.", "1 Angabe ist weg.") : L("\(r.hidden) details are gone.", "\(r.hidden) Angaben sind weg.")
        return n + " " + L("The copy was opened again and searched: none of them is left.", "Die Kopie wurde noch einmal geöffnet und durchsucht: Nichts davon ist übrig.") + (r.coverage == .full ? "" : " " + L("Some parts can’t be checked, see below.", "Einige Teile lassen sich nicht prüfen, siehe unten."))
    }
    private func box(_ lines: [String], _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) { ForEach(lines, id: \.self) { Label($0, systemImage: "info.circle").font(EasyTokens.hint).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) } }
            .padding(EasyTokens.space3).frame(maxWidth: 440, alignment: .leading).background(RoundedRectangle(cornerRadius: EasyTokens.radiusMd, style: .continuous).fill(EasyTokens.surfaceTile))
    }
}

/// The finished file. Can be dragged straight into a mail or a browser.
struct FileChip: View {
    let url: URL
    @State private var isOver = false
    var body: some View {
        HStack(spacing: EasyTokens.space3) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) { Text(url.lastPathComponent).font(EasyTokens.headline).foregroundStyle(EasyTokens.ink).lineLimit(2).truncationMode(.middle); Text(L("Drag it where you need it", "Zieh sie dorthin, wo du sie brauchst")).font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary) }
            Spacer(minLength: 0)
        }
        .padding(EasyTokens.space3).frame(width: 380).background(RoundedRectangle(cornerRadius: EasyTokens.radiusMd, style: .continuous).fill(isOver ? EasyTokens.surfaceCardHover : EasyTokens.surfaceCard)).overlay(RoundedRectangle(cornerRadius: EasyTokens.radiusMd, style: .continuous).strokeBorder(EasyTokens.hairline))
        .onHover { isOver = $0 }.onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }.onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
    }
}
