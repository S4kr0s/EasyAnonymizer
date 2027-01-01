import AnonymizerCore
import EasyKit
import EasyUpdater
import FinderSync
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: Settings
    let updater: AppUpdater
    @State private var finderIsOn = FIFinderSyncController.isExtensionEnabled

    var body: some View {
        Form {
            Section("Finder") {
                LabeledContent(L("“Anonymize…” in the right-click menu", "„Anonymisieren …“ im Rechtsklick-Menü")) { if finderIsOn { StatusChip(L("On", "An"), state: .live) } else { Button(L("Turn on…", "Einschalten …")) { FIFinderSyncController.showExtensionManagementInterface() } } }
            }
            Section(L("How", "Wie")) {
                Picker(L("Text becomes", "Text wird zu"), selection: $settings.options.style) { ForEach(Style.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker(L("Faces", "Gesichter"), selection: $settings.options.faceCover) { ForEach(FaceCover.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                if settings.options.faceCover == .eyes { Text(L("People who know someone often recognise them despite a bar over the eyes. “Whole face” is safer.", "Wer jemanden kennt, erkennt ihn oft trotz Balken über den Augen. „Ganzes Gesicht“ ist sicherer.")).font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary) }
                Toggle(L("Change names in file names too", "Auch Namen in Dateinamen ändern"), isOn: $settings.options.renamesFiles).toggleStyle(.checkbox)
                LabeledContent(L("Save copies", "Kopien sichern")) {
                    Menu(settings.saveFolder?.lastPathComponent ?? L("Next to the original", "Neben dem Original")) { Button(L("Next to the original", "Neben dem Original")) { settings.saveFolder = nil }; Button(L("In a folder…", "In einem Ordner …")) { chooseFolder() } }.fixedSize()
                }
            }
            Section {
                // Two columns, read from top to bottom.
                let all = AnonymizerCore.Category.allCases.filter { $0 != .custom }, half = (all.count + 1) / 2
                Grid(alignment: .leading, horizontalSpacing: EasyTokens.space4, verticalSpacing: 9) { ForEach(0..<half, id: \.self) { i in GridRow(alignment: .top) { box(all[i]); if i + half < all.count { box(all[i + half]) } } } }.padding(.vertical, 4)
            } header: { Text(L("Hide this", "Das entfernen")) } footer: { Text(L("“Anonymize Now” uses exactly these settings. When you check first, they are only the starting point.", "„Sofort anonymisieren“ nimmt genau diese Einstellungen. Beim Ansehen sind sie nur der Ausgangspunkt.")).font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
            Section {
                WordList(title: L("Always hide", "Immer entfernen"), prompt: L("Your name, your company…", "Dein Name, deine Firma …"), words: $settings.options.alwaysHide)
                WordList(title: L("Never hide", "Nie entfernen"), prompt: L("Names that may stay", "Namen, die bleiben dürfen"), words: $settings.options.neverHide)
                TextField(L("Always do this", "Immer beachten"), text: $settings.options.instruction, prompt: Text(L("keep company names", "Firmennamen behalten")))
            } header: { Text(L("Your words", "Deine Wörter")) } footer: { Text(L("Separate several words with commas.", "Mehrere Wörter mit Komma trennen.")).font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
            Section(L("Apple Intelligence on this Mac", "Apple Intelligence auf diesem Mac")) {
                Toggle(L("Use it to find unusual names and to understand free wishes", "Damit auch unbekannte Namen finden und freie Wünsche verstehen"), isOn: $settings.options.usesLanguageModel).toggleStyle(.checkbox).disabled(!LocalModel.isReady)
                Text(modelText).font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary)
            }
            if updater.isAvailable { Section(L("Updates", "Updates")) { UpdateSettings(updater) } }
        }
        .formStyle(.grouped).frame(width: 560).frame(minHeight: 420, idealHeight: 700)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in finderIsOn = FIFinderSyncController.isExtensionEnabled }
    }
    private func box(_ c: AnonymizerCore.Category) -> some View {
        Toggle(isOn: Binding(get: { settings.options.categories.contains(c) }, set: { if $0 { settings.options.categories.insert(c) } else { settings.options.categories.remove(c) } })) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: c.symbol).foregroundStyle(EasyTokens.inkSecondary).frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) { Text(c.title); if let h = hint(c) { Text(h).font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary).fixedSize(horizontal: false, vertical: true) } }
            }
        }.toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func hint(_ c: AnonymizerCore.Category) -> String? {
        switch c {
        case .voice: L("Mutes films", "Schaltet Filme stumm")
        case .date: L("Off by default, rarely says who someone is", "Normal aus, verrät selten jemanden")
        case .money: L("Off by default, rarely says who someone is", "Normal aus, verrät selten jemanden")
        case .metadata: L("Author, camera, place, edit history", "Autor, Kamera, Ort, Bearbeitungsverlauf")
        default: nil
        }
    }
    private var modelText: String {
        switch LocalModel.state {
        case .ready: L("Ready. It runs on this Mac; nothing is sent anywhere.", "Bereit. Es läuft auf diesem Mac, nichts wird verschickt.")
        case .needsNewerSystem: L("Needs macOS 26. Everything else works without it.", "Braucht macOS 26. Alles andere geht auch ohne.")
        case .notSupported: L("This Mac doesn’t support it. Everything else works without it.", "Dieser Mac unterstützt es nicht. Alles andere geht auch ohne.")
        case .turnedOff: L("Turned off in System Settings. Everything else works without it.", "In den Systemeinstellungen ausgeschaltet. Alles andere geht auch ohne.")
        case .downloading: L("macOS is still downloading it. Everything else already works.", "macOS lädt es noch. Alles andere geht schon.")
        }
    }
    private func chooseFolder() { let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; if p.runModal() == .OK { settings.saveFolder = p.url } }
}

/// Words separated by commas, stored as a list.
struct WordList: View {
    let title: String, prompt: String; @Binding var words: [String]
    @State private var text = ""
    @FocusState private var isFocused: Bool
    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt)).focused($isFocused).onAppear { text = words.joined(separator: ", ") }.onChange(of: isFocused) { _, on in if !on { store() } }.onSubmit(store).onDisappear(perform: store)
            .help(L("Separate several with commas", "Mehrere mit Komma trennen"))
    }
    private func store() { let w = text.components(separatedBy: CharacterSet(charactersIn: ",;\n")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; if w != words { words = w } }
}
