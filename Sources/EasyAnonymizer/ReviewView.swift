import AnonymizerCore
import EasyKit
import SwiftUI

/// Preview on the left, every find with its own switch on the right.
struct ReviewView: View {
    @ObservedObject var session: Session
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) { header; Divider().overlay(EasyTokens.hairline); PreviewPane(session: session) }.frame(minWidth: 420, maxWidth: .infinity)
            Divider().overlay(EasyTokens.hairline)
            SidePane(session: session).frame(width: 360)
        }
    }
    private var header: some View {
        HStack(spacing: EasyTokens.space3) {
            if session.files.filter({ $0.kind != .nothing }).count > 1 {
                Picker(L("File", "Datei"), selection: Binding(get: { session.node }, set: { session.node = $0; session.page = 0; session.moment = 0 })) {
                    ForEach(session.files.filter { $0.kind != .nothing }) { f in Text(String(repeating: "   ", count: f.depth) + f.name + (f.found > 0 ? "  (\(f.found))" : "")).tag(f.id) }
                }.labelsHidden().frame(maxWidth: 320)
            } else { Text(session.title).font(EasyTokens.headline).foregroundStyle(EasyTokens.ink).lineLimit(1).truncationMode(.middle) }
            Spacer()
            Picker(L("View", "Ansicht"), selection: $session.showsResult) { Text(L("Found", "Gefunden")).tag(false); Text(L("Result", "Ergebnis")).tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }.padding(.horizontal, EasyTokens.space4).frame(height: 48)
    }
}

struct SidePane: View {
    @ObservedObject var session: Session
    @State private var isKept = false
    @FocusState private var wishIsFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: EasyTokens.space2) { wish; chips }.padding(EasyTokens.space4)
            Divider().overlay(EasyTokens.hairline)
            list
            Divider().overlay(EasyTokens.hairline)
            footer.padding(EasyTokens.space4)
        }.background(EasyTokens.surfacePanel)
    }

    // MARK: The wish

    private var wish: some View {
        HStack(alignment: .firstTextBaseline, spacing: EasyTokens.space2) {
            TextField(L("Say it in your own words: “keep company names, hide prices”", "Sag es mit eigenen Worten: „Firmennamen behalten, Preise entfernen“"), text: $session.wish, axis: .vertical).textFieldStyle(.plain).font(EasyTokens.body).lineLimit(1...4).focused($wishIsFocused).onSubmit { session.applyWish() }.accessibilityLabel(L("What should be hidden", "Was entfernt werden soll"))
            if session.isFinding { ProgressView().controlSize(.small) }
            else if session.wish != session.options.instruction { Button { session.applyWish() } label: { Image(systemName: "arrow.right.circle.fill").font(.system(size: 17)) }.buttonStyle(.plain).foregroundStyle(EasyTokens.accent).accessibilityLabel(L("Search again", "Noch einmal suchen")) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: EasyTokens.radiusSm, style: .continuous).fill(EasyTokens.surfaceCard)).overlay(RoundedRectangle(cornerRadius: EasyTokens.radiusSm, style: .continuous).strokeBorder(wishIsFocused ? EasyTokens.accent : EasyTokens.hairlineStrong))
    }
    @ViewBuilder private var chips: some View {
        let p = session.plan, items: [(String, Bool)] = (p.only ? [(L("Only what you name", "Nur was du nennst"), true)] : []) + p.hide.sorted().map { ($0.title, true) } + p.hideWords.map { ("“\($0)”", true) } + p.wishes.map { ($0, true) } + p.keep.sorted().map { ($0.title, false) } + p.keepWords.map { ("“\($0)”", false) }
        if !items.isEmpty {
            FlowRow(spacing: 5) { ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                Label(i.0, systemImage: i.1 ? "eye.slash" : "eye").font(EasyTokens.label).padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(EasyTokens.surfaceTileHover)).foregroundStyle(i.1 ? EasyTokens.ink : EasyTokens.inkSecondary).accessibilityLabel((i.1 ? L("Hide: ", "Entfernen: ") : L("Keep: ", "Behalten: ")) + i.0)
            } }
        } else if !session.options.instruction.isEmpty, !session.isFinding { Text(LocalModel.isReady ? L("Not understood. Try: “hide …” or “keep …”", "Nicht verstanden. Versuche: „… entfernen“ oder „… behalten“") : L("Without Apple Intelligence only simple wishes work: “hide …” or “keep …”", "Ohne Apple Intelligence gehen nur einfache Wünsche: „… entfernen“ oder „… behalten“")).font(EasyTokens.hint).foregroundStyle(EasyTokens.warn) }
    }

    // MARK: The list

    private var groups: [(category: AnonymizerCore.Category, items: [Finding])] { Dictionary(grouping: session.visibleFindings, by: \.category).map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 } }
    private var list: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                    if groups.isEmpty { Text(L("Nothing private was found. You can still mark something in the preview or say it above.", "Es wurde nichts Privates gefunden. Du kannst trotzdem etwas in der Vorschau markieren oder oben eingeben.")).font(EasyTokens.body).foregroundStyle(EasyTokens.inkSecondary).padding(EasyTokens.space4) }
                    ForEach(groups, id: \.category) { g in GroupRows(session: session, category: g.category, items: g.items) }
                    if !session.notes.isEmpty { VStack(alignment: .leading, spacing: 6) { ForEach(session.notes, id: \.self) { Label($0, systemImage: "info.circle").font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary).fixedSize(horizontal: false, vertical: true) } }.padding(EasyTokens.space4) }
                }.padding(.vertical, EasyTokens.space2)
            }.disabled(session.isFinding).opacity(session.isFinding ? 0.5 : 1)
        }
    }

    // MARK: Style and save

    private var footer: some View {
        VStack(alignment: .leading, spacing: EasyTokens.space3) {
            if session.hasText {
                row(L("Text becomes", "Text wird zu")) { Picker("", selection: Binding(get: { session.options.style }, set: { session.setStyle($0) })) { ForEach(Style.allCases.filter { session.hasTextFiles || $0 != .blackout }, id: \.self) { Text(session.hasTextFiles || $0 == .labels ? $0.title : Style.blackout.title).tag($0) } }.labelsHidden().fixedSize() }
            }
            if session.hasFaces {
                row(L("Faces", "Gesichter")) { Picker("", selection: Binding(get: { session.options.faceCover }, set: { session.setFaceCover($0) })) { ForEach(FaceCover.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().fixedSize() }
            }
            HStack {
                Menu {
                    Button(L("Start over with another file", "Von vorn mit einer anderen Datei")) { session.reset() }
                    Divider()
                    Button(L("Use these choices from now on", "Diese Auswahl ab jetzt immer nehmen")) { session.keepAsStandard(); isKept = true }
                    Button(L("Save in another folder…", "In anderem Ordner sichern …")) { chooseFolder() }
                    Toggle(L("Change names in file names too", "Auch Namen in Dateinamen ändern"), isOn: Binding(get: { session.options.renamesFiles }, set: { session.setRenames($0) }))
                } label: { Text(isKept ? L("Saved as standard", "Als Standard gemerkt") : L("More", "Mehr")) }.menuStyle(.borderlessButton).font(EasyTokens.label).fixedSize()
                Spacer()
                Text(session.activeCount == 0 ? "" : L("\(session.activeCount) hidden", "\(session.activeCount) entfernt")).font(EasyTokens.label).monospacedDigit().foregroundStyle(EasyTokens.inkSecondary)
                Button(L("Save copy", "Kopie sichern")) { session.save() }.mainButton().controlSize(.large).keyboardShortcut(.defaultAction).disabled(session.isFinding)
            }
        }
    }
    private func row<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View { HStack { Text(title).font(EasyTokens.body).foregroundStyle(EasyTokens.ink); Spacer(); c() } }
    private func chooseFolder() { let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = L("Save here", "Hier sichern"); if p.runModal() == .OK, let u = p.url { session.save(to: u) } }
}

extension Style { var title: String { switch self { case .standIns: L("Made-up values", "Erfundene Angaben"); case .labels: L("Labels like [Name 1]", "Platzhalter wie [Name 1]"); case .blackout: L("Black bars", "Schwarze Balken") } } }
extension FaceCover { var title: String { switch self { case .eyes: L("Eyes", "Augen"); case .face: L("Whole face", "Ganzes Gesicht"); case .person: L("Person", "Person") } } }

/// One kind of find: a switch for all of it and one for each.
struct GroupRows: View {
    @ObservedObject var session: Session
    let category: AnonymizerCore.Category, items: [Finding]
    @State private var showsAll = false
    private var on: Int { items.filter(\.isOn).count }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: EasyTokens.space2) {
                TriCheck(state: on == 0 ? .off : on == items.count ? .on : .mixed, label: category.title) { session.set(category, on: on != items.count) }
                Image(systemName: category.symbol).foregroundStyle(EasyTokens.inkSecondary).frame(width: 18).accessibilityHidden(true)
                Text(category.title).font(EasyTokens.headline).foregroundStyle(EasyTokens.ink); Spacer()
                Text(on == items.count ? "\(items.count)" : L("\(on) of \(items.count)", "\(on) von \(items.count)")).font(EasyTokens.label).monospacedDigit().foregroundStyle(EasyTokens.inkSecondary)
            }.padding(.horizontal, EasyTokens.space4).frame(height: 32)
            ForEach(showsAll ? items : Array(items.prefix(12))) { f in FindingRow(session: session, finding: f).id(f.id) }
            if items.count > 12, !showsAll { Button(L("Show \(items.count - 12) more", "\(items.count - 12) weitere zeigen")) { showsAll = true }.buttonStyle(.link).font(EasyTokens.label).padding(.leading, 44).frame(height: 26) }
        }.padding(.bottom, EasyTokens.space2)
    }
}

struct FindingRow: View {
    @ObservedObject var session: Session; let finding: Finding
    var body: some View {
        HStack(spacing: EasyTokens.space2) {
            TriCheck(state: finding.isOn ? .on : .off, label: finding.value) { session.toggle(finding.id) }
            Button { session.show(finding.id) } label: {
                HStack(spacing: EasyTokens.space2) {
                    if let t = finding.thumbnail { Image(decorative: t, scale: 1).resizable().aspectRatio(contentMode: .fill).frame(width: 30, height: 30).clipShape(RoundedRectangle(cornerRadius: EasyTokens.radiusXs, style: .continuous)) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(finding.value).font(EasyTokens.body).foregroundStyle(finding.isOn ? EasyTokens.ink : EasyTokens.inkSecondary).lineLimit(1).truncationMode(.middle)
                        if finding.isOn, let r = session.replacements[finding.id], !r.isEmpty { Text("→ " + r).font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary).lineLimit(1).truncationMode(.middle) }
                    }
                    Spacer(minLength: 4)
                    if finding.isUnsure { Image(systemName: "questionmark.circle").foregroundStyle(EasyTokens.inkSecondary).help(L("Not certain. Have a look.", "Nicht sicher. Sieh kurz hin.")).accessibilityLabel(L("Not certain", "Nicht sicher")) }
                    if finding.count > 1 { Text("×\(finding.count)").font(EasyTokens.label).monospacedDigit().foregroundStyle(EasyTokens.inkSecondary) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(finding.value)
        }
        .padding(.leading, EasyTokens.space4).padding(.trailing, EasyTokens.space4).padding(.vertical, 3).frame(minHeight: 28)
        .background(session.hovered == finding.id ? EasyTokens.surfaceTileHover : .clear).onHover { session.hovered = $0 ? finding.id : session.hovered == finding.id ? nil : session.hovered }
    }
}

/// The native checkbox, with a middle state for "some of them".
struct TriCheck: NSViewRepresentable {
    enum State { case on, off, mixed }
    let state: State, label: String, action: () -> Void
    final class Target: NSObject { var action: () -> Void = {}; @objc func hit() { action() } }
    func makeCoordinator() -> Target { Target() }
    func makeNSView(context: Context) -> NSButton { let b = NSButton(checkboxWithTitle: "", target: context.coordinator, action: #selector(Target.hit)); b.imagePosition = .imageOnly; b.setContentHuggingPriority(.required, for: .horizontal); return b }
    func updateNSView(_ b: NSButton, context: Context) { context.coordinator.action = action; b.allowsMixedState = state == .mixed; b.state = state == .on ? .on : state == .off ? .off : .mixed; b.setAccessibilityLabel(label) }
}

/// Chips that wrap to the next line.
struct FlowRow: Layout {
    var spacing: CGFloat = 5
    private func rows(_ w: CGFloat, _ s: Subviews) -> (places: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0, out: [CGPoint] = [], widest: CGFloat = 0
        for v in s { let d = v.sizeThatFits(ProposedViewSize(width: w, height: nil)); if x > 0, x + d.width > w { x = 0; y += h + spacing; h = 0 }; out.append(CGPoint(x: x, y: y)); x += d.width + spacing; h = max(h, d.height); widest = max(widest, x - spacing) }
        return (out, CGSize(width: widest, height: y + h))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { rows(proposal.width ?? 320, subviews).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { for (v, p) in zip(subviews, rows(b.width, subviews).places) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: ProposedViewSize(width: b.width, height: nil)) } }
}
