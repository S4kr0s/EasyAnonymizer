import AnonymizerCore

@MainActor enum Warmup {
    private(set) static var isDone = false
    private static var task: Task<Void, Never>?
    static func start() { guard task == nil else { return }; task = Task { await TextRecognition.prepare(); isDone = true } }
}
