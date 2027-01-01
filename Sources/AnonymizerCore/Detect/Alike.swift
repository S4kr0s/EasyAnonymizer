/// Values that begin alike, by their number in a list. In a large table that can be all phone numbers ("+49") or all
/// customers ("KD-"). Comparing each with each would take hours, so many of them are told apart by everything they say.
struct Alike<Character: FixedWidthInteger & UnsignedInteger & Sendable>: Sendable {
    private let few: [Int]; private var lengths: [Int] = [], byText: [UInt64: [Int]] = [:]

    init(_ list: [Int], _ value: (Int) -> [Character]) {
        guard list.count > 12 else { few = list; return }
        few = []; lengths = Set(list.map { value($0).count }).sorted(); for n in list { byText[value(n).reduce(Self.start, Self.mix), default: []].append(n) }
    }
    private static var start: UInt64 { 14_695_981_039_346_656_037 }
    @inline(__always) private static func mix(_ h: UInt64, _ c: Character) -> UInt64 { (h ^ UInt64(c)) &* 1_099_511_628_211 }

    /// Those that can stand at this place. The caller still has to compare them.
    func candidates<S: RandomAccessCollection>(_ text: S, _ at: Int) -> [Int] where S.Element == Character, S.Index == Int {
        guard !lengths.isEmpty else { return few }; var out: [Int] = [], h = Self.start, k = at
        for l in lengths { guard at + l <= text.count else { break }; while k < at + l { h = Self.mix(h, text[k]); k += 1 }; if let n = byText[h] { out += n } }
        return out
    }
}
