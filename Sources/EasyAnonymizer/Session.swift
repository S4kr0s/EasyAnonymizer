import AnonymizerCore
import AppKit
import SwiftUI

/// Runs a job away from the main thread, one step at a time.
actor Runner {
    let job: Job
    init(_ urls: [URL], _ options: Options) { job = Job(urls: urls, options: options) }
    func run<T: Sendable>(_ work: @Sendable (Job) throws -> T) rethrows -> T { try work(job) }
    func read(_ p: @escaping @Sendable (Double, String) -> Void) async throws { try await job.read(progress: p) }
    func find(_ o: Options, _ p: @escaping @Sendable (Double) -> Void) async { await job.find(options: o, progress: p) }
    func save(to folder: URL?, _ p: @escaping @Sendable (Double, String) -> Void) async throws -> Job.Result { try await job.save(to: folder, progress: p) }
    func filmPicture(_ node: Int, _ t: Double, _ covered: Bool) async -> CGImage? { await job.filmPicture(node: node, at: t, covered: covered) }
    func preview(_ node: Int) async throws -> FileOutput? { try await job.preview(node: node) }
}

/// One window: from the drop to the finished copy.
@MainActor final class Session: ObservableObject {
    enum Phase: Equatable { case drop, working, review, done, failed(String, again: Bool)
        static func failed(_ e: any Error) -> Phase { .failed(e.localizedDescription, again: (e as? AnonymizerError)?.isTemporary ?? false) }
    }
    struct FileRow: Identifiable, Equatable { var id: Int; var name: String; var depth: Int; var kind: Job.PreviewKind; var found: Int }

    @Published private(set) var phase = Phase.drop
    /// Called before the phase changes, while the old screen is still up.
    var willShow: (Phase) -> Void = { _ in }
    @Published private(set) var progress = 0.0
    @Published private(set) var step = ""
    @Published private(set) var findings: [Finding] = []
    @Published private(set) var replacements: [Int: String] = [:]
    @Published private(set) var files: [FileRow] = []
    @Published private(set) var notes: [String] = []
    @Published private(set) var plan = Plan()
    @Published private(set) var isFinding = false
    @Published private(set) var usedModel = false
    @Published private(set) var result: Job.Result?
    @Published var options: Options
    @Published var wish = ""
    @Published var node = 0
    @Published var page = 0
    @Published var moment = 0.0
    @Published var showsResult = false
    /// The finding the pointer is on, marked in the list and in the picture.
    @Published var hovered: Int?
    /// Counts every change that alters the preview.
    @Published private(set) var revision = 0
    @Published private(set) var focus: (finding: Int, count: Int) = (-1, 0)

    private(set) var urls: [URL] = []
    private(set) var isQuick = false
    private var runner: Runner?
    private var task: Task<Void, Never>?
    private let settings: Settings

    init(settings: Settings) { self.settings = settings; options = settings.options }

    var title: String { urls.isEmpty ? "EasyAnonymizer" : urls.count == 1 ? urls[0].lastPathComponent : L("\(urls.count) files", "\(urls.count) Dateien") }
    var activeCount: Int { visibleFindings.filter(\.isOn).count }
    var hasFaces: Bool { findings.contains { $0.category == .face } }
    var hasText: Bool { findings.contains { $0.occurrences.contains { if case .text = $0.place { return true }; return false } } }
    /// Only pictures and pages: text there gets a bar, whatever the style.
    var hasTextFiles: Bool { files.contains { $0.kind == .text } }
    /// People without a visible face only matter when whole people are covered.
    var visibleFindings: [Finding] { findings.filter { !($0.category == .face && $0.isUnsure && options.faceCover != .person) } }
    var currentFile: FileRow? { files.first { $0.id == node } }

    // MARK: The way through

    func start(_ urls: [URL], quick: Bool) {
        guard !urls.isEmpty else { return }
        task?.cancel(); self.urls = urls; isQuick = quick; options = settings.options; wish = options.instruction; result = nil; findings = []; files = []; node = 0; page = 0; moment = 0; showsResult = false; show(.working); progress = 0; step = L("Opening", "Öffnen")
        let runner = Runner(urls, options), options = options; self.runner = runner
        task = Task {
            do {
                try await runner.read { p, name in Task { @MainActor in self.advance(p * 0.7, name) } }
                await runner.find(options) { p in Task { @MainActor in self.advance(0.7 + p * 0.3, L("Looking for private details", "Private Angaben suchen")) } }
                try Task.checkCancellation(); await refresh(everything: true)
                if quick { await write(to: nil) } else { show(.review) }
            } catch is CancellationError { reset() } catch { show(.failed(error)) }
        }
    }
    func show(_ p: Phase) { willShow(p); phase = p }
    private func advance(_ p: Double, _ s: String) { guard phase == .working else { return }; progress = max(progress, p); if !s.isEmpty { step = s } }
    func cancel() { task?.cancel(); if result == nil, !findings.isEmpty, !isQuick { show(.review) } else { reset() } }
    func reset() { task?.cancel(); runner = nil; urls = []; findings = []; files = []; result = nil; show(.drop) }
    func tryAgain() { start(urls, quick: isQuick) }
    func backToReview() { result = nil; isQuick = false; show(.review) }

    func save(to folder: URL? = nil) { task = Task { await write(to: folder ?? settings.saveFolder) } }
    private func write(to folder: URL?) async {
        guard let runner else { return }; show(.working); progress = 0; step = L("Writing", "Schreiben")
        do {
            let r = try await runner.save(to: folder ?? settings.saveFolder) { p, s in Task { @MainActor in self.advance(p, s) } }
            try Task.checkCancellation(); result = r; show(.done)
        } catch is CancellationError { show(.review) } catch { show(.failed(error)) }
    }

    private func refresh(everything: Bool = false) async {
        guard let runner else { return }
        let r = await runner.run { j in (j.findings, j.replacements(), j.notes, j.plan, j.usedModel) }
        findings = r.0; replacements = r.1; notes = r.2; plan = r.3; usedModel = r.4; revision += 1
        guard everything else { return }
        files = await runner.run { j in
            var depth: [Int: Int] = [:]
            return j.nodes.map { n in depth[n.id] = n.parent.map { depth[$0]! + 1 } ?? 0; return FileRow(id: n.id, name: n.name, depth: depth[n.id]!, kind: j.previewKind(n.id), found: j.findings.filter { $0.occurrences.contains { $0.file == n.id } }.count) }
        }
        if !files.contains(where: { $0.id == node && $0.kind != .nothing }) { node = (files.first { $0.kind != .nothing && $0.found > 0 } ?? files.first { $0.kind != .nothing } ?? files.first)?.id ?? 0 }
    }

    // MARK: Choices

    private func change(_ work: @escaping @Sendable (Job) -> Void) { guard let runner else { return }; Task { await runner.run(work); await refresh() } }
    func set(_ id: Int, on: Bool) { if let i = findings.firstIndex(where: { $0.id == id }) { findings[i].isOn = on }; change { $0.set(id, on: on) } }
    func toggle(_ id: Int) { if let f = findings.first(where: { $0.id == id }) { set(id, on: !f.isOn) } }
    func set(_ c: AnonymizerCore.Category, on: Bool) {
        let ids = visibleFindings.filter { $0.category == c }.map(\.id); for i in findings.indices where ids.contains(findings[i].id) { findings[i].isOn = on }
        change { j in for i in ids { j.set(i, on: on) } }
    }
    func setStyle(_ s: Style) { options.style = s; change { $0.setStyle(s) } }
    func setFaceCover(_ c: FaceCover) { options.faceCover = c; change { $0.setFaceCover(c) } }
    func setRenames(_ on: Bool) { options.renamesFiles = on; change { $0.setRenames(on) } }
    func hide(_ word: String) { change { $0.hide(word) } }
    func cover(_ rect: CGRect) { let node = node, page = page; change { $0.cover(node: node, page: page, rect: rect) } }

    /// Reads the wish and searches again.
    func applyWish() {
        guard let runner, !isFinding, wish != options.instruction else { return }
        options.instruction = wish; isFinding = true; progress = 0; let options = options
        Task { await runner.find(options) { p in Task { @MainActor in self.progress = p } }; await refresh(everything: true); isFinding = false }
    }
    /// Makes the choices of this file the standard for the quick way.
    func keepAsStandard() {
        var o = options; o.instruction = wish
        for c in Set(findings.map(\.category)) where c != .custom { let f = visibleFindings.filter { $0.category == c }; guard !f.isEmpty else { continue }; if f.allSatisfy({ !$0.isOn }) { o.categories.remove(c) } else if f.contains(where: \.isOn) { o.categories.insert(c) } }
        settings.options = o
    }

    /// Shows a finding in the preview.
    func show(_ id: Int) {
        guard let runner, let f = findings.first(where: { $0.id == id }) else { return }
        let target = f.occurrences.contains { $0.file == node } ? node : f.occurrences.first { o in files.contains { $0.id == o.file } }?.file
        guard let target else { return }; showsResult = false
        Task {
            let (p, m) = await runner.run { ($0.firstPage(id, node: target), $0.firstMoment(id, node: target)) }
            if node != target { node = target; page = 0; moment = 0 }; if let m { moment = m } else if let p { page = p }; focus = (id, focus.count + 1)
        }
    }

    // MARK: What the preview shows

    func picture(pixels: CGFloat) async -> CGImage? { guard let runner else { return nil }; let n = node, p = page, c = showsResult; return await runner.run { $0.picture(node: n, page: p, pixels: pixels, covered: c) } }
    func boxes() async -> [Job.Box] { guard let runner, !showsResult else { return [] }; let n = node, p = page; return await runner.run { $0.boxes(node: n, page: p) } }
    func filmPicture() async -> CGImage? { await runner?.filmPicture(node, moment, showsResult) }
    func filmBoxes() async -> [Job.Box] { guard let runner, !showsResult else { return [] }; let n = node, t = moment; return await runner.run { $0.filmBoxes(node: n, at: t) } }
    func textParts() async -> (parts: [Job.TextPart], isComplete: Bool) { guard let runner else { return ([], true) }; let n = node; return await runner.run { $0.textParts(node: n) } }
    /// The finished file in a temporary place, for Quick Look.
    func resultFile() async -> URL? {
        guard let runner, let row = currentFile, let out = try? await runner.preview(node) else { return nil }
        let folder = WorkFolder.make()
        let u = folder.appendingPathComponent((row.name as NSString).lastPathComponent); let v = out.newExtension.map { u.deletingPathExtension().appendingPathExtension($0) } ?? u
        do { try out.write(to: v); return v } catch { return nil }
    }
}
