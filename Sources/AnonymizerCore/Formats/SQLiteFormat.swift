import CArchive
import Foundation
import SQLite3

/// Databases of apps and websites. Values are changed with SQL and the file is packed again, so no deleted row survives.
final class SQLiteFile: OpenFile, @unchecked Sendable {
    private struct Cell { var table: Int, column: Int, row: Int64, isBlob = false }
    /// `key` is the column that is the row number itself; `links` says which columns point to another table.
    /// `order` is set for a table WITHOUT ROWID: its rows are counted in this order.
    private struct Table { var name: String, columns: [String], isSearch: Bool, key: Int?, links: [Int: (table: String, column: String)], order: String? }
    private var tables: [Table] = [], schema: [(unit: Int, type: String, name: String, range: NSRange)] = [], definitions: [String: String] = [:], cells: [Cell] = [], blobs: [Cell] = []
    private let file: URL, folder: URL, wal: URL?
    private static let maxCells = 3_000_000

    init(_ data: Data, name: String, context: ReadContext, url: URL? = nil) throws {
        folder = context.workFolder; file = folder.appendingPathComponent("db-\(UUID().uuidString).sqlite"); try data.write(to: file)
        // Recent changes wait in a second file next to the database.
        if let u = url.map({ URL(fileURLWithPath: $0.path + "-wal") }), FileManager.default.fileExists(atPath: u.path) { wal = URL(fileURLWithPath: file.path + "-wal"); try? FileManager.default.copyItem(at: u, to: wal!) } else { wal = nil }
        super.init()
        var db: OpaquePointer?; defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw AnonymizerError.unreadable(name) }
        sqlite3_exec(db, "PRAGMA journal_mode=DELETE", nil, nil, nil)
        var names: [(String, String)] = []
        guard Self.query(db, "SELECT name, coalesce(sql,'') FROM sqlite_master WHERE type='table'", { names.append((Self.text($0, 0), Self.text($0, 1))) }) else { throw AnonymizerError.unreadable(name) }
        let virtual = names.filter { $0.1.uppercased().hasPrefix("CREATE VIRTUAL") }.map(\.0)
        var columnIDs = 0
        for (t, sql) in names where !t.hasPrefix("sqlite_") {
            let isVirtual = virtual.contains(t)
            if virtual.contains(where: { v in t.hasPrefix(v + "_") && ["content", "data", "idx", "docsize", "config", "segments", "segdir", "stat", "node", "parent", "rowid"].contains(String(t.dropFirst(v.count + 1))) }) { continue }
            var columns: [String] = [], keys: [Int] = [], types: [String] = []; _ = Self.query(db, "PRAGMA table_info(\(Self.quote(t)))") { if sqlite3_column_int($0, 5) > 0 { keys.append(columns.count) }; types.append(Self.text($0, 2).uppercased()); columns.append(Self.text($0, 1)) }
            guard !columns.isEmpty else { continue }
            var links: [Int: (table: String, column: String)] = [:]; _ = Self.query(db, "PRAGMA foreign_key_list(\(Self.quote(t)))") { s in if let c = columns.firstIndex(of: Self.text(s, 3)) { links[c] = (Self.text(s, 2), Self.text(s, 4)) } }
            // A link without a column name means the other table's key.
            for (c, l) in links where l.column.isEmpty { _ = Self.query(db, "PRAGMA table_info(\(Self.quote(l.table)))") { if sqlite3_column_int($0, 5) > 0 { links[c] = (l.table, Self.text($0, 1)) } } }
            let order = !isVirtual && !Self.query(db, "SELECT rowid FROM \(Self.quote(t)) LIMIT 0", { _ in }) && !keys.isEmpty ? keys.map { Self.quote(columns[$0]) }.joined(separator: ", ") : nil; var count: Int64 = 0
            let index = tables.count; tables.append(Table(name: t, columns: columns, isSearch: isVirtual && sql.lowercased().contains("fts"), key: order == nil && keys.count == 1 && types[keys[0]] == "INTEGER" ? keys[0] : nil, links: links, order: order))
            let base = columnIDs; columnIDs += columns.count; 
            // "n REFERENCES people(phone)" holds phone numbers, whatever its own name is.
            let titles = columns.enumerated().map { c, n in FieldNames.category(for: n) == nil ? links[c].map(\.column) ?? n : n }, known = titles.map { FieldNames.category(for: $0) != nil }
            let ok = Self.query(db, "SELECT \(order == nil ? "rowid" : "0"), \(columns.map(Self.quote).joined(separator: ", ")) FROM \(Self.quote(t))\(order.map { " ORDER BY \($0)" } ?? "")") { s in
                guard cells.count < Self.maxCells else { return }; count += 1; let row = order == nil ? sqlite3_column_int64(s, 0) : count
                for (c, column) in titles.enumerated() {
                    switch sqlite3_column_type(s, Int32(c + 1)) {
                    case SQLITE_TEXT: let v = Self.text(s, Int32(c + 1)); guard !v.isEmpty else { continue }; units.append(TextUnit(v, role: TextUnit.valueRole(v), key: column, flow: -1, column: base + c)); cells.append(Cell(table: index, column: c, row: row))
                    case SQLITE_INTEGER, SQLITE_FLOAT: guard known[c] else { continue }; var u = TextUnit(Self.text(s, Int32(c + 1)), role: .value, key: column, flow: -1, column: base + c); u.isNumber = true; units.append(u); cells.append(Cell(table: index, column: c, row: row))
                    case SQLITE_BLOB: let n = Int(sqlite3_column_bytes(s, Int32(c + 1)))
                        // A short one is a text, or too short to be anything.
                        if n > 2, n <= 40, let p = sqlite3_column_blob(s, Int32(c + 1)), let v = String(validating: UnsafeRawBufferPointer(start: p, count: n), as: UTF8.self), !v.unicodeScalars.contains(where: { $0.value < 32 && $0.value != 10 && $0.value != 13 && $0.value != 9 }) { units.append(TextUnit(v, role: TextUnit.valueRole(v), key: column, flow: -1, column: base + c)); cells.append(Cell(table: index, column: c, row: row, isBlob: true)); continue }
                        guard n > 40, let p = sqlite3_column_blob(s, Int32(c + 1)), children.count < 5000 else { continue }; blobs.append(Cell(table: index, column: c, row: row)); children.append(ChildFile(name: "\(t).\(column) \(row)", data: Data(bytes: p, count: n)))
                    default: break
                    }
                }
            }
            if !ok { coverage = .partial; notes.append(L("The table “\(t)” could not be read.", "Die Tabelle „\(t)“ konnte nicht gelesen werden.")) }
        }
        // Texts in the plan of the database, such as DEFAULT 'anna@example.com'.
        let literal = try! NSRegularExpression(pattern: "'((?:[^']|''){3,})'")
        _ = Self.query(db, "SELECT type, name, sql FROM sqlite_master WHERE sql LIKE '%''%'") { s in
            let type = Self.text(s, 0), n = Self.text(s, 1), sql = Self.text(s, 2); definitions["\(type)|\(n)"] = sql; guard !sql.uppercased().hasPrefix("CREATE VIRTUAL") else { return }
            for m in literal.matches(in: sql, range: NSRange(location: 0, length: (sql as NSString).length)) { schema.append((units.count, type, n, m.range(at: 1))); units.append(TextUnit((sql as NSString).substring(with: m.range(at: 1)), role: .value, flow: -1)) }
        }
        if cells.count >= Self.maxCells { coverage = .partial; notes.append(L("Very large database: only the first \(Self.maxCells) values were checked.", "Sehr große Datenbank: Nur die ersten \(Self.maxCells) Werte wurden geprüft.")) }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static func quote(_ s: String) -> String { "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"" }
    private static func text(_ s: OpaquePointer?, _ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
    private static func query(_ db: OpaquePointer?, _ sql: String, _ row: (OpaquePointer?) -> Void) -> Bool {
        var s: OpaquePointer?; guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { return false }; defer { sqlite3_finalize(s) }
        while true { let r = sqlite3_step(s); if r == SQLITE_ROW { row(s) } else { return r == SQLITE_DONE } }
    }

    override func write(_ edits: Edits) async throws -> FileOutput {
        let copy = folder.appendingPathComponent("db-\(UUID().uuidString).sqlite"); try FileManager.default.copyItem(at: file, to: copy); defer { try? FileManager.default.removeItem(at: copy) }
        var db: OpaquePointer?; guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw AnonymizerError.unreadable("SQLite") }; defer { sqlite3_close(db) }
        for sql in ["PRAGMA foreign_keys=OFF", "PRAGMA secure_delete=ON"] { sqlite3_exec(db, sql, nil, nil, nil) }
        func changed(_ unit: Int) -> String { let m = (units[unit].text as NSString).mutableCopy() as! NSMutableString; for e in (edits.texts[unit] ?? []).sorted(by: { $0.range.location > $1.range.location }) { m.replaceCharacters(in: e.range, with: e.replacement) }; return m as String }
        var plans: [String: String] = [:]
        for s in schema.reversed() where edits.texts[s.unit] != nil { let k = "\(s.type)|\(s.name)"; plans[k] = ((plans[k] ?? definitions[k]!) as NSString).replacingCharacters(in: s.range, with: changed(s.unit).replacingOccurrences(of: "'", with: "''")) }
        // Triggers would log the change, with the old value.
        var triggers: [(String, String)] = []; _ = Self.query(db, "SELECT name, sql FROM sqlite_master WHERE type='trigger'") { triggers.append((Self.text($0, 0), plans["trigger|\(Self.text($0, 0))"] ?? Self.text($0, 1))) }
        for t in triggers { sqlite3_exec(db, "DROP TRIGGER \(Self.quote(t.0))", nil, nil, nil) }
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        var statements: [String: OpaquePointer] = [:], copies: [Int: String] = [:], touched: Set<Int> = []; defer { statements.values.forEach { sqlite3_finalize($0) } }
        enum Value { case int(Int64), real(Double), text(String), blob(Data) }
        func update(_ c: Cell, _ value: Value, old: String? = nil) throws {
            let t = tables[c.table], key = "\(c.table).\(c.column)"; touched.insert(c.table)
            if statements[key] == nil { var s: OpaquePointer?; guard sqlite3_prepare_v2(db, "UPDATE \(Self.quote(copies[c.table] ?? t.name)) SET \(Self.quote(t.columns[c.column]))=?1 WHERE rowid=?2", -1, &s, nil) == SQLITE_OK, let s else { throw AnonymizerError.unreadable(t.name) }; statements[key] = s }
            let s = statements[key]!
            func attempt(_ v: Value) -> Int32 {
                switch v { case .int(let i): sqlite3_bind_int64(s, 1, i); case .real(let d): sqlite3_bind_double(s, 1, d); case .text(let x): sqlite3_bind_text(s, 1, x, -1, Self.transient); case .blob(let d): _ = d.withUnsafeBytes { sqlite3_bind_blob(s, 1, $0.baseAddress, Int32(d.count), Self.transient) } }
                sqlite3_bind_int64(s, 2, c.row); let r = sqlite3_step(s); sqlite3_reset(s); return r
            }
            var r = attempt(value)
            // The database has rules: no two equal values, or not longer than so many letters.
            if r == SQLITE_CONSTRAINT, case .text(let new) = value, let old {
                let shape = String(old.map { $0.isLetter ? "X" : $0.isNumber ? "0" : $0 }), n = String(c.row, radix: 36, uppercase: true)
                for other in [String(new.prefix(old.count)), shape, String(shape.dropLast(n.count)) + n, "\(c.row)"] where r == SQLITE_CONSTRAINT && other != old { r = attempt(.text(other)) }
                if r == SQLITE_CONSTRAINT { sqlite3_exec(db, "PRAGMA ignore_check_constraints=ON", nil, nil, nil); r = attempt(.text("\(new) \(c.row)")); sqlite3_exec(db, "PRAGMA ignore_check_constraints=OFF", nil, nil, nil) }
            }
            guard r == SQLITE_DONE, sqlite3_changes(db) > 0 else { throw AnonymizerError.unreadable(t.name) }
        }
        // Tables without row numbers are changed in a copy that has them.
        for i in Set(edits.texts.keys.filter { $0 < cells.count }.map { cells[$0].table } + edits.children.map { blobs[$0.key].table }) { if let order = tables[i].order {
            let n = "easyanonymizer_\(i)"; guard sqlite3_exec(db, "CREATE TABLE \(n) AS SELECT \(tables[i].columns.map(Self.quote).joined(separator: ", ")) FROM \(Self.quote(tables[i].name)) ORDER BY \(order)", nil, nil, nil) == SQLITE_OK else { throw AnonymizerError.unreadable(tables[i].name) }; copies[i] = n
        } }
        // Row numbers change last: every other change finds its row by them. New ones must not meet a row that stays.
        var keyed: [(cell: Cell, new: Int64)] = [], moved: [String: [Int64: Int64]] = [:]
        for unit in edits.texts.keys.sorted() where unit < cells.count { let c = cells[unit]; if tables[c.table].key == c.column, let new = Int64(changed(unit)) { keyed.append((c, new)) } }
        for (t, list) in Dictionary(grouping: keyed.indices, by: { keyed[$0].cell.table }) {
            var used: Set<Int64> = [], leaving = Set(list.map { keyed[$0].cell.row }); _ = Self.query(db, "SELECT rowid FROM \(Self.quote(tables[t].name))") { let r = sqlite3_column_int64($0, 0); if !leaving.contains(r) { used.insert(r) } }
            var map: [Int64: Int64] = [:]; for k in list { while !used.insert(keyed[k].new).inserted || leaving.contains(keyed[k].new) { keyed[k].new += 1 }; map[keyed[k].cell.row] = keyed[k].new }; leaving = []
            moved["\(tables[t].name.lowercased())|\(tables[t].columns[tables[t].key!].lowercased())"] = map
        }
        for unit in edits.texts.keys.sorted() where unit < cells.count {
            let c = cells[unit], t = tables[c.table]; guard t.key != c.column else { continue }; let new = changed(unit)
            if units[unit].isNumber {
                if let l = t.links[c.column], let old = Int64(units[unit].text), let to = moved["\(l.table.lowercased())|\(l.column.lowercased())"]?[old] { try update(c, .int(to)) }
                else { try update(c, Int64(new).map { .int($0) } ?? .real(Double(new) ?? 0)) }
            } else { try update(c, c.isBlob ? .blob(Data(new.utf8)) : .text(new), old: units[unit].text) }
        }
        for (c, new) in edits.children { try update(blobs[c], .blob(try new.data())) }
        for (k, item) in keyed.enumerated() { try update(item.cell, .int(-Int64(k) - 1_000_000_000_000)) }
        for (k, item) in keyed.enumerated() { var c = item.cell; c.row = -Int64(k) - 1_000_000_000_000; try update(c, .int(item.new)) }
        statements.values.forEach { sqlite3_finalize($0) }; statements = [:]
        for (i, n) in copies { let t = Self.quote(tables[i].name), c = tables[i].columns.map(Self.quote).joined(separator: ", "); guard sqlite3_exec(db, "DELETE FROM \(t); INSERT INTO \(t)(\(c)) SELECT \(c) FROM \(n); DROP TABLE \(n)", nil, nil, nil) == SQLITE_OK else { throw AnonymizerError.unreadable(tables[i].name) } }
        if !plans.isEmpty {
            _ = unlock_schema(db)
            sqlite3_exec(db, "PRAGMA writable_schema=ON", nil, nil, nil); var s: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE sqlite_master SET sql=?1 WHERE type=?2 AND name=?3", -1, &s, nil) == SQLITE_OK { for (k, sql) in plans where !k.hasPrefix("trigger|") { let p = k.components(separatedBy: "|"); sqlite3_bind_text(s, 1, sql, -1, Self.transient); sqlite3_bind_text(s, 2, p[0], -1, Self.transient); sqlite3_bind_text(s, 3, p.dropFirst().joined(separator: "|"), -1, Self.transient); sqlite3_step(s); sqlite3_reset(s) } }
            sqlite3_finalize(s); sqlite3_exec(db, "PRAGMA writable_schema=OFF", nil, nil, nil)
        }
        for t in touched where tables[t].isSearch { let q = Self.quote(tables[t].name); sqlite3_exec(db, "INSERT INTO \(q)(\(q)) VALUES('optimize')", nil, nil, nil) }
        for (i, t) in tables.enumerated() where t.isSearch && !touched.contains(i) { let q = Self.quote(t.name); sqlite3_exec(db, "INSERT INTO \(q)(\(q)) VALUES('rebuild')", nil, nil, nil) }
        guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw AnonymizerError.unreadable("SQLite") }
        for t in triggers { sqlite3_exec(db, t.1, nil, nil, nil) }
        guard sqlite3_exec(db, "VACUUM", nil, nil, nil) == SQLITE_OK else { throw AnonymizerError.unreadable("SQLite") }
        return FileOutput(try Data(contentsOf: copy))
    }
    override func location(unit: Int) -> String? { unit >= cells.count ? L("Structure of the database", "Aufbau der Datenbank") : "\(tables[cells[unit].table].name) › \(tables[cells[unit].table].columns[cells[unit].column])" }
}
