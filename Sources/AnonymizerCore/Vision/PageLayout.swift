import CoreGraphics
import Foundation

/// How the lines of a picture belong together: paragraphs, forms ("Name:" next to or above its value) and tables.
enum PageLayout {
    struct Line { var line: SeenLine, group: Int, key: String?, column: Int?, isLabel = false }

    /// The direction most of the text runs in: 0 is to the right, a quarter turn is down.
    static func angle(_ lines: [SeenLine], aspect: CGFloat) -> CGFloat {
        var weights: [Int: CGFloat] = [:]; let runs = lines.map { l -> (angle: CGFloat, length: CGFloat) in let dx = (l.quad.b.x - l.quad.a.x) * aspect, dy = l.quad.b.y - l.quad.a.y; return (atan2(dy, dx), hypot(dx, dy)) }
        for r in runs { weights[Int((r.angle * 18 / .pi).rounded()), default: 0] += r.length }
        let main = CGFloat(weights.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 0) * .pi / 18
        var sx: CGFloat = 0, sy: CGFloat = 0; for r in runs where abs(atan2(sin(r.angle - main), cos(r.angle - main))) < 0.2 { sx += cos(r.angle) * r.length; sy += sin(r.angle) * r.length }
        return atan2(sy, sx)
    }
    /// Every line's box, turned so that the text runs from left to right, also on a tilted or sideways page. x and y have the same scale.
    static func boxes(_ lines: [SeenLine], aspect: CGFloat) -> [CGRect] {
        let t = angle(lines, aspect: aspect), c = cos(t), s = sin(t)
        return lines.map { l in let p = l.quad.points.map { q in CGPoint(x: q.x * aspect * c + q.y * s, y: q.y * c - q.x * aspect * s) }; let xs = p.map(\.x), ys = p.map(\.y); return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!) }
    }

    /// Orders lines for reading and says what belongs together.
    static func read(_ lines: [SeenLine], aspect: CGFloat) -> [Line] {
        let all = boxes(lines, aspect: aspect), order = lines.indices.sorted { all[$0].minY < all[$1].minY }, sorted = order.map { lines[$0] }, b = order.map { all[$0] }; var group = Array(sorted.indices)
        func root(_ i: Int) -> Int { var i = i; while group[i] != i { i = group[i] }; return i }
        for i in sorted.indices { for j in sorted.indices.dropFirst(i + 1) {
            let h = min(b[i].height, b[j].height); if b[j].minY - b[i].maxY > h * 1.3 { break }
            guard max(b[i].height, b[j].height) < h * 1.8 else { continue }
            let shared = min(b[i].maxX, b[j].maxX) - max(b[i].minX, b[j].minX), starts = abs(b[i].minX - b[j].minX) < h * 1.5
            if shared > 0, starts || shared > 0.5 * min(b[i].width, b[j].width), b[j].minY > b[i].minY + h * 0.5 { group[root(j)] = root(i) }
        } }
        let (keys, labels) = fields(sorted.map(\.text), b), tops = Dictionary(grouping: sorted.indices, by: root).mapValues { $0.map { b[$0].minY }.min()! }
        return sorted.indices.sorted { (tops[root($0)]!, root($0), b[$0].minY) < (tops[root($1)]!, root($1), b[$1].minY) }.map { Line(line: sorted[$0], group: root($0), key: keys[$0]?.key, column: keys[$0]?.column, isLabel: labels[$0] != nil) }
    }

    /// "GEBURTSTAG / DATE OF BIRTH", "Vor- und Nachname:", "IBAN (für Erstattungen):" → the part that says what the value is. Empty for a known label that says nothing private.
    static func label(_ text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespaces); let colon = s.hasSuffix(":"); if let p = s.range(of: "\\s*\\([^)]*\\)", options: .regularExpression) { s.removeSubrange(p) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " :*.")); guard s.count > 1, s.count < 48, !s.contains(where: \.isNumber), !s.contains("@") else { return nil }
        let parts = [s] + s.components(separatedBy: CharacterSet(charactersIn: "/|,")).map { $0.trimmingCharacters(in: .whitespaces) } + s.components(separatedBy: " und ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -")) } + s.components(separatedBy: " and ")
        for p in parts where !p.isEmpty && p.split(separator: " ").count <= 4 && (p.count < s.count || FieldNames.isExact(p) || colon) { if let c = FieldNames.category(for: p), c != .money, FieldNames.isExact(p) || colon { return p } }
        return parts.contains { FieldNames.isKnown($0) } ? "" : nil
    }

    private static func fields(_ texts: [String], _ b: [CGRect]) -> (keys: [Int: (key: String, column: Int?)], labels: [Int: String]) {
        var keys: [Int: (key: String, column: Int?)] = [:], labels: [Int: String] = [:]; for (i, t) in texts.enumerated() { if let l = label(t) { labels[i] = l } }
        func sameRow(_ i: Int, _ j: Int) -> Bool { abs(b[i].midY - b[j].midY) < min(b[i].height, b[j].height) * 0.6 }
        // Tables: a row with at least three titles, two of them known.
        var headers: Set<Int> = [], columns = 0
        for i in texts.indices where labels[i] != nil && !headers.contains(i) {
            let row = texts.indices.filter { sameRow(i, $0) }.sorted { b[$0].minX < b[$1].minX }; guard row.count >= 3, row.filter({ labels[$0] != nil }).count * 2 >= row.count, row.filter({ labels[$0] != nil && !texts[$0].hasSuffix(":") }).count >= 2 else { continue }
            headers.formUnion(row); var bottom = b[i].maxY; let below = texts.indices.filter { b[$0].minY > b[i].midY + b[i].height * 0.4 }.sorted { b[$0].minY < b[$1].minY }
            for j in below {
                // The table ends at a large gap or where a line runs over several columns.
                guard b[j].minY - bottom < b[i].height * 4 else { break }; let mid = row.lastIndex { b[$0].minX - b[i].height * 0.8 <= b[j].minX } ?? 0
                if mid + 1 < row.count, b[j].maxX > b[row[mid + 1]].maxX { continue }
                bottom = max(bottom, b[j].maxY); let l = labels[row[mid]]; keys[j] = (l.map { $0.isEmpty ? texts[row[mid]] : $0 } ?? texts[row[mid]], columns + mid)
            }
            columns += row.count
        }
        for i in keys.keys { labels[i] = nil }
        // Forms: the value stands right of its label or below it.
        let ids = texts.contains { $0.range(of: "ausweis|passport|reisepass|identity card|führerschein|driving licen[cs]e|<<<", options: [.regularExpression, .caseInsensitive]) != nil }
        for (i, l) in labels where !headers.contains(i) && !l.isEmpty {
            let h = b[i].height, right = texts.indices.filter { $0 != i && b[$0].minX > b[i].maxX - h * 0.3 && abs(b[i].midY - b[$0].midY) < max(h, b[$0].height) * 0.75 }.min { b[$0].minX < b[$1].minX }
            let under = texts.indices.filter { $0 != i && b[$0].minY > b[i].midY && b[$0].minY - b[i].maxY < h * 1.2 && abs(b[$0].minX - b[i].minX) < h * 1.5 }.min { b[$0].minY < b[$1].minY }
            let next = texts[i].hasSuffix(":") ? right ?? under : under.flatMap { labels[$0] == nil ? $0 : nil } ?? right
            if let n = next, labels[n] == nil, keys[n] == nil { keys[n] = (l, nil) }
        }
        if ids { for i in texts.indices where keys[i] == nil && texts[i].range(of: "^(?=(?:.*\\d){2})[A-Z0-9]{8,10}$", options: .regularExpression) != nil { keys[i] = ("id number", nil) } }
        return (keys, labels)
    }
}
