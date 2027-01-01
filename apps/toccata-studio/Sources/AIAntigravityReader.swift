import Foundation
import SQLite3

/// Antigravity stores one SQLite file per conversation. CLI versions can also
/// write usage to the transcript before the step metadata has been updated.
enum AIAntigravityReader {
    private struct Step: Decodable {
        let stepIndex: Int64
        let source, createdAt: String
        let model: String?
        let inputTokens, outputTokens: UInt32
        let cacheReadTokens, cacheWriteTokens: UInt32?
    }

    static func transcript(_ url: URL) throws -> [Int64: AIUsageRecord] {
        let conversation = url.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().lastPathComponent
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var steps: [Int64: AIUsageRecord] = [:]
        try AIJSONL.forEachLine(in: url) { line in
            guard let step = try? decoder.decode(Step.self, from: line),
                  step.source == "MODEL", step.stepIndex >= 0,
                  let time = AIJSONL.timestamp(step.createdAt), time > 0 else { return }
            let input = Int(step.inputTokens), output = Int(step.outputTokens)
            let read = Int(step.cacheReadTokens ?? 0), write = Int(step.cacheWriteTokens ?? 0)
            guard input + output + read + write > 0 else { return }
            // The writer may append an updated version of the same step.
            steps[step.stepIndex] = AIUsageRecord(id: "step:\(conversation):\(step.stepIndex)", timeMs: time,
                input: input, output: output, cacheRead: read, cacheWrite: write, model: step.model)
        }
        return steps
    }

    static func database(_ url: URL, transcript log: URL? = nil) throws -> [AIUsageRecord] {
        try Task.checkCancellation()
        var logged = try log.map(transcript) ?? [:]
        let db = try Database(url: url)
        let cascade = url.deletingPathExtension().lastPathComponent
        return try db.readSnapshot {
            // Older CLI stores may have only a transcript and a partial schema.
            if !logged.isEmpty {
                let steps = try db.query("PRAGMA table_info(steps)") { columnText($0, 1) }
                if !steps.contains("idx") || !steps.contains("metadata") { return Array(logged.values) }
            }
            var models: [Int64: String] = [:]
            let columns = try db.query("PRAGMA table_info(gen_metadata)") { columnText($0, 1) }
            if columns.contains("idx") && columns.contains("data") {
                try scan(db, table: "gen_metadata", column: "data") { index, data in
                    guard let generation = Fields(data, keep: [1])?.message(1, keep: [19, 21, 22]) else { return }
                    for field in [19, 21, 22] {
                        if let model = AIUsageRecord.normalizedModel(generation.text(field)) {
                            models[index] = model
                            break
                        }
                    }
                }
            }

            var records: [String: AIUsageRecord] = [:]
            try scan(db, table: "steps", column: "metadata") { index, data in
                guard let step = Fields(data, keep: [1, 9, 20]) else { return }
                let link = step.message(20, keep: [3, 4])
                // Forked conversations can include copies of the parent's steps.
                if let origin = link?.text(4), origin != cascade {
                    logged.removeValue(forKey: index)
                    return
                }
                // Proto3 omits the integer for the first (index zero) generation.
                let model = link.flatMap { models[$0.numbers[3] ?? 0] } ?? logged[index]?.model
                if let row = logged[index], model != row.model {
                    logged[index] = AIUsageRecord(id: row.id, timeMs: row.timeMs, input: row.input, output: row.output,
                                                  cacheRead: row.cacheRead, cacheWrite: row.cacheWrite, model: model)
                }
                guard let usage = step.message(9, keep: [2, 3, 4, 5, 9, 10, 11]),
                      let timestamp = step.message(1, keep: [1, 2]),
                      let seconds = timestamp.numbers[1], (1...253_402_300_799).contains(seconds),
                      (timestamp.numbers[2] ?? 0) < 1_000_000_000,
                      usage.numbers.values.allSatisfy({ $0 <= Int32.max }) else { return }
                let id = usage.text(11).map { "response:" + $0 } ?? "step:\(cascade):\(index)"
                let time = seconds * 1000 + (timestamp.numbers[2] ?? 0) / 1_000_000
                func count(_ field: Int) -> Int { Int(usage.numbers[field] ?? 0) }
                let input = count(2), write = count(4), read = count(5)
                // Input is uncached. Output already combines thinking and visible tokens.
                let output = usage.numbers[3] == nil ? count(9) + count(10) : count(3)
                guard input + output + read + write > 0 else { return }
                logged.removeValue(forKey: index)
                records[id] = AIUsageRecord(id: id, timeMs: time, input: input, output: output,
                                            cacheRead: read, cacheWrite: write, model: model)
            }
            return Array(records.values) + logged.values
        }
    }

    private static func scan(_ db: Database, table: String, column: String,
                             consume: (Int64, Data) -> Void) throws {
        let sql = """
            SELECT idx, \(column) FROM \(table)
            WHERE idx > ? AND typeof(\(column)) = 'blob' AND length(\(column)) BETWEEN 1 AND 16777216
            ORDER BY idx LIMIT 128
            """
        var cursor: Int64 = -1
        while true {
            try Task.checkCancellation()
            let batch = try db.query(sql, params: [cursor]) { row -> Int64 in
                let index = columnInt64(row, 0)
                if let pointer = sqlite3_column_blob(row, 1) {
                    consume(index, Data(bytes: pointer, count: Int(sqlite3_column_bytes(row, 1))))
                }
                return index
            }
            guard batch.count == 128, let next = batch.last, next > cursor else { return }
            cursor = next
        }
    }

    /// A shallow protobuf projection. Skip unrelated fields by wire length without
    /// decoding strings or descending into arbitrary nested messages.
    private struct Fields {
        var numbers: [Int: Int64] = [:]
        var bytes: [Int: Data] = [:]

        init?(_ data: Data, keep: Set<Int>) {
            var cursor = data.startIndex
            func integer() -> Int64? {
                var value: Int64 = 0
                for shift in stride(from: 0, through: 56, by: 7) {
                    guard cursor < data.endIndex else { return nil }
                    let byte = data[cursor]
                    cursor += 1
                    value |= Int64(byte & 127) << shift
                    if byte < 128 { return value }
                }
                return nil
            }
            while cursor < data.endIndex {
                guard let tag = integer(), (8...Int64(UInt32.max)).contains(tag) else { return nil }
                let field = Int(tag >> 3)
                switch tag & 7 {
                case 0:
                    guard let value = integer() else { return nil }
                    if keep.contains(field) { numbers[field] = value }
                case 1, 5:
                    let width = tag & 7 == 1 ? 8 : 4
                    guard width <= data.endIndex - cursor else { return nil }
                    cursor += width
                case 2:
                    guard let length = integer(), length <= data.endIndex - cursor else { return nil }
                    let end = cursor + Int(length)
                    if keep.contains(field) { bytes[field] = data[cursor..<end] }
                    cursor = end
                default: return nil
                }
            }
        }

        func message(_ field: Int, keep: Set<Int>) -> Fields? {
            bytes[field].flatMap { Fields($0, keep: keep) }
        }

        func text(_ field: Int) -> String? {
            guard let data = bytes[field], (1...256).contains(data.count) else { return nil }
            return String(data: data, encoding: .utf8)
        }
    }
}
