import AnonymizerCore
import EasyKit
import Quartz
import SwiftUI

/// The left side of the review: the file with everything found marked in it, or the way the copy will look.
struct PreviewPane: View {
    @ObservedObject var session: Session
    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch session.currentFile?.kind ?? .nothing {
                case .text: TextPreview(session: session)
                case .pages(let n): PicturePreview(session: session, pages: n)
                case .film(let s): PicturePreview(session: session, pages: 1, seconds: s)
                case .nothing: empty
                }
            }.id(session.node).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private var empty: some View {
        VStack(spacing: EasyTokens.space2) {
            Image(systemName: "doc").font(.system(size: 40, weight: .light)); Text(L("This file has nothing to show here. The list on the right has everything that was found.", "Diese Datei lässt sich hier nicht anzeigen. Rechts steht alles, was gefunden wurde.")).font(EasyTokens.body).multilineTextAlignment(.center).frame(maxWidth: 300)
        }.foregroundStyle(EasyTokens.inkSecondary)
    }
}

// MARK: Pictures, pages, films

private extension Quad { func wider(_ k: CGFloat) -> Quad { grown(k) } }

struct PicturePreview: View {
    @ObservedObject var session: Session
    let pages: Int; var seconds: Double?
    @State private var image: CGImage?
    @State private var boxes: [Job.Box] = []
    @State private var zoom: CGFloat = 1
    @State private var pinch: CGFloat = 1
    @State private var drawn: CGRect?
    @State private var isPlaying = false
    private struct Key: Equatable { var page: Int, moment: Double, revision: Int, result: Bool, plays: Bool }
    private var key: Key { Key(page: session.page, moment: isPlaying ? -1 : session.moment, revision: session.revision, result: session.showsResult, plays: isPlaying) }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { g in
                if let image {
                    let fit = min((g.size.width - 32) / CGFloat(image.width), (g.size.height - 32) / CGFloat(image.height)), k = fit * zoom * pinch, size = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
                    ScrollView([.horizontal, .vertical]) {
                        ZStack(alignment: .topLeading) {
                            Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: size.width, height: size.height).shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                            if !session.showsResult { overlay(size) }
                        }
                        .frame(width: size.width, height: size.height)
                        .frame(minWidth: g.size.width, minHeight: g.size.height)
                    }
                    .simultaneousGesture(MagnifyGesture().onChanged { pinch = $0.magnification }.onEnded { zoom = min(8, max(1, zoom * $0.magnification)); pinch = 1 })
                } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            bar
        }
        .task(id: isPlaying) { if isPlaying, let seconds { await play(seconds) } }
        .task(id: key) {
            if seconds != nil { guard !isPlaying else { return }; try? await Task.sleep(for: .milliseconds(40)); guard !Task.isCancelled else { return }; let i = await session.filmPicture(), b = await session.filmBoxes(); if !Task.isCancelled { image = i ?? image; boxes = b } }
            else { let i = await session.picture(pixels: 2600), b = await session.boxes(); if !Task.isCancelled { image = i; boxes = b } }
        }
    }

    /// Shows as many pictures as the Mac manages, at the right speed and without sound.
    private func play(_ seconds: Double) async {
        let end = max(0.1, seconds - 0.05); if session.moment >= end - 0.05 { session.moment = 0 }; let from = session.moment, start = ContinuousClock.now
        while !Task.isCancelled {
            let i = await session.filmPicture(), b = await session.filmBoxes(); guard !Task.isCancelled else { return }; image = i ?? image; boxes = b
            let d = (ContinuousClock.now - start).components, t = from + Double(d.seconds) + Double(d.attoseconds) / 1e18; if t >= end { session.moment = end; isPlaying = false; return }
            session.moment = t; try? await Task.sleep(for: .milliseconds(15))
        }
    }
    private func path(_ q: Quad, _ s: CGSize) -> Path { Path { p in p.addLines(q.points.map { CGPoint(x: $0.x * s.width, y: $0.y * s.height) }); p.closeSubpath() } }
    private func overlay(_ size: CGSize) -> some View {
        Canvas { c, s in
            // Filled in one go, so overlapping marks don't hide what is under them.
            var all = Path(); for b in boxes where b.isOn { all.addPath(path(b.quad.wider(0.12), s)) }; c.fill(all, with: .color(EasyTokens.accent.opacity(0.22)))
            for b in boxes {
                let p = path(b.quad.wider(0.12), s), hot = session.hovered == b.finding; if hot { c.fill(p, with: .color((b.isOn ? EasyTokens.accent : .gray).opacity(0.3))) }
                c.stroke(p, with: .color(b.isOn ? EasyTokens.accent : .gray), style: StrokeStyle(lineWidth: hot ? 2.5 : 1, dash: b.isOn ? [] : [4, 3]))
            }
            if let drawn { let r = Path(drawn); c.fill(r, with: .color(EasyTokens.accent.opacity(0.3))); c.stroke(r, with: .color(EasyTokens.accent), lineWidth: 1.5) }
        }
        .contentShape(Rectangle())
        .onContinuousHover { h in if case .active(let p) = h { let f = hit(p, size)?.finding; if session.hovered != f { session.hovered = f } } else { session.hovered = nil } }
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
            guard seconds == nil, hypot(v.translation.width, v.translation.height) > 6 else { return }
            drawn = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y), width: abs(v.translation.width), height: abs(v.translation.height)).intersection(CGRect(origin: .zero, size: size))
        }.onEnded { v in
            if let d = drawn { drawn = nil; if d.width > 6, d.height > 6 { session.cover(CGRect(x: d.minX / size.width, y: d.minY / size.height, width: d.width / size.width, height: d.height / size.height)) } }
            else if let b = hit(v.location, size) { session.toggle(b.finding) }
        })
        .accessibilityHidden(true)      // the same things are in the list
    }
    /// The smallest box under the pointer.
    private func hit(_ p: CGPoint, _ s: CGSize) -> Job.Box? { boxes.filter { path($0.quad, s).contains(p) }.min { $0.quad.bounds.width * $0.quad.bounds.height < $1.quad.bounds.width * $1.quad.bounds.height } }

    @ViewBuilder private var bar: some View {
        HStack(spacing: EasyTokens.space3) {
            if let seconds {
                Button { isPlaying.toggle() } label: { Image(systemName: isPlaying ? "pause.fill" : "play.fill").frame(width: 14) }.keyboardShortcut(.space, modifiers: []).accessibilityLabel(isPlaying ? L("Pause", "Pause") : L("Play", "Abspielen"))
                Slider(value: $session.moment, in: 0...max(0.1, seconds - 0.05)).accessibilityLabel(L("Position in the film", "Stelle im Film"))
                Text(clock(session.moment)).font(EasyTokens.metric).monospacedDigit().foregroundStyle(EasyTokens.inkSecondary)
            } else {
                if pages > 1 {
                    Button { session.page -= 1 } label: { Image(systemName: "chevron.left") }.disabled(session.page == 0).accessibilityLabel(L("Previous page", "Vorige Seite"))
                    Text(L("Page \(session.page + 1) of \(pages)", "Seite \(session.page + 1) von \(pages)")).font(EasyTokens.label).monospacedDigit()
                    Button { session.page += 1 } label: { Image(systemName: "chevron.right") }.disabled(session.page >= pages - 1).accessibilityLabel(L("Next page", "Nächste Seite"))
                }
                Text(session.showsResult ? "" : L("Click a mark to switch it. Drag to cover more.", "Klick auf eine Markierung schaltet sie um. Ziehen, um mehr zu verdecken.")).font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary).lineLimit(1)
                Spacer()
            }
            Button { zoom = max(1, zoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }.disabled(zoom <= 1).accessibilityLabel(L("Smaller", "Kleiner"))
            Button { zoom = min(8, zoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }.disabled(zoom >= 8).accessibilityLabel(L("Larger", "Größer"))
        }
        .buttonStyle(.borderless).padding(.horizontal, EasyTokens.space4).frame(height: 40)
    }
    private func clock(_ t: Double) -> String { String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) }
}

// MARK: Text

struct TextPreview: View {
    @ObservedObject var session: Session
    @State private var parts: [Job.TextPart]?
    @State private var isComplete = true
    @State private var selection = ""
    @State private var file: URL?
    private struct Key: Equatable { var revision: Int, result: Bool }
    /// Files that look different from their text: the copy itself is shown, by Quick Look.
    private var usesQuickLook: Bool { ["docx", "docm", "doc", "dotx", "xlsx", "xlsm", "xls", "pptx", "pptm", "ppt", "rtf", "rtfd", "pages", "numbers", "key", "html", "htm", "svg", "odt"].contains(((session.currentFile?.name ?? "") as NSString).pathExtension.lowercased()) }

    var body: some View {
        VStack(spacing: 0) {
            if session.showsResult, usesQuickLook {
                if let file { QuickLook(url: file) } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else if let parts {
                MarkedText(parts: parts, showsResult: session.showsResult, isMono: isMono, hovered: session.hovered, focus: session.focus, hover: { if session.hovered != $0 { session.hovered = $0 } }, click: { session.toggle($0) }, select: { selection = $0 })
            } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
            HStack {
                if !selection.isEmpty, !session.showsResult { Button(L("Hide “\(short)” everywhere", "„\(short)“ überall entfernen")) { session.hide(selection); selection = "" }.controlSize(.small).mainButton() }
                else { Text(session.showsResult ? "" : isComplete ? L("Click a mark to switch it. Select text to hide more.", "Klick auf eine Markierung schaltet sie um. Text markieren, um mehr zu entfernen.") : L("Long file: only the start and the places with finds are shown.", "Lange Datei: Gezeigt werden nur der Anfang und die Fundstellen.")).font(EasyTokens.hint).foregroundStyle(EasyTokens.inkSecondary) }
                Spacer()
            }.padding(.horizontal, EasyTokens.space4).frame(height: 40)
        }
        .task(id: Key(revision: session.revision, result: session.showsResult)) {
            let p = await session.textParts(); guard !Task.isCancelled else { return }; parts = p.parts; isComplete = p.isComplete
            if session.showsResult, usesQuickLook { file = nil; let u = await session.resultFile(); if !Task.isCancelled { file = u } }
        }
    }
    private var short: String { selection.count > 28 ? selection.prefix(26) + "…" : selection }
    private var isMono: Bool { !["docx", "doc", "pptx", "ppt", "txt", "md", "eml", "msg", "rtf", "pages", "odt", "one", "odp", "key"].contains(((session.currentFile?.name ?? "") as NSString).pathExtension.lowercased()) }
}

struct QuickLook: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView { let v = QLPreviewView(frame: .zero, style: .normal)!; v.shouldCloseWithWindow = false; v.previewItem = url as NSURL; return v }
    func updateNSView(_ v: QLPreviewView, context: Context) { if (v.previewItem as? NSURL) as URL? != url { v.previewItem = url as NSURL } }
    static func dismantleNSView(_ v: QLPreviewView, coordinator: ()) { v.close() }
}

/// Text with clickable marks. A native text view, so long files scroll smoothly and text can be selected.
struct MarkedText: NSViewRepresentable {
    let parts: [Job.TextPart], showsResult: Bool, isMono: Bool, hovered: Int?, focus: (finding: Int, count: Int)
    let hover: (Int?) -> Void, click: (Int) -> Void, select: (String) -> Void
    static let mark = NSAttributedString.Key("finding")

    final class View: NSTextView {
        var onHover: (Int?) -> Void = { _ in }, onClick: (Int) -> Void = { _ in }
        private var area: NSTrackingArea?
        override func updateTrackingAreas() { super.updateTrackingAreas(); if let area { removeTrackingArea(area) }; area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self); addTrackingArea(area!) }
        private func finding(_ e: NSEvent) -> Int? {
            guard let l = layoutManager, let c = textContainer, let s = textStorage, s.length > 0 else { return nil }
            var p = convert(e.locationInWindow, from: nil); p.x -= textContainerOrigin.x; p.y -= textContainerOrigin.y; var part: CGFloat = 0
            let i = l.characterIndex(for: p, in: c, fractionOfDistanceBetweenInsertionPoints: &part); guard i < s.length, l.boundingRect(forGlyphRange: l.glyphRange(forCharacterRange: NSRange(location: i, length: 1), actualCharacterRange: nil), in: c).insetBy(dx: -2, dy: -2).contains(p) else { return nil }
            return s.attribute(MarkedText.mark, at: i, effectiveRange: nil) as? Int
        }
        override func mouseMoved(with e: NSEvent) { let f = finding(e); onHover(f); if f != nil { NSCursor.pointingHand.set() } else { super.mouseMoved(with: e) } }
        override func mouseExited(with e: NSEvent) { onHover(nil); super.mouseExited(with: e) }
        override func mouseDown(with e: NSEvent) { let f = finding(e); super.mouseDown(with: e); if let f, selectedRange().length == 0 { onClick(f) } }
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var places: [Int: NSRange] = [:], signature = 0, hovered: Int?, focus = 0, select: (String) -> Void = { _ in }
        func textViewDidChangeSelection(_ n: Notification) { guard let v = n.object as? NSTextView else { return }; let s = (v.string as NSString).substring(with: v.selectedRange()).trimmingCharacters(in: .whitespacesAndNewlines); DispatchQueue.main.async { self.select(s.count > 1 && s.count < 200 ? s : "") } }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSScrollView(); s.hasVerticalScroller = true; s.hasHorizontalScroller = true; s.automaticallyAdjustsContentInsets = false; s.drawsBackground = false; s.autohidesScrollers = true
        let storage = NSTextStorage(), layout = NSLayoutManager(), box = NSTextContainer(size: NSSize(width: 700, height: CGFloat.greatestFiniteMagnitude)); storage.addLayoutManager(layout); layout.addTextContainer(box); box.widthTracksTextView = true
        let v = View(frame: .zero, textContainer: box); v.isEditable = false; v.isRichText = true; v.drawsBackground = false; v.textContainerInset = NSSize(width: 18, height: 18); v.isVerticallyResizable = true; v.autoresizingMask = [.width]; v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude); v.delegate = context.coordinator
        v.setAccessibilityLabel(L("Text of the file", "Text der Datei")); s.documentView = v; return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        guard let v = s.documentView as? View, let storage = v.textStorage else { return }; let c = context.coordinator; v.onHover = hover; v.onClick = click; c.select = select
        var h = Hasher(); h.combine(showsResult); h.combine(parts.count); for p in parts { h.combine(p.text.utf16.count); for m in p.marks { h.combine(m.range.location); h.combine(m.finding); h.combine(m.isOn); h.combine(m.replacement) } }; let signature = h.finalize()
        if signature != c.signature || storage.length == 0 { c.signature = signature; c.places = [:]; 
            v.layoutManager?.allowsNonContiguousLayout = parts.count > 3000 || (parts.first?.text.utf16.count ?? 0) > 100_000; let y = s.contentView.bounds.origin, isWide = parts.contains(where: \.isRow)
            v.isHorizontallyResizable = isWide; v.textContainer?.widthTracksTextView = !isWide; v.autoresizingMask = isWide ? [] : [.width]; if isWide { v.textContainer?.size = NSSize(width: 20_000, height: CGFloat.greatestFiniteMagnitude) }
            storage.setAttributedString(build(c)); if y.y > 0 { s.contentView.scroll(to: y); s.reflectScrolledClipView(s.contentView) }; c.hovered = nil
        }
        if hovered != c.hovered, let l = v.layoutManager {
            if let old = c.hovered.flatMap({ c.places[$0] }), NSMaxRange(old) <= storage.length { l.removeTemporaryAttribute(.underlineStyle, forCharacterRange: old) }
            c.hovered = hovered; if let now = hovered.flatMap({ c.places[$0] }) { l.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, forCharacterRange: now) }
        }
        if focus.count != c.focus { c.focus = focus.count; if let r = c.places[focus.finding] { v.scrollRangeToVisible(r); v.showFindIndicator(for: r) } }
    }
    private func build(_ c: Coordinator) -> NSAttributedString {
        let out = NSMutableAttributedString(), font = isMono ? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) : NSFont.systemFont(ofSize: 13), style = NSMutableParagraphStyle(); style.lineSpacing = 3; style.paragraphSpacing = isMono ? 1 : 5
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(EasyTokens.ink), .paragraphStyle: style], small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: NSColor(EasyTokens.inkSecondary), .paragraphStyle: style]
        var lastPlace: String?
        for p in parts {
            if let l = p.location, l != lastPlace { out.append(NSAttributedString(string: l + "   ", attributes: small)); lastPlace = l }
            let text = p.text as NSString; var at = 0
            for m in p.marks where m.range.location >= at && NSMaxRange(m.range) <= text.length {
                out.append(NSAttributedString(string: text.substring(with: NSRange(location: at, length: m.range.location - at)), attributes: plain)); var a = plain; a[Self.mark] = m.finding
                let shown = showsResult && m.isOn ? m.replacement ?? "" : text.substring(with: m.range)
                if m.isOn { a[.backgroundColor] = NSColor(EasyTokens.accent).withAlphaComponent(showsResult ? 0.14 : 0.3) } else if !showsResult { a[.underlineStyle] = NSUnderlineStyle.patternDash.rawValue | NSUnderlineStyle.single.rawValue; a[.underlineColor] = NSColor.gray }
                let start = out.length; out.append(NSAttributedString(string: shown, attributes: a)); if c.places[m.finding] == nil { c.places[m.finding] = NSRange(location: start, length: (shown as NSString).length) }; at = NSMaxRange(m.range)
            }
            out.append(NSAttributedString(string: text.substring(from: at) + (p.text.hasSuffix("\n") ? "" : "\n"), attributes: plain))
        }
        return out
    }
}
